"""Account-scoped room and stream endpoints for the cooperating rule service."""

import asyncio
import hashlib
import json
import logging
import secrets
from contextlib import contextmanager
from threading import Lock
from uuid import UUID, uuid4

import anyio
from argon2 import PasswordHasher
from argon2.exceptions import VerifyMismatchError
from fastapi import APIRouter, HTTPException, Request, WebSocket, WebSocketDisconnect
from pydantic import BaseModel, ConfigDict, Field, SecretStr, field_validator
from sqlalchemy.exc import SQLAlchemyError

from kapai.accounts import limited, session_user
from kapai.coop_store import Unavailable, canonical, timestamp, worker_for
from kapai.db import execute, one
from kapai.runtime import ORIGIN, enabled, engine

router = APIRouter()
PROTOCOL = 1
MAX_MESSAGE = 16_384
log = logging.getLogger(__name__)
listeners_lock = Lock()
listeners = {}
room_locks_lock = Lock()
room_locks = {}
stream_locks = {}
command_batches = {}
active_stream_commands = {}
signal_listeners = {}
signal_limits = {}
UPDATE_DELAY = 0.055
COMMAND_BATCH_WINDOW = 0.004
UPDATE_MAX_DEFERRAL = 0.2
SESSION_CHECK_SECONDS = 5.0
MAX_SEATS = 4
room_passwords = PasswordHasher(time_cost=2, memory_cost=19456, parallelism=1)


def notify_rooms(room_ids):
    with listeners_lock:
        for room_id in room_ids:
            for loop, changed in listeners.get(room_id, ()):
                try:
                    loop.call_soon_threadsafe(changed.set)
                except RuntimeError:
                    if not loop.is_closed():
                        raise


@contextmanager
def watch_room(room_id):
    changed = asyncio.Event()
    subscriber = (asyncio.get_running_loop(), changed)
    with listeners_lock:
        listeners.setdefault(room_id, set()).add(subscriber)
    try:
        yield changed
    finally:
        with listeners_lock:
            listeners[room_id].discard(subscriber)
            if not listeners[room_id]:
                del listeners[room_id]


@contextmanager
def watch_signals(room_id):
    queue = asyncio.Queue(maxsize=16)
    subscriber = (asyncio.get_running_loop(), queue)
    with listeners_lock:
        signal_listeners.setdefault(room_id, set()).add(subscriber)
    try:
        yield queue
    finally:
        with listeners_lock:
            signal_listeners[room_id].discard(subscriber)
            if not signal_listeners[room_id]:
                del signal_listeners[room_id]
                signal_limits.pop(room_id, None)


def publish_signal(room_id, message):
    with listeners_lock:
        subscribers = tuple(signal_listeners.get(room_id, ()))
    for loop, queue in subscribers:
        def deliver(queue=queue):
            if not queue.full():
                queue.put_nowait(message)
        try:
            loop.call_soon_threadsafe(deliver)
        except RuntimeError:
            if not loop.is_closed():
                raise


def validate_signal(view, message):
    if set(message) != {"type", "phase_id", "kind", "target_id"}:
        return "INVALID_SIGNAL"
    if view.get("phase_id") != message.get("phase_id") or view.get("phase") in (None, "settled"):
        return "STALE_PHASE"
    kind, target = message.get("kind"), message.get("target_id")
    if kind not in ("wait", "ready", "task", "route", "care", "ack") or not isinstance(target, str):
        return "INVALID_SIGNAL"
    if kind == "task":
        tasks = (view.get("battle") or {}).get("tasks", [])
        if view.get("phase") != "battle" or not any(t["task_id"] == target and t["work_remaining"] > 0 for t in tasks):
            return "INVALID_TARGET"
    elif kind == "route":
        if view.get("phase") != "route_vote" or target not in view.get("reachable_node_ids", []):
            return "INVALID_TARGET"
    elif target:
        return "INVALID_TARGET"
    return None


class InviteRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")
    request_id: UUID


class RoomSettings(BaseModel):
    model_config = ConfigDict(extra="forbid")
    is_public: bool = False
    room_name: str = Field(default="", max_length=24)
    password: SecretStr | None = Field(default=None, min_length=1, max_length=64)


    @field_validator("room_name", mode="before")
    @classmethod
    def normalize_name(cls, value):
        if not isinstance(value, str):
            return value
        if any(ord(char) < 32 or 127 <= ord(char) <= 159 for char in value):
            raise ValueError("room_name must be a single line")
        return value.strip()


