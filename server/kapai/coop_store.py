"""Coordinate the MySQL room lock, Godot authority and committed command journal."""

import json
import os
import select
import subprocess
from pathlib import Path
from threading import RLock
from time import monotonic, time_ns
from uuid import uuid4

from sqlalchemy import text

from kapai.db import execute, one

MAX_FRAME = 4 * 1024 * 1024
CHECKPOINT_INTERVAL = 32
CHECKPOINT_STATES = {"suspended", "settled", "closed"}
INSERT_JOURNAL = text("INSERT INTO coop_journal VALUES (:room,:seq,:operation,:receipt)")
PROJECT = Path(__file__).resolve().parents[2]


class Unavailable(RuntimeError):
    pass


def canonical(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), sort_keys=True)


def timestamp():
    return time_ns() // 1_000_000


def allocate_match():
    return {
        "match_id": str(uuid4()),
        "random_targets": True,
        "end_action_version": 2,
        "relic_capacity_version": 2,
        "seed": str(int.from_bytes(os.urandom(8), "big", signed=True)),
    }


class Worker:
    def __init__(self):
        self.process = None
        self.buffer = bytearray()
        self.lock = RLock()
        self.cursors = {}

    def invalidate(self, room_id):
        with self.lock:
            self.cursors.pop(room_id, None)

    def close(self):
        if self.process is not None:
            self.process.kill()
            self.process.wait(timeout=5)
            self.process.stdin.close()
            self.process.stdout.close()
        self.process = None
        self.cursors.clear()
        self.buffer.clear()

    def call(self, operation):
        with self.lock:
            return self._call(operation)

    def _call(self, operation):
        if self.process is None or self.process.poll() is not None:
            self.close()
            if operation["op"] != "info":
                raise Unavailable("RULE_WORKER_UNAVAILABLE")
            command = [
                os.getenv("KAPAI_COOP_GODOT", "godot"), "--headless",
                "--path", os.getenv("KAPAI_COOP_PROJECT", str(PROJECT)),
                "--script", "res://src/coop/headless_authority.gd",
            ]
            try:
                self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            except OSError as error:
                raise Unavailable("RULE_WORKER_UNAVAILABLE") from error
        request = canonical(operation).encode()
        if len(request) > MAX_FRAME:
            raise Unavailable("RULE_FRAME_TOO_LARGE")
        try:
            self.process.stdin.write(request + b"\n")
            self.process.stdin.flush()
            response = self._read()
        except (OSError, ValueError) as error:
            self.close()
            raise Unavailable("RULE_WORKER_UNAVAILABLE") from error
        if response.get("error") == "ROOM_NOT_FOUND":
            raise Unavailable("RULE_WORKER_UNAVAILABLE")
        return response

    def _read(self):
        deadline = monotonic() + 12
        fd = self.process.stdout.fileno()
        while len(self.buffer) < MAX_FRAME:
            remaining = deadline - monotonic()
            if remaining <= 0:
                break
            if b"\n" in self.buffer:
                line, _, self.buffer = self.buffer.partition(b"\n")
                if line.startswith(b"COOP\t"):
                    return json.loads(line[5:])
                continue
            if not select.select([fd], [], [], remaining)[0]:
                break
            chunk = os.read(fd, 32 * 1024)
            if not chunk:
                break
            self.buffer.extend(chunk)
        self.close()
        raise Unavailable("RULE_WORKER_UNAVAILABLE")

    def recover(self, db, room):
        with self.lock:
            self._recover(db, room)

    def _recover(self, db, room):
        if self.process is not None and self.process.poll() is not None:
            self.close()
        room_id = room["room_id"]
        target = room["journal_seq"]
        cursor = self.cursors.get(room_id)
        if cursor == target:
            return
        info = self.call({"op": "info"})
        if (info["content_hash"], info["rules_version"]) != (room["content_hash"], room["rules_version"]):
            raise Unavailable("VERSION_MISMATCH")
        if cursor is None or cursor > target:
            self.call({"op": "evict", "room_id": room_id})
            cursor = 0
            if room["checkpoint_seq"]:
                snapshot = one(db, "SELECT checkpoint FROM coop_rooms WHERE room_id=:room", room=room_id)
                loaded = self.call({
                    "op": "restore", "room_id": room_id, "checkpoint": json.loads(snapshot["checkpoint"]),
                })
                if not loaded.get("accepted"):
                    raise Unavailable(loaded.get("error", "COOP_CHECKPOINT_UNAVAILABLE"))
                cursor = room["checkpoint_seq"]
        records = execute(db, """
            SELECT seq, operation, receipt FROM coop_journal
            WHERE room_id=:room AND seq>:cursor ORDER BY seq
        """, room=room_id, cursor=cursor).mappings()
        for record in records:
            if record["seq"] != cursor + 1 or self._call(json.loads(record["operation"])) != json.loads(record["receipt"]):
                raise Unavailable("COOP_REPLAY_DIVERGED")
            cursor = record["seq"]
        if cursor != target:
            raise Unavailable("COOP_JOURNAL_INCOMPLETE")
        self.cursors[room_id] = cursor

    def write(self, db, room, kind, account, **body):
        room_id = room["room_id"]
        previous_cursor = room["journal_seq"]
        operation = {"op": kind, "room_id": room_id, "account_id": account, "accepted_at_ms": timestamp(), **body}
        if kind == "submit":
            operation["report_replay"] = True
            if operation["command"]["action"] == "lobby.start":
                operation["start"] = allocate_match()
        with self.lock:
            receipt = self._call({**operation, "include_lifecycle": True})
            lifecycle = receipt.pop("_lifecycle", None)
            if receipt.pop("_replayed", False) or not receipt.get("accepted"):
                return receipt
            if kind == "tick" and receipt["revision"] == body.get("previous_revision"):
                return receipt
            sequence = previous_cursor + 1
            self.cursors[room_id] = sequence
        db.info["coop_changed"] = True
        record = {"room": room_id, "seq": sequence, "operation": canonical(operation), "receipt": canonical(receipt)}
        journal = room.get("journal_writes")
        if journal is None:
            db.execute(INSERT_JOURNAL, record)
        else:
            journal.append(record)
        room["journal_seq"] = sequence
        room["lifecycle"] = lifecycle
        return receipt

    def flush_journal(self, db, room):
        records = room.pop("journal_writes", [])
        if records:
            db.execute(INSERT_JOURNAL, records)

    def checkpoint(self, db, room):
        """Persist the journal head and lifecycle together after inserting journal entries."""
        room_id = room["room_id"]
        lifecycle = room.get("lifecycle")
        if lifecycle is None:
            lifecycle = self.call({"op": "lifecycle", "room_id": room_id})
        sequence = room["journal_seq"]
        state = lifecycle["state"]
        checkpoint_seq = room["checkpoint_seq"]
        checkpoint = None
        # The committed journal can replay ordinary phase changes. Capture an
        # initial checkpoint, bound replay between stable checkpoints, and keep
        # suspensions and final results on their existing transaction boundary.
        if (not checkpoint_seq or sequence - checkpoint_seq >= CHECKPOINT_INTERVAL
                or (state != room["state"] and state in CHECKPOINT_STATES)):
            checkpoint = self.call({"op": "checkpoint", "room_id": room_id}).get("checkpoint")
        alarm = lifecycle["alarm"] or None
        if not checkpoint:
            execute(db, "UPDATE coop_rooms SET journal_seq=:seq,state=:status,next_alarm=:alarm WHERE room_id=:room",
                    seq=sequence, status=state, alarm=alarm, room=room_id)
            return
        if state == "settled":
            self._record_result(db, checkpoint)
        execute(db, """
            UPDATE coop_rooms
            SET journal_seq=:seq, checkpoint_seq=:seq, checkpoint=:snapshot, state=:status,next_alarm=:alarm
            WHERE room_id=:room
        """, room=room_id, seq=sequence, snapshot=canonical(checkpoint), status=state, alarm=alarm)

    def _record_result(self, db, checkpoint):
        state = checkpoint["state"]
        match = state["match"]
        match_id = match["match_id"]
        outcome = match["runs"][0]["run"]["outcome"]
        execute(db, """
            INSERT INTO matches (match_id,mode,source,status,game_version,manifest_id,started_at,finished_at)
            VALUES (:id,'coop','server_authoritative',:status,:version,:manifest,FROM_UNIXTIME(:started),UTC_TIMESTAMP(6))
            ON DUPLICATE KEY UPDATE match_id=match_id
        """, id=match_id, status="abandoned" if outcome == "abandoned" else "finished",
                version=f"coop-{checkpoint['rules_version']}", manifest=match["runs"][0]["run"]["manifest_id"],
                started=state["_started_at_ms"] / 1000)
        for seat_no, wrapped in zip(match["_roster"], match["runs"], strict=True):
            player = wrapped["run"]
            user_id = state["_seats"][str(seat_no)]["account_id"]
            result = {"result": outcome, "term": player["term"], "ending_id": player["campaign"]["destination"]}
            detail = {key: player[key] for key in ("vitality", "max_vitality", "money", "cards", "relics", "node_path")}
            execute(db, """
                INSERT INTO match_players (match_id,user_id,seat_no,character_id,difficulty,result,detail)
                SELECT :id,user_id,:seat,:character,:difficulty,:result,:detail FROM users WHERE user_id=:user
                ON DUPLICATE KEY UPDATE seat_no=seat_no
            """, id=match_id, user=user_id, seat=seat_no, character=player["character_id"],
                    difficulty=player["difficulty"], result=canonical(result), detail=canonical(detail))


workers = tuple(Worker() for _ in range(int(os.getenv("KAPAI_COOP_WORKERS", "1"))))
if not workers:
    raise ValueError("KAPAI_COOP_WORKERS must be positive")


def worker_for(room_id):
    return workers[int(room_id[-12:], 16) % len(workers)]


def close_workers():
    for worker in workers:
        with worker.lock:
            worker.close()
