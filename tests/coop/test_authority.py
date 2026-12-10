#!/usr/bin/env python3
"""Exercise the internal command transport in a real headless Godot process."""
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from uuid import UUID

ROOT = Path(__file__).resolve().parents[2]
ROOM = "4d0e322d-e7f2-4d22-848d-b4b6de5da278"


class AuthorityTest(unittest.TestCase):
    def setUp(self):
        user_dir = tempfile.TemporaryDirectory(prefix="kapai-coop-")
        self.addCleanup(user_dir.cleanup)
        self.user_dir = user_dir.name
        self.worker = self.start_worker()
        self.generation = {}
        self.command_no = 0
        self.clock = 0
        self.transcript = []

    def start_worker(self):
        worker = subprocess.Popen(
            [
                os.environ.get("GODOT_BIN", "godot"), "--headless", "--path", str(ROOT),
                "--script", "res://src/coop/headless_authority.gd",
            ],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, universal_newlines=True,
            env={**os.environ, "XDG_DATA_HOME": self.user_dir, "GODOT_SILENCE_ROOT_WARNING": "1"},
        )
        self.addCleanup(worker.stdout.close)
        self.addCleanup(self.stop_worker, worker)
        return worker

    def stop_worker(self, worker):
        if not worker.stdin.closed:
            worker.stdin.close()
        try:
            status = worker.wait(timeout=5)
        except subprocess.TimeoutExpired:
            worker.kill()
            worker.wait()
            raise
        self.assertEqual(status, 0)

    def rpc(self, op, account="1", **payload):
        self.clock += 1
        request = {
            "op": op, "room_id": ROOM, "account_id": account,
            "accepted_at_ms": self.clock, **payload,
        }
        reply = self.transmit(self.worker, request)
        self.transcript.append((request, reply))
        return reply

    def transmit(self, worker, request):
        worker.stdin.write(json.dumps(request, ensure_ascii=False) + "\n")
        worker.stdin.flush()
        for line in worker.stdout:
            if line.startswith("COOP\t"):
                return json.loads(line[5:])
        self.fail("The authority process did not respond to " + request["op"])

    def enter(self, account):
        self.assertTrue(self.rpc("create" if account == "1" else "join", account, nickname="席 " + account)["accepted"])
        connection = self.rpc("attach", account)
        self.generation[account] = connection["generation"]
        return connection["snapshot"]

    def draft(self, snapshot, action, payload):
        self.command_no += 1
        return {
            "type": "command", "protocol_version": 1,
            "room_id": ROOM, "match_id": snapshot["match_id"], "command_id": str(UUID(int=self.command_no)),
            "phase_id": snapshot["phase_id"], "expected_revision": snapshot["revision"],
            "expected_seat_revision": snapshot["seat_revision"], "action": action, "payload": payload,
        }

    def submit(self, account, command, generation=None):
        return self.rpc(
            "submit", account, generation=generation or self.generation[account],
            command=command, start={"match_id": str(UUID(int=900)), "seed": "42", **getattr(self, "start_capabilities", {})},
        )

    def test_cancel_confirmation_restart_and_races(self):
        self.start_capabilities = {"end_action_version": 2, "relic_capacity_version": 2}
        for account in ("1", "2"):
            state = self.enter(account)
            self.assertTrue(self.submit(account, self.draft(state, "lobby.set_character", {"character_id": "P01" if account == "1" else "P04"}))["accepted"])
            self.assertTrue(self.submit(account, self.draft(self.rpc("snapshot", account), "lobby.set_ready", {"ready": True}))["accepted"])
        self.assertTrue(self.submit("1", self.draft(self.rpc("snapshot"), "lobby.start", {}))["accepted"])
        first = self.rpc("snapshot")
        node = first["reachable_node_ids"][0]
        for account in ("1", "2"):
            self.assertTrue(self.submit(account, self.draft(self.rpc("snapshot", account), "route.vote", {"node_id": node}))["accepted"])
        state = self.rpc("snapshot")
        self.assertEqual(state["battle"]["end_action_version"], 2)
        self.assertEqual(state["personal"]["relic_slots"], -1)
        self.assertEqual(state["relic_capacity_version"], 2)
        payload = {"battle_id": state["battle"]["battle_id"], "round_index": 1, "type": "end_turn"}
        simultaneous = self.draft(self.rpc("snapshot", "2"), "battle.action", payload)
        ended = self.draft(state, "battle.action", payload)
        self.assertTrue(self.submit("1", ended)["accepted"])
        self.assertEqual(self.submit("2", simultaneous)["error"], "ROUND_END_CONFIRMATION_REQUIRED")
        self.assertTrue(self.submit("1", ended)["accepted"], "same id returns its original receipt")
        record = self.rpc("checkpoint")["checkpoint"]
        self.assertEqual(record["state"]["match"]["end_action_version"], 2)
        self.assertEqual(record["state"]["match"]["relic_capacity_version"], 2)
        self.stop_worker(self.worker)
        self.worker = self.start_worker()
        self.assertTrue(self.rpc("restore", checkpoint=record)["accepted"])
        self.assertEqual(self.rpc("snapshot")["personal"]["relic_slots"], -1)
        self.assertTrue(self.rpc("snapshot")["battle"]["can_cancel_end"])
        confirm = self.draft(self.rpc("snapshot", "2"), "battle.action", {**payload, "confirm_round_end": True})
        cancel = self.draft(self.rpc("snapshot"), "battle.action", {**payload, "type": "cancel_end_turn"})
        self.assertTrue(self.submit("1", cancel)["accepted"])
        self.assertTrue(self.submit("2", confirm)["accepted"])
        self.assertEqual(self.rpc("snapshot")["battle"]["round_index"], 1)
        final = self.draft(self.rpc("snapshot"), "battle.action", {**payload, "confirm_round_end": True})
        self.assertTrue(self.submit("1", final)["accepted"])
        advanced = self.rpc("snapshot")
        self.assertEqual(advanced["battle"]["round_index"], 2)
        self.assertTrue(self.submit("1", final)["accepted"])
        self.assertEqual(self.rpc("snapshot")["revision"], advanced["revision"])
        self.assertEqual(self.submit("1", cancel)["revision"], self.submit("1", cancel)["revision"])
        old = self.draft(advanced, "battle.action", {**payload, "type": "cancel_end_turn"})
        self.assertEqual(self.submit("1", old)["error"], "STALE_PHASE")
        checkpoint = self.rpc("checkpoint")["checkpoint"]
        self.stop_worker(self.worker)
        self.worker = self.start_worker()
        self.assertTrue(self.rpc("restore", checkpoint=checkpoint)["accepted"])
        self.assertEqual(self.rpc("snapshot")["battle"]["round_index"], 2)

    def test_lobby_transactions(self):
        info = self.rpc("info")
        self.assertEqual(info["content_version"], "campus_four_year_relics.v2")
        self.assertEqual(info["map_version"], 3)
        self.assertEqual(self.rpc("snapshot")["error"], "ROOM_NOT_FOUND")
        host = self.enter("1")
        self.assertEqual(host["start_blocked"], "NOT_ENOUGH_PLAYERS")
        self.assertEqual(self.submit("1", self.draft(host, "lobby.start", {}))["error"], "NOT_ENOUGH_PLAYERS")
        self.assertEqual(self.rpc("snapshot", "5")["error"], "NOT_ROOM_MEMBER")
        for account in ["2", "3", "4"]:
            guest = self.enter(account)
            self.assertEqual(guest["seat_no"], int(account))
        self.assertEqual(self.rpc("join", "5", nickname="extra")["error"], "ROOM_FULL")
        self.assertEqual(self.rpc("join", "2", nickname="new nickname")["seat_no"], 2)
        draft = self.draft(host, "lobby.set_character", {"character_id": "P04"})
        self.assertTrue(self.submit("1", {**draft, "expected_revision": 7})["accepted"])
        accepted = self.submit("1", {**draft, "expected_revision": 7})
        self.assertEqual(accepted["revision"], 9)
        self.assertEqual(self.submit("1", draft)["error"], "COMMAND_ID_CONFLICT")
        self.assertEqual(self.submit("1", self.draft(host, "lobby.set_ready", {"ready": True}))["error"], "STALE_REVISION")
        old_device = self.generation["1"]
        self.generation["1"] = self.rpc("attach")["generation"]
        self.assertEqual(self.submit("1", draft, old_device)["error"], "SEAT_TAKEN_OVER")
        self.assertEqual(self.rpc("detach", generation=old_device)["error"], "SEAT_TAKEN_OVER")
        self.assertEqual(self.submit("1", {**draft, "expected_revision": 7}), accepted)
        self.assertEqual(self.submit("1", {**draft, "seat_no": 2})["error"], "INVALID_COMMAND")
        for account in ["1", "2", "3", "4"]:
            view = self.rpc("snapshot", account)
            self.assertNotIn("account_id", json.dumps(view))
            self.assertNotIn("generation", json.dumps(view))
            self.assertTrue(self.submit(account, self.draft(view, "lobby.set_character", {"character_id": "P04"}))["accepted"])
            view = self.rpc("snapshot", account)
            self.assertTrue(self.submit(account, self.draft(view, "lobby.set_ready", {"ready": True}))["accepted"])
        host = self.rpc("snapshot")
        self.assertEqual(host["start_blocked"], "")
        self.assertTrue(self.rpc("detach", "4", generation=self.generation["4"])["accepted"])
        self.assertEqual(self.rpc("snapshot")["start_blocked"], "PLAYERS_NOT_READY")
        self.generation["4"] = self.rpc("attach", "4")["generation"]
        leave = self.draft(self.rpc("snapshot"), "lobby.leave", {})
        confirmation = self.submit("1", leave)
        self.assertTrue(confirmation["accepted"])
        self.assertEqual(self.submit("1", leave), confirmation)
        self.assertEqual(self.rpc("snapshot", "2")["host_seat_no"], 2)
        self.assertEqual(self.rpc("snapshot")["error"], "NOT_ROOM_MEMBER")
        host = self.rpc("snapshot", "2")
        start = self.draft(host, "lobby.start", {})
        receipt = self.submit("2", start)
        self.assertTrue(receipt["accepted"], receipt)
        self.assertEqual(self.submit("2", start), receipt)
        self.assertEqual(self.rpc("join", "1", nickname="vacant")["error"], "ROOM_ALREADY_STARTED")
        self.assertEqual(self.rpc("join", "4", nickname="duplicate")["seat_no"], 4)
        host = self.rpc("snapshot", "2")
        self.assertEqual(host["phase"], "route_vote")
        self.assertNotEqual(host["match_id"], ROOM)
        choice = host["reachable_node_ids"][0]
        for account in ["2", "3", "4"]:
            view = self.rpc("snapshot", account)
            vote = self.draft(view, "route.vote", {"node_id": choice})
            self.assertTrue(self.submit(account, vote)["accepted"])
        host = self.rpc("snapshot", "2")
        self.assertEqual(host["current_node_id"], choice)
        self.assertEqual(host["last_vote"]["counts"][choice], 3)
        self.assertEqual(host["battle"]["team"][0]["seat_no"], 2)


    def test_replay_and_disconnect(self):
        for account in ["1", "2"]:
            view = self.enter(account)
            selected = self.draft(view, "lobby.set_character", {"character_id": "P01" if account == "1" else "P04"})
            self.assertTrue(self.submit(account, selected)["accepted"])
            view = self.rpc("snapshot", account)
            self.assertTrue(self.submit(account, self.draft(view, "lobby.set_ready", {"ready": True}))["accepted"])
        host = self.rpc("snapshot")
        self.assertTrue(self.submit("1", self.draft(host, "lobby.start", {}))["accepted"])
        host = self.rpc("snapshot")
        self.assertTrue(self.submit("1", self.draft(host, "route.vote", {"node_id": host["reachable_node_ids"][0]}))["accepted"])
        host = self.rpc("snapshot")
        deadline = host["deadline_at"]
        phase = host["phase_id"]
        for account in ["1", "2"]:
            self.assertTrue(self.rpc("detach", account, generation=self.generation[account])["accepted"])
        view = self.rpc("snapshot")
        self.assertEqual(view["status"], "suspended")
        self.assertEqual(view["phase_id"], phase)
        self.assertGreater(view["remaining_ms"], 0)
        self.assertLess(view["remaining_ms"], deadline)
        self.clock = deadline + 100
        self.assertEqual(self.rpc("tick")["revision"], view["revision"])
        rejoined = self.rpc("attach")
        self.generation["1"] = rejoined["generation"]
        view = rejoined["snapshot"]
        self.assertEqual(view["status"], "running")
        self.assertGreater(view["deadline_at"], deadline)
        self.assertEqual(view["phase_id"], phase)
        self.clock = view["deadline_at"]
        self.assertTrue(self.rpc("tick")["accepted"])
        view = self.rpc("snapshot")
        self.assertEqual(view["phase"], "battle")
        self.assertEqual(view["last_vote"]["abstentions"], 1)
        self.assertEqual(view["pause_reason"], "battle_disconnect")
        self.clock += 60000
        self.assertTrue(self.rpc("tick")["accepted"])
        self.assertEqual(self.rpc("snapshot")["status"], "suspended")
        rejoined = self.rpc("attach", "2")
        self.generation["2"] = rejoined["generation"]
        self.assertNotIn("pause_reason", rejoined["snapshot"])
        current = self.rpc("snapshot")
        self.assertNotIn("root_seed", json.dumps(current))
        self.assertNotIn("rng_state", json.dumps(current))
        hand = current["battle"]["personal"]["hand"]
        strategy = next((card for card in hand if card["definition_id"] in ["R3-C-03", "R3-P01-01"]), None)
        self.assertIsNotNone(strategy, "The seed must reach a battle card that opens a private choice")
        checkpoint = self.rpc("checkpoint")["checkpoint"]
        journal_start = len(self.transcript)
        payload = {
            "battle_id": current["battle"]["battle_id"], "round_index": 1,
            "type": "play_card", "card_instance_id": strategy["card_id"],
        }
        played = self.submit("1", self.draft(current, "battle.action", payload))
        self.assertTrue(played["accepted"], played)
        self.assertEqual(self.rpc("checkpoint")["checkpoint"], {})
        self.assertIsNotNone(self.rpc("snapshot")["battle"]["personal"]["choice"])
        self.assertIsNone(self.rpc("snapshot", "2")["battle"]["personal"]["choice"])
        original = self.rpc("snapshot")
        records = list(self.transcript)
        self.stop_worker(self.worker)
        replay = self.start_worker()
        for request, expected in records:
            self.assertEqual(self.transmit(replay, request), expected, request["op"])
        recovered = self.transmit(replay, {"op": "snapshot", "room_id": ROOM, "account_id": "1"})
        self.assertEqual(recovered, original)
        self.stop_worker(replay)

        replay = self.start_worker()
        self.assertEqual(self.transmit(replay, {"op": "restore", "room_id": ROOM, "checkpoint": checkpoint}), {"accepted": True})
        for request, expected in records[journal_start:]:
            self.assertEqual(self.transmit(replay, request), expected, request["op"])


if __name__ == "__main__":
    unittest.main()
