"""Unit checks for the gateway transaction boundary. WSS/MySQL tests are separate."""
import os
import unittest
from contextlib import contextmanager
from unittest.mock import Mock, patch

from fastapi import HTTPException

for key in ("KAPAI_DB_NAME", "KAPAI_DB_USER", "KAPAI_DB_PASSWORD"):
    os.environ.setdefault(key, "not_used")
os.environ.setdefault("KAPAI_ORIGIN", "https://127.0.0.1:18546")

from kapai.coop import apply_command_batch


class CommandBatchTests(unittest.TestCase):
    def setUp(self):
        self.db = object()
        self.events = []
        self.room = {"room_id": "isolated", "journal_seq": 6}
        self.connection_a, self.connection_b = object(), object()
        self.requests = [(self.connection_a, 1, {"action": "route.vote"}, None, 4, None),
                         (self.connection_b, 2, {"action": "route.vote"}, None, 4, None)]

        @contextmanager
        def transaction(room_id):
            self.assertEqual(room_id, "isolated")
            self.events.append("begin")
            try:
                yield self.db
            except Exception:
                self.events.append("rollback")
                raise
            else:
                self.events.append("commit")

        def execute(db, room, socket, *_args, persist=True):
            self.assertIs(db, self.db)
            self.assertIs(room, self.room)
            self.assertFalse(persist)
            self.events.append(f"write:{'a' if socket is self.connection_a else 'b'}")
            room["journal_seq"] += 1
            room["journal_writes"].append(room["journal_seq"])
            return {"accepted": True, "revision": room["journal_seq"]}, {"revision": 4}

        def authenticate(_db, socket):
            return {"user_id": "a" if socket is self.connection_a else "b"}

        worker = Mock()
        worker.flush_journal.side_effect = lambda *_: self.events.append("journal")
        worker.checkpoint.side_effect = lambda *_: self.events.append("checkpoint")
        self.worker = worker
        mocks = patch.multiple("kapai.coop", transaction=transaction, room_row=Mock(return_value=self.room),
                               session_user=Mock(side_effect=authenticate), stream_action_locked=Mock(side_effect=execute),
                               worker_for=Mock(return_value=worker))
        self.mocks = mocks.start()
        self.addCleanup(mocks.stop)

    def test_ordered_journal_and_one_checkpoint_before_return(self):
        result = apply_command_batch("isolated", self.requests)
        self.assertEqual([answer[0]["revision"] for answer in result], [7, 8])
        self.assertEqual(self.room["journal_writes"], [7, 8])
        self.assertEqual(self.events, ["begin", "write:a", "write:b", "journal", "checkpoint", "commit"])

    def test_journal_write_failure_has_no_success_outcome(self):
        self.worker.flush_journal.side_effect = OSError("fixture write failure")
        with self.assertRaisesRegex(OSError, "fixture write failure"):
            apply_command_batch("isolated", self.requests)
        self.assertEqual(self.events, ["begin", "write:a", "write:b", "rollback"])

    def test_rejected_session_does_not_write_or_discard_other_receipt(self):
        with patch("kapai.coop.session_user", side_effect=[HTTPException(401), {"user_id": "b"}]):
            result = apply_command_batch("isolated", self.requests)
        self.assertEqual(result[0].status_code, 401)
        self.assertTrue(result[1][0]["accepted"])
        self.assertEqual(self.events, ["begin", "write:b", "journal", "checkpoint", "commit"])


if __name__ == "__main__":
    unittest.main()