class CreateRequest(RoomSettings, InviteRequest):
    pass


class JoinRequest(InviteRequest):
    invite_code: str = Field(min_length=12, max_length=24, pattern=r"^[A-Za-z0-9_-]+$")
    password: SecretStr | None = Field(default=None, min_length=1, max_length=64)


class LobbyJoinRequest(InviteRequest):
    room_id: UUID
    password: SecretStr | None = Field(default=None, min_length=1, max_length=64)


def require_enabled():
    if not enabled("COOP"):
        raise HTTPException(404, "COOP_DISABLED")


@contextmanager
def serialize_room(room_id):
    with room_locks_lock:
        lock, references = room_locks.get(room_id, (None, 0))
        if lock is None:
            lock = Lock()
        room_locks[room_id] = (lock, references + 1)
    try:
        with lock:
            yield
    finally:
        with room_locks_lock:
            lock, references = room_locks[room_id]
            if references == 1:
                del room_locks[room_id]
            else:
                room_locks[room_id] = (lock, references - 1)


@contextmanager
def transaction(room_id):
    with serialize_room(room_id), engine.connect() as db:
        info = db.info
        try:
            with db.begin():
                yield db
        except HTTPException:
            if info.get("coop_changed"):
                worker_for(room_id).invalidate(room_id)
            raise
        except Exception:
            worker_for(room_id).invalidate(room_id)
            raise
        finally:
            changed = info.pop("coop_changed", False)
    if changed:
        notify_rooms((room_id,))


def room_row(db, room_id):
    room = one(db, """
        SELECT room_id, invite_code, state, rules_version, content_hash, journal_seq, checkpoint_seq,
               next_alarm, is_public, password_hash, host_seat_no, room_name
        FROM coop_rooms WHERE room_id=:room FOR UPDATE
    """, room=room_id)
    if room is None:
        raise HTTPException(404, "ROOM_NOT_FOUND")
    return dict(room)


def locked_room(db, room_id):
    room = room_row(db, room_id)
    worker_for(room_id).recover(db, room)
    return room


def require_member(db, room_id, user_id):
    seat = one(db, "SELECT seat_no FROM coop_members WHERE room_id=:room AND user_id=:user",
               room=room_id, user=user_id)
    if seat is None:
        raise HTTPException(404, "NOT_ROOM_MEMBER")
    return seat["seat_no"]


def sweep_due():
    now = timestamp()
    with engine.connect() as db:
        rooms = execute(db, "SELECT room_id FROM coop_rooms WHERE next_alarm<=:now ORDER BY next_alarm LIMIT 20",
                        now=now).scalars().all()
    for room_id in rooms:
        try:
            with transaction(room_id) as db:
                room = locked_room(db, room_id)
                if room["next_alarm"] is None or room["next_alarm"] > now:
                    continue
                worker = worker_for(room_id)
                lifecycle = worker.call({"op": "lifecycle", "room_id": room_id})
                worker.write(db, room, "tick", "server", previous_revision=lifecycle["revision"], accepted_at_ms=now)
                worker.checkpoint(db, room)
        except Unavailable as error:
            log.warning("Coop timer unavailable for room %s (%s)", room_id, error)


async def run_timers(stop):
    while not stop.is_set():
        try:
            await asyncio.to_thread(sweep_due)
        except SQLAlchemyError:
            log.warning("Coop timer database unavailable")
        try:
            await asyncio.wait_for(stop.wait(), timeout=0.5)
        except TimeoutError:
            pass


def committed_view(room, user_id, base_revision=-1):
    view = worker_for(room["room_id"]).call({
        "op": "snapshot", "room_id": room["room_id"], "account_id": user_id,
        "base_revision": base_revision,
    })
    if view.get("type") not in ("room_snapshot", "room_update"):
        raise HTTPException(404, view["error"])
    return view


