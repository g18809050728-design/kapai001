"""Exercise account authorization, MySQL and the cooperative WebSocket interface."""
import json
import os
import socket
import ssl
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from pathlib import Path
from threading import Thread
from time import monotonic, sleep
from unittest.mock import patch
from uuid import uuid4

import httpx
import uvicorn
from websockets.exceptions import ConnectionClosedError, InvalidStatus
from websockets.sync.client import connect

from fastapi.testclient import TestClient
from sqlalchemy.exc import DBAPIError
from starlette.websockets import WebSocketDisconnect

assert os.environ["KAPAI_DB_NAME"] == "kapai_coop_verify"
use_tls = "--tls" in sys.argv
server_socket = None
if use_tls:
    server_socket = socket.socket()
    server_socket.bind(("127.0.0.1", 0))
    os.environ["KAPAI_ORIGIN"] = "https://127.0.0.1:" + str(server_socket.getsockname()[1])

from kapai.coop_store import timestamp, worker_for
from kapai.coop import locked_room, transaction
from kapai.db import execute, one
from kapai.main import api
from kapai.runtime import ORIGIN, engine

base = "/api/v1"
tag = uuid4().hex[:8]
ssl_context = None


def client():
    address = "198.18.{}.{}".format(int(tag[:2], 16), int(tag[2:4], 16))
    if use_tls:
        return httpx.Client(
            base_url=ORIGIN, headers={"Origin": ORIGIN, "X-Forwarded-For": address},
            verify=ssl_context, timeout=15, trust_env=False,
        )
    return TestClient(api, base_url=ORIGIN, headers={"Origin": ORIGIN}, client=(address, 12345))


def check(response, status=200):
    assert response.status_code == status, (response.status_code, response.text, status)
    return response.json()


def signup(index):
    connection = client()
    answer = check(connection.post(base + "/auth/register", json={
        "username": f"coop_{tag}_{index}", "password": "isolated-passphrase",
    }), 201)
    return connection, answer["user_id"]


def draft(view, action, payload):
    return {
        "type": "command", "protocol_version": 1, "room_id": view["room_id"], "match_id": view["match_id"],
        "command_id": str(uuid4()), "phase_id": view["phase_id"], "expected_revision": view["revision"],
        "expected_seat_revision": view["seat_revision"], "action": action, "payload": payload,
    }


def send_command(connection, body):
    connection.send_json(body)
    for _ in range(20):
        reply = connection.receive_json()
        if reply.get("command_id") == body["command_id"]:
            return reply
    raise AssertionError("no matching receipt")


def command(connection, state, action, payload):
    receipt = send_command(connection, draft(state, action, payload))
    assert receipt["accepted"], receipt
    return receipt


def view(connection):
    connection.send_json({"type": "snapshot"})
    for _ in range(20):
        reply = connection.receive_json()
        if reply["type"] == "room_snapshot":
            return reply
    raise AssertionError("no requested snapshot")


def ready_view(connection):
    deadline = monotonic() + 5
    while monotonic() < deadline:
        state = view(connection)
        if state["start_blocked"] == "":
            return state
    raise AssertionError(f"Lobby did not become ready: {state['start_blocked']}")


class NetworkStream:
    def __init__(self, connection):
        self.connection = connection

    def send_json(self, data):
        self.connection.send(json.dumps(data))

    def receive_json(self):
        return json.loads(self.connection.recv(timeout=20))


@contextmanager
def connected(client, uri, headers=None):
    if not use_tls:
        with client.websocket_connect(uri, headers=headers or {}) as stream:
            yield stream
        return
    origin = (headers or {}).get("Origin", ORIGIN)
    cookies = "; ".join(f"{name}={value}" for name, value in client.cookies.items())
    with connect(uri, origin=origin, additional_headers={"Cookie": cookies},
                 ssl=ssl_context, proxy=None, open_timeout=30, close_timeout=3) as stream:
        yield NetworkStream(stream)


