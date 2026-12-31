"""Measure committed WSS receipts with 50 ms emulated delay in each direction."""

import argparse
import asyncio
import json
import math
import os
import ssl
from pathlib import Path
from time import perf_counter
from uuid import uuid4

import httpx
from websockets.asyncio.client import connect


ROLES = ("P01", "P04", "P03", "P02")
CAPABILITIES = "end_action_v2,unlimited_relics_v2"


class Seat:
    def __init__(self, socket):
        self.ws = socket
        self.state = None
        self.changed = asyncio.Event()
        self.pending = {}
        self.reader = asyncio.create_task(self._read())

    async def _read(self):
        try:
            async for frame in self.ws:
                message = json.loads(frame)
                if message["type"] in ("room_snapshot", "room_update"):
                    self.state = message
                    self.changed.set()
                elif future := self.pending.get(message.get("command_id")):
                    if not future.done():
                        future.set_result(message)
        finally:
            self.changed.set()
            for future in self.pending.values():
                if not future.done():
                    future.set_exception(RuntimeError("WSS disconnected"))

    async def wait(self, check):
        async with asyncio.timeout(30):
            while not (self.state and check(self.state)):
                self.changed.clear()
                if self.reader.done():
                    raise RuntimeError("WSS disconnected")
                await self.changed.wait()
        return self.state

    async def command(self, action, payload, delay):
        view = self.state
        command_id = str(uuid4())
        future = self.pending[command_id] = asyncio.get_running_loop().create_future()
        frame = json.dumps({
            "type": "command", "protocol_version": 1, "room_id": view["room_id"],
            "match_id": view["match_id"], "phase_id": view["phase_id"],
            "command_id": command_id, "expected_revision": view["revision"],
            "expected_seat_revision": view["seat_revision"], "action": action, "payload": payload,
        })
        started = perf_counter()
        try:
            await asyncio.sleep(delay)
            await self.ws.send(frame)
            receipt = await asyncio.wait_for(future, timeout=30)
            received = perf_counter()
            await asyncio.sleep(delay)
            assert receipt["accepted"], (action, view["seat_no"], receipt)
            assert receipt["command_id"] == command_id
            return {"room": view["room_id"], "seat": view["seat_no"],
                    "ms": (perf_counter() - started) * 1000,
                    "send_to_receipt_ms": (received - started - delay) * 1000,
                    "revision": receipt["revision"]}
        finally:
            self.pending.pop(command_id)