def apply_due_alarm(db, room, user_id, now):
    lifecycle = room.get("lifecycle")
    alarm = lifecycle["alarm"] if lifecycle is not None else room["next_alarm"]
    if alarm and alarm <= now:
        worker = worker_for(room["room_id"])
        status = worker.call({"op": "lifecycle", "room_id": room["room_id"]})
        worker.write(db, room, "tick", user_id, previous_revision=status["revision"], accepted_at_ms=now)


def invite_reply(room, seat):
    return {"room_id": room["room_id"], "invite_code": room["invite_code"], "seat_no": seat}


def lobby_settings(room):
    return {
        "is_public": bool(room["is_public"]),
        "has_password": room["password_hash"] is not None,
        "room_name": room["room_name"],
    }


def with_lobby_settings(view, room):
    if view.get("status") == "lobby":
        view["settings"] = lobby_settings(room)
    return view


def verify_room_password(room, password):
    if room["password_hash"] is None:
        return
    if password is None:
        raise HTTPException(403, "ROOM_PASSWORD_REQUIRED")
    try:
        room_passwords.verify(room["password_hash"], password.get_secret_value())
    except VerifyMismatchError:
        raise HTTPException(403, "ROOM_PASSWORD_INCORRECT") from None


def open_room(data, request, action):
    require_enabled()
    if action == "create" and not enabled("COOP_CREATE"):
        raise HTTPException(503, "COOP_CREATE_DISABLED")
    request_id = str(data.request_id)
    # Authorize membership on a retry. Never persist a fast digest of a room password.
    intent = data.model_dump(mode="json", exclude_defaults=True, exclude={"password"})
    fingerprint = hashlib.sha256(canonical(intent).encode()).hexdigest()
    room_id = str(uuid4())
    if action == "join":
        with engine.connect() as db:
            user_id = session_user(db, request)["user_id"]
            if isinstance(data, LobbyJoinRequest):
                room_id = str(data.room_id)
            else:
                invitation = one(db, "SELECT room_id FROM coop_rooms WHERE invite_code=:code", code=data.invite_code)
                if invitation is not None:
                    room_id = invitation["room_id"]
        if data.password is not None:
            limited(request, "coop_room_password", f"{user_id}:{room_id}", attempts=8)
    with transaction(room_id) as db:
        user = session_user(db, request)
        user_id = user["user_id"]
        # Serializes the same account's room creation and invite retries.
        one(db, "SELECT user_id FROM users WHERE user_id=:user FOR UPDATE", user=user_id)
        duplicate = one(db, """
            SELECT room_id,fingerprint FROM coop_invitations
            WHERE user_id=:user AND action=:action AND request_id=:request
        """, user=user_id, action=action, request=request_id)
        if duplicate:
            if duplicate["fingerprint"] != fingerprint:
                raise HTTPException(409, "COMMAND_ID_CONFLICT")
            previous = duplicate["room_id"]
            seat = require_member(db, previous, user_id)
            room = one(db, "SELECT room_id, invite_code FROM coop_rooms WHERE room_id=:room", room=previous)
            return invite_reply(room, seat)
        if action == "create":
            worker = worker_for(room_id)
            info = worker.call({"op": "info"})
            execute(db, """
                INSERT INTO coop_rooms (room_id,invite_code,content_hash,rules_version,is_public,password_hash,room_name)
                VALUES (:room,:invite,:hash,:version,:public,:password,:name)
            """, room=room_id, invite=secrets.token_urlsafe(12), hash=info["content_hash"], version=info["rules_version"],
                    public=data.is_public, name=data.room_name, password=room_passwords.hash(data.password.get_secret_value()) if data.password else None)
        room = room_row(db, room_id)
        if action == "join":
            existing = one(db, "SELECT seat_no FROM coop_members WHERE room_id=:room AND user_id=:user",
                           room=room_id, user=user_id)
            if existing is not None:
                return invite_reply(room, existing["seat_no"])
            if isinstance(data, LobbyJoinRequest) and not room["is_public"]:
                raise HTTPException(404, "ROOM_NOT_FOUND")
            if room["state"] != "lobby":
                raise HTTPException(409, "ROOM_CLOSED" if room["state"] == "closed" else "ROOM_ALREADY_STARTED")
            verify_room_password(room, data.password)
        worker = worker_for(room_id)
        worker.recover(db, room)
        accepted = worker.write(db, room, action, user_id, nickname=user["nickname"])
        if not accepted["accepted"]:
            raise HTTPException(409, accepted["error"])
        execute(db, """
            INSERT INTO coop_members (room_id,user_id,seat_no) VALUES (:room,:user,:seat)
            ON DUPLICATE KEY UPDATE seat_no=seat_no
        """, room=room_id, user=user_id, seat=accepted["seat_no"])
        execute(db, "INSERT INTO coop_invitations VALUES (:user,:action,:request,:room,:digest)",
                user=user_id, action=action, request=request_id, room=room_id, digest=fingerprint)
        worker.checkpoint(db, room)
        return invite_reply(room, accepted["seat_no"])


