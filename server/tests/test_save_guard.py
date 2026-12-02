"""Pure guard tests; no FastAPI or database connection is imported."""

import unittest

from kapai.save_guard import active_run_id, replacement_allowed


def version(run_id, terminal=False):
    import json

    return {
        "run_id": run_id,
        "snapshot": json.dumps({
            "run_id": run_id,
            "payload": {"terminal_summary": {"result": "won"} if terminal else None},
        }).encode(),
    }


class SaveGuardTests(unittest.TestCase):
    def test_active_run_id(self):
        self.assertEqual(active_run_id(version("run_a")), "run_a")
        self.assertEqual(active_run_id(version("run_a", terminal=True)), "")
        self.assertEqual(active_run_id({"snapshot": b"not-json"}), "")

    def test_same_run_always_continues(self):
        self.assertTrue(replacement_allowed(version("run_a"), "run_a", None))

    def test_other_run_needs_explicit_replacement(self):
        self.assertFalse(replacement_allowed(version("run_a"), "run_b", None))
        self.assertTrue(replacement_allowed(version("run_a"), "run_b", "run_a"))
        self.assertFalse(replacement_allowed(version("run_a"), "run_b", "run_old"))

    def test_finished_run_accepts_a_new_run(self):
        self.assertTrue(replacement_allowed(version("run_a", terminal=True), "run_b", None))


if __name__ == "__main__":
    unittest.main()