async def exercise(args):
    context = ssl.create_default_context(cafile=args.certificate)
    clients = []
    seats = []
    samples = {}
    probes = []
    probe_task = None
    api = args.origin + "/api/v1"
    delay = args.rtt_ms / 2000
    tag = uuid4().hex[:9]
    sessions = json.loads(args.session_file.read_text()) if args.session_file and args.session_file.is_file() else None
    if sessions is not None:
        assert len(sessions) == args.rooms * len(ROLES), "test session count does not match the matrix"
    allocated_sessions = []

    async def request(client, method, path, body=None):
        response = await client.request(method, api + path, json=body)
        response.raise_for_status()
        return response.json()

    async def step(name, rows, action, payload):
        index_by_room = {room_id: i for i, room_id in enumerate(dict.fromkeys(seat.state["room_id"] for seat in rows))}

        async def scheduled(seat):
            # Start each room on its own clock. All authenticated sockets stay
            # connected. The zero-gap profile remains the synchronized burst.
            offset = index_by_room[seat.state["room_id"]] * args.room_gap_ms / 1000
            if offset:
                await asyncio.sleep(offset)
            return await seat.command(action, payload(seat), delay)

        samples[name] = await asyncio.gather(*(scheduled(seat) for seat in rows))
        print(name, summary(samples[name]), flush=True)

    async def observe_single_player_site():
        async with httpx.AsyncClient(trust_env=False, timeout=5) as client:
            while True:
                started = perf_counter()
                try:
                    response = await client.get("http://127.0.0.1:18445/internal/ready")
                    probes.append({"status": response.status_code, "ms": round((perf_counter() - started) * 1000, 2)})
                except httpx.HTTPError as exc:
                    probes.append({"error": type(exc).__name__})
                await asyncio.sleep(0.5)

    try:
        rooms = []
        for room_index in range(args.rooms):
            group = []
            for i in range(len(ROLES)):
                # Independent test origins exercise real signup without sharing its IP limit.
                client = httpx.AsyncClient(verify=context, trust_env=False, timeout=30,
                                           headers={"Origin": args.origin, "X-Forwarded-For": f"198.18.{room_index}.{1 + (int(tag[:2], 16) * 4 + i) % 254}"})
                clients.append(client)
                if sessions is None:
                    await request(client, "POST", "/auth/register",
                                  {"username": f"cap_{tag}_{room_index}_{i}", "password": "isolated-capacity-only"})
                    allocated_sessions.append(dict(client.cookies))
                else:
                    client.cookies.update(sessions[room_index * len(ROLES) + i])
                group.append(client)
            room = await request(group[0], "POST", "/coop/rooms", {"request_id": str(uuid4())})
            for client in group[1:]:
                await request(client, "POST", "/coop/rooms/join",
                              {"request_id": str(uuid4()), "invite_code": room["invite_code"]})
            rows = []
            for client in group:
                cookie = "; ".join(f"{name}={value}" for name, value in client.cookies.items())
                ws = await connect(f"{api.replace('https://', 'wss://', 1)}/coop/rooms/{room['room_id']}/stream"
                                   f"?protocol_version=1&capabilities={CAPABILITIES}", ssl=context,
                                   origin=args.origin, additional_headers={"Cookie": cookie}, open_timeout=20,
                                   proxy=None, max_size=4 * 1024 * 1024)
                seat = Seat(ws)
                seats.append(seat)
                rows.append(seat)
                await client.aclose()
            rooms.append(rows)
        await asyncio.gather(*(seat.wait(lambda s: len(s["seats"]) == 4 and all(p["online"] for p in s["seats"])) for seat in seats))
        if sessions is None and args.session_file:
            descriptor = os.open(args.session_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(descriptor, "w") as file:
                json.dump(allocated_sessions, file)
        print(f"Established {len(rooms)} rooms and {len(seats)} TLS WebSockets", flush=True)
        if args.probe_colocated_api:
            probe_task = asyncio.create_task(observe_single_player_site())
        await step("lobby.set_character", seats, "lobby.set_character",
                   lambda seat: {"character_id": ROLES[seat.state["seat_no"] - 1]})
        await asyncio.gather(*(seat.wait(lambda s: all(p["character_id"] for p in s["seats"])) for seat in seats))
        await step("lobby.set_ready", seats, "lobby.set_ready", lambda _: {"ready": True})
        hosts = [group[0] for group in rooms]
        await asyncio.gather(*(seat.wait(lambda s: s["start_blocked"] == "") for seat in hosts))
        await step("lobby.start", hosts, "lobby.start", lambda _: {})
        await asyncio.gather(*(seat.wait(lambda s: s.get("phase") == "route_vote") for seat in seats))
        await step("route.vote", seats, "route.vote", lambda seat: {"node_id": seat.state["reachable_node_ids"][0]})
        await asyncio.gather(*(seat.wait(lambda s: s.get("phase") == "battle") for seat in seats))
        def end_turn(seat):
            battle = seat.state["battle"]
            return {"type": "end_turn", "battle_id": battle["battle_id"],
                    "round_index": battle["round_index"], "confirm_round_end": True}
        await step("battle.end_turn", seats, "battle.action", end_turn)
        await asyncio.gather(*(seat.wait(lambda s: s["battle"]["round_index"] == 2) for seat in seats))
        result = {key: summary(values) for key, values in samples.items()}
        args.output.write_text(json.dumps({"rooms": len(rooms), "wss": len(seats), "rtt_ms": args.rtt_ms,
                                          "target_ms": 300, "room_gap_ms": args.room_gap_ms, "results": result,
                                          "single_player_api_probes": probes, "samples": samples}, indent=2) + "\n")
        return 0 if all(v["p95_ms"] <= 300 for v in result.values()) else 1
    finally:
        if probe_task:
            probe_task.cancel()
            await asyncio.gather(probe_task, return_exceptions=True)
        await asyncio.gather(*(seat.ws.close() for seat in seats), return_exceptions=True)
        await asyncio.gather(*(seat.reader for seat in seats), return_exceptions=True)
        await asyncio.gather(*(client.aclose() for client in clients), return_exceptions=True)


def summary(samples):
    values = sorted(s["ms"] for s in samples)
    n = len(values)
    return {"n": n, "p50_ms": round(values[math.ceil(n * .5) - 1], 2),
            "p95_ms": round(values[math.ceil(n * .95) - 1], 2), "max_ms": round(values[-1], 2)}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--origin", required=True, choices=("https://127.0.0.1:18546",))
    parser.add_argument("--certificate", required=True)
    parser.add_argument("--rooms", type=int, default=20, choices=range(1, 21))
    parser.add_argument("--rtt-ms", type=int, default=100, choices=range(0, 1001), metavar="0..1000")
    parser.add_argument("--session-file", type=Path,
                        help="optional credential cache in a private temp directory, never in evidence")
    parser.add_argument("--room-gap-ms", type=int, default=0, choices=range(0, 1001), metavar="0..1000")
    parser.add_argument("--probe-colocated-api", action="store_true")
    parser.add_argument("--output", type=Path, required=True)
    raise SystemExit(asyncio.run(exercise(parser.parse_args())))