@router.post("/coop/rooms", status_code=201)
def create(data: CreateRequest, request: Request):
    return open_room(data, request, "create")


@router.post("/coop/rooms/join")
def join(data: JoinRequest, request: Request):
    return open_room(data, request, "join")


@router.get("/coop/lobby")
def list_public_rooms(request: Request):
    require_enabled()
    with engine.connect() as db:
        user_id = session_user(db, request)["user_id"]
        rows = execute(db, """
            SELECT r.room_id, r.room_name, u.nickname AS host_name, r.password_hash IS NOT NULL AS has_password,
                   (SELECT COUNT(*) FROM coop_members m WHERE m.room_id=r.room_id) AS seats,
                   EXISTS(SELECT 1 FROM coop_members m WHERE m.room_id=r.room_id AND m.user_id=:user) AS joined
            FROM coop_rooms r
            JOIN coop_members h ON h.room_id=r.room_id AND h.seat_no=r.host_seat_no
            JOIN users u ON u.user_id=h.user_id
            WHERE r.is_public=TRUE AND r.state='lobby'
            ORDER BY r.updated_at DESC,r.room_id LIMIT 100
        """, user=user_id).mappings()
        return {"rooms": [{**row, "has_password": bool(row["has_password"]), "joined": bool(row["joined"]),
                           "capacity": MAX_SEATS} for row in rows], "server_time_ms": timestamp()}


@router.post("/coop/lobby/join")
def join_public(data: LobbyJoinRequest, request: Request):
    return open_room(data, request, "join")


@router.put("/coop/rooms/{room_id}/settings")
def update_room_settings(room_id: UUID, data: RoomSettings, request: Request):
    require_enabled()
    requested = str(room_id)
    with transaction(requested) as db:
        user_id = session_user(db, request)["user_id"]
        seat = require_member(db, requested, user_id)
        room = locked_room(db, requested)
        if room["state"] != "lobby":
            raise HTTPException(409, "ROOM_ALREADY_STARTED")
        if committed_view(room, user_id)["host_seat_no"] != seat:
            raise HTTPException(403, "HOST_REQUIRED")
        password = room["password_hash"]
        if "password" in data.model_fields_set:
            password = room_passwords.hash(data.password.get_secret_value()) if data.password else None
        room_name = data.room_name if "room_name" in data.model_fields_set else room["room_name"]
        execute(db, """
            UPDATE coop_rooms SET is_public=:public,password_hash=:password,host_seat_no=:seat,room_name=:name
            WHERE room_id=:room
        """, public=data.is_public, password=password, seat=seat, name=room_name, room=requested)
        db.info["coop_changed"] = True
        room.update(is_public=data.is_public, password_hash=password, room_name=room_name)
        return {"room_id": requested, **lobby_settings(room)}


@router.get("/coop/rooms/{room_id}")
def read_room(room_id: UUID, request: Request):
    require_enabled()
    requested = str(room_id)
    with transaction(requested) as db:
        user_id = session_user(db, request)["user_id"]
        require_member(db, requested, user_id)
        room = locked_room(db, requested)
        sequence = room["journal_seq"]
        apply_due_alarm(db, room, user_id, timestamp())
        view = committed_view(room, user_id)
        if view["status"] == "lobby":
            view["invite_code"] = room["invite_code"]
        if room["journal_seq"] != sequence:
            worker_for(requested).checkpoint(db, room)
        return with_lobby_settings(view, room)