@contextmanager
def network():
    global ssl_context
    if not use_tls:
        yield
        return
    with tempfile.TemporaryDirectory(prefix="kapai-coop-wss-") as directory:
        key, cert = (Path(directory) / name for name in ("key.pem", "cert.pem"))
        subprocess.run([
            "openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
            "-keyout", str(key), "-out", str(cert), "-days", "1",
            "-subj", "/CN=127.0.0.1", "-addext", "subjectAltName=IP:127.0.0.1",
        ], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        ssl_context = ssl.create_default_context(cafile=str(cert))
        server = uvicorn.Server(uvicorn.Config(
            api, log_level="warning", ssl_certfile=str(cert), ssl_keyfile=str(key),
            timeout_graceful_shutdown=8,
        ))
        thread = Thread(target=server.run, kwargs={"sockets": [server_socket]}, daemon=True)
        thread.start()
        try:
            deadline = monotonic() + 10
            while not server.started and thread.is_alive() and monotonic() < deadline:
                sleep(0.01)
            assert server.started, "TLS test server did not start"
            yield
        finally:
            server.should_exit = True
            thread.join(timeout=10)
            server_socket.close()


def verify_tls():
    first, _ = signup(1)
    second, _ = signup(2)
    room = check(first.post(base + "/coop/rooms", json={"request_id": str(uuid4())}), 201)
    worker = worker_for(room["room_id"])
    path = base + "/coop/rooms/" + room["room_id"]
    ws_path = ORIGIN.replace("https://", "wss://", 1) + path + "/stream?protocol_version=1&capabilities=end_action_v2,unlimited_relics_v2"
    with connected(first, ws_path) as stream:
        host = stream.receive_json()
        assert host["seat_no"] == 1
        command(stream, host, "lobby.set_character", {"character_id": "P01"})
        assert view(stream)["seats"][0]["character_id"] == "P01"
    check(second.post(base + "/coop/rooms/join", json={
        "request_id": str(uuid4()), "invite_code": room["invite_code"],
    }))
    with connected(second, ws_path) as stream:
        guest = stream.receive_json()
        assert guest["seat_no"] == 2 and guest["seats"][0]["character_id"] == "P01"
        command(stream, guest, "lobby.set_character", {"character_id": "P04"})
        assert view(stream)["seats"][1]["character_id"] == "P04"
        with connected(second, ws_path) as new_device:
            recovered = new_device.receive_json()
            assert recovered["seat_no"] == 2 and recovered["seats"][1]["character_id"] == "P04"
            while (notice := stream.receive_json())["type"] != "receipt":
                pass
            assert notice["error"] == "SEAT_TAKEN_OVER", notice
    try:
        with connected(first, ws_path, headers={"Origin": "https://foreign.test"}):
            raise AssertionError("foreign Origin connected over WSS")
    except InvalidStatus as error:
        assert error.response.status_code == 403
    with patch.dict(os.environ, {"KAPAI_COOP_CREATE": "0"}):
        denied = check(first.post(base + "/coop/rooms", json={"request_id": str(uuid4())}), 503)
        assert denied["detail"] == "COOP_CREATE_DISABLED"
        with worker.lock:
            worker.close()
        with connected(first, ws_path) as stream:
            restored = stream.receive_json()
            assert [seat["character_id"] for seat in restored["seats"]] == ["P01", "P04"]
            check(first.post(base + "/auth/logout", json={}))
            try:
                while True:
                    stream.receive_json()
            except ConnectionClosedError as error:
                assert error.rcvd is not None and error.rcvd.code == 1008, error
    first.close()
    second.close()
    print("HTTPS and WSS passed for both accounts, including takeover, session revocation and recovery with creation paused")


def verify_directory():
    host, _ = signup(11)
    peer, _ = signup(12)
    visitor, _ = signup(13)
    password = "room-secret-" + tag
    directory = base + "/coop/lobby"
    with client() as guest:
        check(guest.get(directory), 401)

    def listing(client):
        return {row["room_id"]: row for row in check(client.get(directory))["rooms"]}

    def create(**options):
        return check(host.post(base + "/coop/rooms", json={"request_id": str(uuid4()), **options}), 201)

    def join(client, room_id, status=200, error=None, **options):
        result = check(client.post(directory + "/join", json={
            "room_id": room_id, "request_id": str(uuid4()), **options,
        }), status)
        if error:
            assert result == {"detail": error}
        return result

    private = create()
    locked = create(is_public=True, password=password, room_name="  复习小队  ")
    open_room = create(is_public=True)
    assert listing(peer)[open_room["room_id"]]["room_name"] == ""
    check(host.post(base + "/coop/rooms", json={"request_id": str(uuid4()), "room_name": "甲" * 25}), 422)
    locked_id = locked["room_id"]
    assert private["room_id"] not in listing(visitor)
    join(visitor, private["room_id"], 404, "ROOM_NOT_FOUND")
    entry = listing(peer)[locked_id]
    assert entry == {"room_id": locked_id, "host_name": f"coop_{tag}_11", "has_password": True, "room_name": "复习小队",
                     "joined": False, "seats": 1, "capacity": 4}
    assert join(visitor, open_room["room_id"])["seat_no"] == 2
    assert listing(visitor)[open_room["room_id"]]["joined"]
    join(peer, locked_id, 403, "ROOM_PASSWORD_REQUIRED")
    join(peer, locked_id, 403, "ROOM_PASSWORD_INCORRECT", password="incorrect")
    invite = {"request_id": str(uuid4()), "invite_code": locked["invite_code"]}
    assert check(peer.post(base + "/coop/rooms/join", json=invite), 403)["detail"] == "ROOM_PASSWORD_REQUIRED"
    assert join(peer, locked_id, password=password)["seat_no"] == 2
    assert check(peer.post(base + "/coop/rooms/join", json=invite))["seat_no"] == 2
    private_settings = base + f"/coop/rooms/{locked_id}/settings"
    assert check(peer.put(private_settings, json={"is_public": False}), 403)["detail"] == "HOST_REQUIRED"
    assert check(host.put(private_settings, json={"is_public": False}))["has_password"]
    assert locked_id not in listing(visitor)
    join(visitor, locked_id, 404, "ROOM_NOT_FOUND", password=password)
    assert check(visitor.post(base + "/coop/rooms/join", json={**invite, "password": password}))["seat_no"] == 3
    with engine.connect() as db:
        stored = one(db, "SELECT password_hash FROM coop_rooms WHERE room_id=:room", room=locked_id)["password_hash"]
        assert stored.startswith("$argon2id$") and password not in stored
        operations = execute(db, "SELECT operation FROM coop_journal WHERE room_id=:room", room=locked_id).scalars().all()
        assert all(password not in operation for operation in operations)
    assert not check(host.put(private_settings, json={"is_public": True, "password": None}))["has_password"]
    assert not listing(peer)[locked_id]["has_password"]
    assert join(visitor, locked_id)["seat_no"] == 3

    ws_path = ORIGIN.replace("https://", "wss://", 1) + base + f"/coop/rooms/{locked_id}/stream?protocol_version=1&capabilities=end_action_v2,unlimited_relics_v2"
    with connected(host, ws_path) as first, connected(peer, ws_path) as second, connected(visitor, ws_path) as third:
        for ws in (first, second, third):
            ws.receive_json()
        renamed = check(host.put(private_settings, json={"is_public": True, "room_name": "夜间自习"}))
        assert renamed["room_name"] == "夜间自习"
        assert second.receive_json()["settings"]["room_name"] == "夜间自习"
        assert check(peer.get(base + "/me/coop/rooms"))["rooms"][0]["room_name"] == "夜间自习"
        command(first, view(first), "lobby.leave", {})
        entry = listing(visitor)[locked_id]
        assert entry["host_name"] == f"coop_{tag}_12" and entry["seats"] == 2
        for ws, role in ((second, "P01"), (third, "P04")):
            command(ws, view(ws), "lobby.set_character", {"character_id": role})
            command(ws, view(ws), "lobby.set_ready", {"ready": True})
        command(second, ready_view(second), "lobby.start", {})
        assert locked_id not in listing(host)
        join(host, locked_id, 409, "ROOM_ALREADY_STARTED")
        assert check(peer.put(private_settings, json={"is_public": True}), 409)["detail"] == "ROOM_ALREADY_STARTED"
    for connection in (host, peer, visitor):
        connection.close()
    print("Directory, private and password joins, host changes, settings and started-room visibility passed")


def verify_management():
    host, _ = signup(21)
    guest, _ = signup(22)

    def create():
        room = check(host.post(base + "/coop/rooms", json={"request_id": str(uuid4()), "is_public": True}), 201)
        check(guest.post(base + "/coop/rooms/join", json={
            "request_id": str(uuid4()), "invite_code": room["invite_code"],
        }))
        path = base + "/coop/rooms/" + room["room_id"]
        return room, path, ORIGIN.replace("https://", "wss://", 1) + path + "/stream?protocol_version=1&capabilities=end_action_v2,unlimited_relics_v2"

    room, path, ws_path = create()
    with connected(host, ws_path) as a:
        a.receive_json()
        with connected(guest, ws_path) as b:
            b.receive_json()
            assert send_command(b, draft(view(b), "lobby.close", {}))["error"] == "HOST_REQUIRED"
            assert send_command(a, draft(view(a), "lobby.remove_offline", {"seat_no": 2}))["error"] == "PLAYER_ONLINE"
        deadline = monotonic() + 5
        while (state := view(a))["seats"][1]["online"] and monotonic() < deadline:
            sleep(.05)
        removal = draft(state, "lobby.remove_offline", {"seat_no": 2})
        assert send_command(a, removal)["accepted"]
        check(guest.get(path), 404)
        check(guest.post(base + "/coop/rooms/join", json={
            "request_id": str(uuid4()), "invite_code": room["invite_code"],
        }))
        assert send_command(a, removal)["accepted"]
        assert view(a)["seats"][1]["seat_no"] == 2
        with connected(guest, ws_path) as b:
            b.receive_json()
            command(a, view(a), "lobby.close", {})
            for _ in range(20):
                if b.receive_json().get("error") == "ROOM_CLOSED":
                    break
            else:
                raise AssertionError("guest did not receive room closure")
        assert all(entry["room_id"] != room["room_id"] for entry in check(host.get(base + "/coop/lobby"))["rooms"])
        assert check(guest.post(base + "/coop/rooms/join", json={
            "request_id": str(uuid4()), "invite_code": room["invite_code"],
        }), 409)["detail"] == "ROOM_CLOSED"

    room, path, ws_path = create()
    with connected(host, ws_path) as a:
        a.receive_json()
        with connected(guest, ws_path) as b:
            b.receive_json()
            for stream, role in ((a, "P01"), (b, "P04")):
                command(stream, view(stream), "lobby.set_character", {"character_id": role})
                command(stream, view(stream), "lobby.set_ready", {"ready": True})
            command(a, ready_view(a), "lobby.start", {})
            state = view(a)
            node = state["reachable_node_ids"][0]
            command(a, state, "route.vote", {"node_id": node})
            command(b, view(b), "route.vote", {"node_id": node})
            board = view(a)
            other = view(b)["battle"]["personal"]["hand"]
            shared = board["battle"]["team"][1]["hand"]
            assert [card["definition_id"] for card in shared] == [card["definition_id"] for card in other]
            assert all(card["card_id"] not in json.dumps(shared) for card in other)
            assert "card_instance_id" not in json.dumps(shared) and "origin_card_id" not in json.dumps(shared)
            assert send_command(b, draft(view(b), "room.abandon", {}))["error"] == "HOST_REQUIRED"
            assert send_command(a, draft(board, "room.suspend_offline", {}))["error"] == "OFFLINE_REQUIRED"
        deadline = monotonic() + 5
        while (paused := view(a)).get("pause_reason") is None and monotonic() < deadline:
            sleep(.05)
        assert paused["pause_reason"] == "battle_disconnect"
        command(a, paused, "room.suspend_offline", {})
        held = view(a)
        assert held["status"] == "suspended" and held["resume_blocked"]
        assert send_command(a, draft(held, "room.resume", {}))["error"] == "PLAYERS_OFFLINE"
        worker = worker_for(room["room_id"])
        with worker.lock:
            worker.close()
        assert view(a) == held
        with connected(guest, ws_path) as b:
            ready = b.receive_json()
            assert ready["status"] == "suspended" and not ready["resume_blocked"]
            command(a, view(a), "room.resume", {})
            restored = view(a)
            assert restored["status"] == "running" and restored["battle"] == board["battle"]
        deadline = monotonic() + 5
        while (paused := view(a)).get("pause_reason") is None and monotonic() < deadline:
            sleep(.05)
        stop = draft(paused, "room.abandon", {})
        assert send_command(a, stop)["accepted"]
        result_path = base + "/me/coop/matches/" + paused["match_id"]
        assert send_command(a, stop)["accepted"]
        assert view(a)["status"] == "settled"
        for index, account in enumerate((host, guest), start=1):
            result = check(account.get(result_path))
            assert result["status"] == "abandoned" and result["seat_no"] == index
            assert result["detail"]["vitality"] == board["battle"]["team"][index - 1]["vitality"]
    host.close()
    guest.close()
    print("Offline removal, room closure, live read-only hands, host suspension and settlement passed")


def verify():
    first, first_id = signup(1)
    second, second_id = signup(2)
    outsider, _ = signup(3)
    check(first.get("/internal/ready"))
    create_request = {"request_id": str(uuid4())}
    with client() as anonymous:
        check(anonymous.post(base + "/coop/rooms", json=create_request), 401)
    room = check(first.post(base + "/coop/rooms", json=create_request), 201)
    assert room == check(first.post(base + "/coop/rooms", json=create_request), 201)
    room_id = room["room_id"]
    worker = worker_for(room_id)
    path = base + "/coop/rooms/" + room_id
    check(outsider.get(path), 404)
    join_request = {"request_id": str(uuid4()), "invite_code": room["invite_code"]}
    second_seat = check(second.post(base + "/coop/rooms/join", json=join_request))
    assert second_seat["seat_no"] == 2
    assert check(second.get(base + "/me/coop/rooms"))["rooms"][0]["room_id"] == room_id
    ws_path = ORIGIN.replace("https://", "wss://", 1) + path + "/stream?protocol_version=1&capabilities=end_action_v2,unlimited_relics_v2"
    for rejected, headers in [(outsider, {}), (first, {"Origin": "https://foreign.test"})]:
        try:
            with connected(rejected, ws_path, headers=headers):
                raise AssertionError("unauthorized WebSocket connected")
        except (WebSocketDisconnect, InvalidStatus):
            pass

    print("Rooms and both denied WSS handshakes verified")
    other_room = check(outsider.post(base + "/coop/rooms", json={"request_id": str(uuid4())}), 201)
    other_path = f"{base}/coop/rooms/{other_room['room_id']}"
    with ThreadPoolExecutor(max_workers=1) as executor:
        with transaction(room_id) as db:
            locked_room(db, room_id)
            other = executor.submit(outsider.get, other_path)
            assert check(other.result(timeout=5))["room_id"] == other_room["room_id"]
    print("A second room can read its committed view while the first room holds a write transaction")
    with connected(first, ws_path) as a, connected(second, ws_path) as b:
        assert a.receive_json()["seat_no"] == 1
        assert b.receive_json()["seat_no"] == 2
        print("Both signed-in seats received their initial WSS snapshots")
        for ws, role in [(a, "P01"), (b, "P04")]:
            command(ws, view(ws), "lobby.set_character", {"character_id": role})
            command(ws, view(ws), "lobby.set_ready", {"ready": True})
        command(a, ready_view(a), "lobby.start", {})
        opening = view(a)
        assert opening["phase"] == "route_vote"
        node = opening["reachable_node_ids"][0]
        first_vote = draft(opening, "route.vote", {"node_id": node})
        trigger = f"coop_fault_{tag}"
        with engine.begin() as db:
            execute(db, f"""
                CREATE TRIGGER {trigger} BEFORE INSERT ON coop_journal FOR EACH ROW
                BEGIN
                    IF NEW.room_id = '{room_id}' AND JSON_UNQUOTE(JSON_EXTRACT(NEW.operation, '$.command.command_id')) = '{first_vote["command_id"]}' THEN
                        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'verification: rejected journal write';
                    END IF;
                END
            """)
        try:
            process = worker.process
            failure = send_command(a, first_vote)
            assert failure["accepted"] is False and failure["error"] == "TEMPORARILY_UNAVAILABLE", failure
            assert view(a) == opening
            assert worker.process is process, "a room rollback should not restart its rule worker"
        finally:
            with engine.begin() as db:
                execute(db, f"DROP TRIGGER {trigger}")
        accepted = send_command(a, first_vote)
        assert accepted["accepted"], accepted
        with engine.connect() as db:
            committed = one(db, "SELECT journal_seq FROM coop_rooms WHERE room_id=:room", room=room_id)["journal_seq"]
        assert send_command(a, first_vote) == accepted
        with engine.connect() as db:
            assert one(db, "SELECT journal_seq FROM coop_rooms WHERE room_id=:room", room=room_id)["journal_seq"] == committed
        print("MySQL rejected the journal insert, preserved the view, and accepted one retry of the same command")
        vote = view(a)
        assert vote["vote"] == node
        with worker.lock:
            worker.close()
        recovered = view(a)
        assert recovered == vote, (recovered["revision"], vote["revision"])
        command(b, view(b), "route.vote", {"node_id": node})
        update = b.receive_json()
        assert update["type"] == "room_update" and update["revision"] == update["base_revision"] + 1
        assert update["events"][0]["type"] == "vote_resolved" and update["events"][0]["data"]["selected_id"] == node
        board_a, board_b = view(a), view(b)
        assert board_a["phase"] == board_b["phase"] == "battle"
        assert board_a["battle"]["tasks"] == board_b["battle"]["tasks"]
        own_ids = {card["card_id"] for card in board_a["battle"]["personal"]["hand"]}
        other_ids = {card["card_id"] for card in board_b["battle"]["personal"]["hand"]}
        assert own_ids.isdisjoint(other_ids)
        public_copy = json.dumps(board_b)
        assert all(json.dumps(card) not in public_copy for card in own_ids)
        assert "rng_state" not in public_copy and "root_seed" not in public_copy
        with worker.lock:
            worker.close()
        assert view(a) == board_a
        for ws in [a, b]:
            state = view(ws)
            command(ws, state, "room.suspend_confirm", {})
        assert view(a)["status"] == "suspended"

    deadline = monotonic() + 12
    while monotonic() < deadline:
        state = check(first.get(path))
        if not any(seat["online"] for seat in state["seats"]):
            break
        sleep(0.05)
    assert not any(seat["online"] for seat in state["seats"]), state["seats"]

    with worker.lock:
        worker.close()
    assert check(first.get(path)) == state
    with engine.begin() as db:
        row = one(db, "SELECT * FROM coop_rooms WHERE room_id=:room", room=room_id)
        assert row["state"] == "suspended" and 0 < row["checkpoint_seq"] < row["journal_seq"]
        seats = execute(db, "SELECT user_id FROM coop_members WHERE room_id=:room ORDER BY seat_no", room=room_id).scalars()
        assert list(seats) == [first_id, second_id]
        match_id = state["match_id"]
        trigger = f"coop_result_fault_{tag}"
        execute(db, f"""
            CREATE TRIGGER {trigger} BEFORE INSERT ON match_players FOR EACH ROW
            BEGIN
                IF NEW.match_id = '{match_id}' AND NEW.seat_no = 2 THEN
                    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'verification: rejected second seat result';
                END IF;
            END
        """)
    try:
        try:
            with transaction(room_id) as db:
                room = locked_room(db, room_id)
                worker.write(db, room, "tick", first_id, accepted_at_ms=timestamp() + 8 * 86400000)
                worker.checkpoint(db, room)
            raise AssertionError("the terminal transaction was not rolled back")
        except DBAPIError as error:
            assert error.orig.args[0] == 1644, error
        assert check(first.get(path)) == state
        with engine.connect() as db:
            assert one(db, "SELECT 1 FROM matches WHERE match_id=:match", match=match_id) is None
            assert one(db, "SELECT 1 FROM match_players WHERE match_id=:match", match=match_id) is None
    finally:
        with engine.begin() as db:
            execute(db, f"DROP TRIGGER {trigger}")

    with transaction(room_id) as db:
        row = locked_room(db, room_id)
        worker.write(db, row, "tick", first_id, accepted_at_ms=timestamp() + 8 * 86400000)
        worker.checkpoint(db, row)
        worker.checkpoint(db, row)
        assert one(db, "SELECT COUNT(*) AS count FROM match_players WHERE match_id=:match", match=match_id)["count"] == 2
    result_path = base + "/me/coop/matches/" + match_id
    result_a = check(first.get(result_path))
    result_b = check(second.get(result_path))
    assert result_a["status"] == result_b["status"] == "abandoned"
    assert [result_a["seat_no"], result_b["seat_no"]] == [1, 2]
    assert result_a["detail"]["cards"] != result_b["detail"]["cards"]
    check(outsider.get(result_path), 404)
    print("MySQL rolled back the failed settlement and committed exactly one result per seat on retry")
    for connection in (first, second, outsider):
        connection.close()
    with worker.lock:
        worker.close()
    print("Coop MySQL/" + ("WSS" if use_tls else "ASGI stream") + " checks passed")


def verify_weekly():
    host, _ = signup(31)
    guest, _ = signup(32)
    room = check(host.post(base + "/coop/rooms", json={"request_id": str(uuid4()), "is_public": True,
                                                        "room_name": "每周反馈验证", "password": "room-password"}), 201)
    check(guest.post(base + "/coop/lobby/join", json={"request_id": str(uuid4()), "room_id": room["room_id"], "password": "room-password"}))
    room_id = room["room_id"]
    worker = worker_for(room_id)
    path = ORIGIN.replace("https://", "wss://", 1) + base + "/coop/rooms/" + room_id + "/stream?protocol_version=1&capabilities=end_action_v2,unlimited_relics_v2"

    old_relic_client = path.replace(",unlimited_relics_v2", "")
    with connected(host, old_relic_client) as legacy:
        state = legacy.receive_json()
        assert send_command(legacy, draft(state, "lobby.start", {}))["error"] == "VERSION_MISMATCH"

    def signal_reply(ws):
        for _ in range(30):
            response = ws.receive_json()
            if response["type"] == "coop.signal":
                return response
        raise AssertionError("missing signal")

    with connected(host, path) as a, connected(guest, path) as b:
        a.receive_json()
        b.receive_json()
        for stream, role in ((a, "P01"), (b, "P04")):
            command(stream, view(stream), "lobby.set_character", {"character_id": role})
            command(stream, view(stream), "lobby.set_ready", {"ready": True})
        command(a, ready_view(a), "lobby.start", {})
        opening = view(a)
        node = opening["reachable_node_ids"][0]
        with engine.connect() as db:
            journal = one(db, "SELECT journal_seq FROM coop_rooms WHERE room_id=:room", room=room_id)["journal_seq"]
        a.send_json({"type": "coop.signal", "phase_id": opening["phase_id"], "kind": "route", "target_id": node})
        sent, received = signal_reply(a), signal_reply(b)
        assert sent["accepted"] and sent == received and received["seat_no"] == 1
        assert received["expires_at_ms"] > timestamp() and received["target_id"] == node
        a.send_json({"type": "coop.signal", "phase_id": opening["phase_id"], "kind": "wait", "target_id": ""})
        assert signal_reply(a)["error"] == "SIGNAL_RATE_LIMITED"
        b.send_json({"type": "coop.signal", "phase_id": opening["phase_id"], "kind": "task", "target_id": "private-candidate"})
        assert signal_reply(b)["error"] == "INVALID_TARGET"
        assert view(a)["revision"] == opening["revision"]
        with engine.connect() as db:
            assert one(db, "SELECT journal_seq FROM coop_rooms WHERE room_id=:room", room=room_id)["journal_seq"] == journal
        print("Signals: real sender/target, fanout, limit, target privacy, unchanged revision and MySQL journal")
        for stream in (a, b):
            command(stream, view(stream), "route.vote", {"node_id": node})
        state_a, state_b = view(a), view(b)
        assert state_a["battle"]["end_action_version"] == 2
        payload = {"type": "end_turn", "battle_id": state_a["battle"]["battle_id"], "round_index": 1}
        simultaneous = draft(state_b, "battle.action", payload)
        ended = draft(state_a, "battle.action", payload)
        assert send_command(a, ended)["accepted"]
        assert send_command(b, simultaneous)["error"] == "ROUND_END_CONFIRMATION_REQUIRED"
        assert send_command(a, ended)["accepted"]
        assert view(a)["battle"]["round_index"] == 1
        with worker.lock:
            worker.close()
        restored = view(a)
        assert restored["battle"]["can_cancel_end"]
        command(a, restored, "battle.action", {**payload, "type": "cancel_end_turn"})
        assert not view(a)["battle"]["team"][0]["ended"]
        command(b, view(b), "battle.action", payload)
        final = draft(view(a), "battle.action", {**payload, "confirm_round_end": True})
        command_started = monotonic()
        assert send_command(a, final)["accepted"]
        latency = (monotonic() - command_started) * 1000
        advanced = view(a)
        assert advanced["battle"]["round_index"] == 2
        assert send_command(a, final)["accepted"]
        assert view(a)["revision"] == advanced["revision"]
        with worker.lock:
            worker.close()
        assert view(a)["battle"]["round_index"] == 2
        print(f"End action v2: simultaneous final gate, repeat, cancellation, worker recovery, one round; final {latency:.1f}ms")
    try:
        with connected(host, old_relic_client) as legacy:
            legacy.receive_json()
            raise AssertionError("an incompatible client entered an ability-2 run")
    except WebSocketDisconnect as error:
        assert error.code == 1008
    except ConnectionClosedError as error:
        assert error.rcvd.code == 1008 and error.rcvd.reason == "VERSION_MISMATCH"
    host.close()
    guest.close()
    with worker.lock:
        worker.close()
    print("Weekly feedback " + ("TLS WSS" if use_tls else "ASGI/MySQL") + " checks passed")


if __name__ == "__main__":
    with network():
        verify_tls() if use_tls else verify()
        if not use_tls:
            verify_directory()
        verify_management()
        verify_weekly()
