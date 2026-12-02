"""Replay TC-01 against an API snapshot with an isolated development database."""

import hashlib
import json
import os
import sys
from uuid import uuid4

from fastapi.testclient import TestClient

assert os.environ.get("KAPAI_DB_NAME") == "kapai_dev", "Use the development database"
assert len(sys.argv) == 2 and sys.argv[1] in {"before", "after"}
phase = sys.argv[1]
origin = "https://ops-repro.test"
os.environ.update(KAPAI_ORIGIN=origin, KAPAI_ACCOUNTS="1", KAPAI_REGISTRATION="1", KAPAI_CLOUD="1")

from kapai.main import api

slot = "/api/v1/me/saves/current_run"


def document(run_id, revision):
    snapshot = {
        "schema_version": 1, "manifest_id": "campus_four_year_relics",
        "content_version": "campus_four_year_relics.v2", "content_hash": "a" * 64,
        "run_id": run_id, "revision": revision, "random_state": {},
        "payload": {"run": {"run_id": run_id}, "battle": None, "terminal_summary": None,
                    "profile_merge_pending": False, "event_log": []},
    }
    canonical = json.dumps(snapshot, sort_keys=True, separators=(",", ":"))
    snapshot["checksum"] = hashlib.sha256(canonical.encode()).hexdigest()
    return json.dumps(snapshot, sort_keys=True, separators=(",", ":"))


def upload(side, run_id, revision, previous=None):
    body = {"snapshot": document(run_id, 1), "expected_cloud_revision": revision, "request_id": str(uuid4())}
    if previous:
        body["replaces_run_id"] = previous
    response = side.put(slot, json=body)
    detail = response.json()
    return response.status_code, detail.get("detail", "ok")


def main():
    username = "qa_" + uuid4().hex[:16]
    password = uuid4().hex + uuid4().hex
    with TestClient(api, base_url=origin, headers={"Origin": origin}) as first, TestClient(
        api, base_url=origin, headers={"Origin": origin}
    ) as second:
        register = first.post("/api/v1/auth/register", json={"username": username, "password": password})
        assert register.status_code == 201, register.status_code
        try:
            assert second.post("/api/v1/auth/login", json={"identifier": username, "password": password}).status_code == 200
            assert upload(first, "test-run-a", 0) == (200, "ok")
            observed = {"stale_revision": upload(second, "test-run-b", 0)}
            observed["different_run_same_revision"] = upload(second, "test-run-b", 1)
            observed["cloud_after_attempt"] = first.get(slot).json()["run_id"]
            effective = phase == "after"
            assert observed["stale_revision"] == (409, "save_conflict")
            assert observed["different_run_same_revision"] == (
                (409, "active_run_conflict") if effective else (200, "ok")
            )
            assert observed["cloud_after_attempt"] == ("test-run-a" if effective else "test-run-b")
            if effective:
                observed["wrong_approval"] = upload(second, "test-run-b", 1, "wrong-run")
                observed["valid_approval"] = upload(second, "test-run-b", 1, "test-run-a")
                assert observed["wrong_approval"] == (409, "active_run_conflict")
                assert observed["valid_approval"] == (200, "ok")
                assert first.get(slot + "?previous=true").json()["snapshot"] == document("test-run-a", 1)
                observed["prior_backup_unchanged"] = True
            print(json.dumps({"case": "TC-01", "phase": phase, **observed}))
        finally:
            assert first.request("DELETE", "/api/v1/me", json={"password": password}).status_code == 200


if __name__ == "__main__":
    main()