@router.get("/me/coop/rooms")
def list_rooms(request: Request):
    require_enabled()
    with engine.connect() as db:
        user_id = session_user(db, request)["user_id"]
        rows = execute(db, """
            SELECT r.room_id,r.room_name,r.state,m.seat_no,r.host_seat_no,r.updated_at,
                   u.nickname AS host_name,
                   (SELECT COUNT(*) FROM coop_members all_members WHERE all_members.room_id=r.room_id) AS seats
            FROM coop_rooms r JOIN coop_members m ON m.room_id=r.room_id
            LEFT JOIN coop_members h ON h.room_id=r.room_id AND h.seat_no=r.host_seat_no
            LEFT JOIN users u ON u.user_id=h.user_id
            WHERE m.user_id=:user AND r.state<>'closed'
            ORDER BY r.updated_at DESC LIMIT 50
        """, user=user_id).mappings()
        return {"rooms": [dict(row) for row in rows], "server_time_ms": timestamp()}


@router.get("/me/coop/matches/{match_id}")
def read_match(match_id: UUID, request: Request):
    require_enabled()
    with engine.connect() as db:
        user_id = session_user(db, request)["user_id"]
        row = one(db, """
            SELECT m.match_id,m.status,p.seat_no,p.character_id,p.result,p.detail
            FROM matches m JOIN match_players p ON p.match_id=m.match_id
            WHERE m.mode='coop' AND m.source='server_authoritative' AND m.match_id=:id AND p.user_id=:user
        """, id=str(match_id), user=user_id)
        if row is None:
            raise HTTPException(404, "MATCH_NOT_FOUND")
        return {**row, "result": json.loads(row["result"]), "detail": json.loads(row["detail"])}


def stream_action(websocket, room_id, generation=None, message=None, disconnect_user=None, base_revision=-1, settings=None):
    with transaction(room_id) as db:
        user_id = disconnect_user or session_user(db, websocket)["user_id"]
        return stream_action_locked(db, room_row(db, room_id), websocket, generation, message,
                                    disconnect_user, base_revision, settings, user_id)


def stream_action_locked(db, room, websocket, generation, message, disconnect_user, base_revision,
                         settings, user_id, persist=True):
    room_id = room["room_id"]
    if disconnect_user is not None and room["state"] == "closed":
        return None, None
    if generation is not None and disconnect_user is None and room["state"] == "closed":
        return {"type": "receipt", "accepted": False, "error": "ROOM_CLOSED"}, None
    try:
        seat = require_member(db, room_id, user_id)
    except HTTPException:
        if disconnect_user is not None:
            return None, None
        if generation is not None:
            return {"type": "receipt", "accepted": False, "error": "ROOM_REMOVED"}, None
        raise
    worker = worker_for(room_id)
    worker.recover(db, room)
    sequence = room["journal_seq"]
    now = timestamp()
    apply_due_alarm(db, room, user_id, now)
    if disconnect_user is not None:
        worker.write(db, room, "detach", user_id, generation=generation)
        if persist and room["journal_seq"] != sequence:
            worker.checkpoint(db, room)
        return None, None
    if generation is None:
        attached = worker.write(db, room, "attach", user_id)
        worker.checkpoint(db, room)
        view = committed_view(room, user_id)
        view["write_generation"] = attached["generation"]
        return with_lobby_settings(view, room), user_id
    if message is not None and message.get("type") == "command" and isinstance(message.get("action"), str):
        if message["action"] == "lobby.start" and not {"end_action_v2", "unlimited_relics_v2"}.issubset(websocket.query_params.get("capabilities", "").split(",")):
            return {"type": "receipt", "accepted": False, "error": "VERSION_MISMATCH", "command_id": message.get("command_id")}, {"revision": base_revision}
        before_submit = room["journal_seq"]
        receipt = worker.write(
            db, room, "submit", user_id, generation=generation, command=message, accepted_at_ms=now,
        )
        action = message["action"]
        leaving = receipt.get("accepted") and action in ("lobby.leave", "lobby.close")
        if room["journal_seq"] != before_submit and action == "lobby.close":
            execute(db, "DELETE FROM coop_members WHERE room_id=:room", room=room_id)
            execute(db, "UPDATE coop_rooms SET host_seat_no=0 WHERE room_id=:room", room=room_id)
        elif room["journal_seq"] != before_submit and action == "lobby.remove_offline":
            execute(db, "DELETE FROM coop_members WHERE room_id=:room AND seat_no=:seat",
                    room=room_id, seat=message["payload"]["seat_no"])
        elif leaving:
            execute(db, "DELETE FROM coop_members WHERE room_id=:room AND seat_no=:seat", room=room_id, seat=seat)
            if seat == room["host_seat_no"]:
                execute(db, """
                    UPDATE coop_rooms SET host_seat_no=COALESCE(
                        (SELECT MIN(seat_no) FROM coop_members WHERE room_id=:room),0
                    ) WHERE room_id=:room
                """, room=room_id)
        if persist and room["journal_seq"] != sequence:
            worker.checkpoint(db, room)
        if leaving and action == "lobby.close":
            receipt["close_reason"] = "ROOM_CLOSED"
        return receipt, None if leaving else {"revision": base_revision}
    if room["state"] == "lobby" and settings != lobby_settings(room):
        base_revision = -1
    status = worker.call({"op": "stream_view", "room_id": room_id, "account_id": user_id,
                          "generation": generation, "base_revision": base_revision})
    if not status["accepted"]:
        if persist and room["journal_seq"] != sequence:
            worker.checkpoint(db, room)
        return {"type": "receipt", "command_id": (message or {}).get("command_id"), **status}, None
    receipt = None
    if message is not None:
        if message.get("type") == "battle.preview":
            receipt = worker.call({
                "op": "preview", "room_id": room_id, "account_id": user_id,
                "generation": generation, "payload": message.get("payload"),
            })
            receipt["type"] = "battle.preview"
            receipt["request_id"] = message.get("request_id")
        elif message.get("type") == "coop.signal":
            signal_view = status["view"]
            error = validate_signal(signal_view, message)
            receipt = {"type": "coop.signal", "accepted": not error}
            if error:
                receipt["error"] = error
            else:
                receipt.update(message_id=str(uuid4()), phase_id=message["phase_id"],
                               seat_no=seat, kind=message["kind"], target_id=message["target_id"],
                               expires_at_ms=now + 3000)
        elif message.get("type") != "snapshot":
            receipt = {"type": "receipt", "accepted": False, "error": "INVALID_COMMAND", "revision": status["revision"]}
    if persist and room["journal_seq"] != sequence:
        worker.checkpoint(db, room)
    return receipt, with_lobby_settings(status["view"], room) if status["view"] else {"revision": base_revision}


async def dispatch_stream(websocket, room, *args):
    # Queue frames from the same room before taking a thread-pool slot.
    # HTTP and timers still use the transaction's room lock.
    key = (asyncio.get_running_loop(), room)
    if key not in stream_locks:
        stream_locks[key] = [asyncio.Lock(), 0]
    entry = stream_locks[key]
    entry[1] += 1
    try:
        async with entry[0]:
            return await anyio.to_thread.run_sync(stream_action, websocket, room, *args)
    finally:
        entry[1] -= 1
        if not entry[1]:
            del stream_locks[key]


# These commands cannot change room membership. Batch simultaneous commands
# from the same room in the order received. Receipts remain individual and
# are released only after the transaction commits their ordered journal rows.
BATCHABLE = {
    "lobby.set_character", "lobby.set_ready", "route.vote", "event.vote",
    "campaign.vote", "battle.action", "battle.confirm_choice",
    "rest.confirm", "event.confirm", "reward.confirm", "campaign.confirm",
}


def apply_command_batch(room_id, requests):
    with transaction(room_id) as db:
        room = None
        results = []
        for args in requests:
            try:
                user_id = session_user(db, args[0])["user_id"]
                if room is None:
                    room = room_row(db, room_id)
                    sequence = room["journal_seq"]
                    room["journal_writes"] = []
                result = stream_action_locked(db, room, *args, user_id, persist=False)
            except HTTPException as error:
                # The HTTP exceptions here precede any rules or journal writes.
                result = error
            results.append(result)
        if room is not None and room["journal_seq"] != sequence:
            worker = worker_for(room_id)
            worker.flush_journal(db, room)
            worker.checkpoint(db, room)
        return results


async def run_command_batch(room, key, requests):
    try:
        await asyncio.sleep(COMMAND_BATCH_WINDOW)
        if command_batches.get(key) is requests:
            del command_batches[key]
        entry = stream_locks.setdefault(key, [asyncio.Lock(), 0])
        entry[1] += 1
        try:
            async with entry[0]:
                results = await anyio.to_thread.run_sync(apply_command_batch, room, [args for args, _ in requests])
        finally:
            entry[1] -= 1
            if not entry[1]:
                del stream_locks[key]
        for (_, future), result in zip(requests, results, strict=True):
            if not future.done():
                if isinstance(result, Exception):
                    future.set_exception(result)
                else:
                    future.set_result(result)
    except BaseException as error:
        for _, future in requests:
            if not future.done():
                if isinstance(error, asyncio.CancelledError):
                    future.cancel()
                else:
                    future.set_exception(error)
        if not isinstance(error, Exception):
            raise


async def dispatch_command(websocket, room, generation, message, base_revision, settings):
    loop = asyncio.get_running_loop()
    active_stream_commands[loop] = active_stream_commands.get(loop, 0) + 1
    try:
        return await queue_command(websocket, room, generation, message, base_revision, settings)
    finally:
        active_stream_commands[loop] -= 1
        if active_stream_commands[loop] == 0:
            del active_stream_commands[loop]


async def queue_command(websocket, room, generation, message, base_revision, settings):
    if not isinstance(message.get("action"), str) or message["action"] not in BATCHABLE:
        return await dispatch_stream(websocket, room, generation, message, None, base_revision, settings)
    loop = asyncio.get_running_loop()
    key = (loop, room)
    pending = command_batches.get(key)
    if pending is None or len(pending) >= MAX_SEATS:
        pending = command_batches[key] = []
        asyncio.create_task(run_command_batch(room, key, pending))
    result = loop.create_future()
    pending.append(((websocket, generation, message, None, base_revision, settings), result))
    return await result


@router.websocket("/coop/rooms/{room_id}/stream")
async def room_stream(websocket: WebSocket, room_id: UUID):
    if not enabled("COOP") or websocket.headers.get("origin") != ORIGIN:
        await websocket.close(code=1008)
        return
    if websocket.query_params.get("protocol_version") != str(PROTOCOL):
        await websocket.close(code=1002)
        return
    room = str(room_id)
    user_id = None
    generation = None
    try:
        with anyio.CancelScope(shield=True):
            initial, user_id = await dispatch_stream(websocket, room)
            generation = initial.pop("write_generation")
        capabilities = websocket.query_params.get("capabilities", "").split(",")
        if ((initial.get("end_action_version", 1) >= 2 and "end_action_v2" not in capabilities)
                or (initial.get("relic_capacity_version", 1) >= 2 and "unlimited_relics_v2" not in capabilities)):
            await websocket.accept()
            await websocket.close(code=1008, reason="VERSION_MISMATCH")
            return
        await websocket.accept()
        await websocket.send_json(initial)
        with watch_room(room) as changed, watch_signals(room) as signals:
            await send_updates(websocket, room, generation, initial["revision"], changed, initial.get("settings"), signals, initial["seat_no"])
    except WebSocketDisconnect:
        pass
    except (HTTPException, SQLAlchemyError, Unavailable):
        await websocket.close(code=1008)
    finally:
        if user_id and generation is not None:
            try:
                with anyio.CancelScope(shield=True):
                    await dispatch_stream(websocket, room, generation, None, user_id)
            except (HTTPException, SQLAlchemyError, Unavailable):
                pass


async def send_updates(websocket, room, generation, revision, changed, settings, signals, seat_no):
    loop = asyncio.get_running_loop()
    read = asyncio.create_task(websocket.receive_text())
    notified = asyncio.create_task(changed.wait())
    signal_read = asyncio.create_task(signals.get())
    refresh_at = loop.time()
    refresh_deadline = refresh_at + UPDATE_MAX_DEFERRAL
    session_check = refresh_at + SESSION_CHECK_SECONDS
    try:
        while True:
            message = None
            now = loop.time()
            if notified.done() and refresh_at == float("inf"):
                refresh_at = now + UPDATE_DELAY
                refresh_deadline = refresh_at + UPDATE_MAX_DEFERRAL
            next_update = min(refresh_at, session_check)
            waiting = [read, signal_read, notified] if not notified.done() else [read, signal_read]
            await asyncio.wait(waiting, timeout=max(0, next_update - now), return_when=asyncio.FIRST_COMPLETED)
            if notified.done() and refresh_at == float("inf"):
                refresh_at = loop.time() + UPDATE_DELAY
                refresh_deadline = refresh_at + UPDATE_MAX_DEFERRAL
            if signal_read.done():
                signal = signal_read.result()
                if signal["expires_at_ms"] > timestamp():
                    await websocket.send_json(signal)
                signal_read = asyncio.create_task(signals.get())
                if not read.done() and loop.time() < min(refresh_at, session_check):
                    continue
            if read.done():
                incoming = read.result()
                if len(incoming.encode()) > MAX_MESSAGE:
                    await websocket.close(code=1009)
                    break
                try:
                    message = json.loads(incoming)
                except (ValueError, RecursionError):
                    message = {}
                if not isinstance(message, dict):
                    message = {}
                read = asyncio.create_task(websocket.receive_text())
            elif loop.time() < min(refresh_at, session_check):
                continue

            # A spontaneous refresh can wait briefly while commands commit.
            # Explicit requests and scheduled session checks are unaffected.
            now = loop.time()
            if (message is None and now < min(refresh_deadline, session_check)
                    and active_stream_commands.get(loop, 0)):
                refresh_at = min(now + 0.015, refresh_deadline)
                continue

            is_signal = message is not None and message.get("type") == "coop.signal"
            if is_signal:
                # Drop busy or flooding signals before taking a rule/thread slot.
                # Authoritative commands keep their existing queue priority.
                limits = signal_limits.setdefault(room, {})
                entry = stream_locks.get((loop, room))
                if loop.time() - limits.get(seat_no, float("-inf")) < 1 or (entry and entry[1]):
                    await websocket.send_json({"type": "coop.signal", "accepted": False, "error": "SIGNAL_RATE_LIMITED"})
                    continue
                limits[seat_no] = loop.time()
            is_command = message is not None and message.get("type") == "command"
            if not is_command:
                changed.clear()
                notified.cancel()
                await asyncio.gather(notified, return_exceptions=True)
                notified = asyncio.create_task(changed.wait())
                refresh_at = float("inf")
            session_check = loop.time() + SESSION_CHECK_SECONDS
            try:
                base_revision = -1 if message is not None and message.get("type") in ("snapshot", "coop.signal") else revision
                if is_command:
                    receipt, view = await dispatch_command(websocket, room, generation, message, base_revision, settings)
                else:
                    receipt, view = await dispatch_stream(websocket, room, generation, message, None, base_revision, settings)
            except (SQLAlchemyError, Unavailable) as error:
                if str(error) == "VERSION_MISMATCH":
                    await websocket.close(code=1008, reason="VERSION_MISMATCH")
                    break
                if message is not None:
                    kind = "battle.preview" if message.get("type") == "battle.preview" else "receipt"
                    await websocket.send_json({
                        "type": kind, "command_id": message.get("command_id"),
                        "accepted": False, "request_id": message.get("request_id"),
                        "revision": revision, "error": "TEMPORARILY_UNAVAILABLE",
                    })
                elif isinstance(error, Unavailable):
                    await websocket.close(code=1013, reason="TEMPORARILY_UNAVAILABLE")
                    break
                continue
            if receipt is not None:
                if is_signal and receipt.get("accepted"):
                    publish_signal(room, receipt)
                else:
                    await websocket.send_json(receipt)
            if view is None or (receipt and receipt.get("error") == "SEAT_TAKEN_OVER"):
                await websocket.close(code=1008, reason=(receipt or {}).get("error") or (receipt or {}).get("close_reason", "ROOM_LEFT"))
                break
            if (base_revision == -1 and not is_signal) or view["revision"] != revision or (view.get("type") == "room_snapshot" and view.get("settings") != settings):
                await websocket.send_json(view)
                revision = view["revision"]
                settings = view.get("settings")
    finally:
        for pending in (read, notified, signal_read):
            pending.cancel()
        with anyio.CancelScope(shield=True):
            await asyncio.gather(read, notified, signal_read, return_exceptions=True)
