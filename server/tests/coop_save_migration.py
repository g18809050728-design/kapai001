"""Check an original native cloud save's bytes across the cooperative migration."""

import hashlib
import os
import sys
from pathlib import Path
from uuid import uuid4

from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient

assert os.environ["KAPAI_DB_NAME"] == "kapai_coop_legacy_verify"
os.environ.update(KAPAI_ORIGIN="https://coop-legacy.test", KAPAI_ACCOUNTS="1",
                  KAPAI_REGISTRATION="1", KAPAI_CLOUD="1", KAPAI_COOP="0")

from kapai.main import api
from kapai.runtime import ORIGIN


def check(response, status=200):
    assert response.status_code == status, (response.status_code, response.text)
    return response.json()


def verify(paths):
    migration = Config("server/alembic.ini")
    command.upgrade(migration, "0009_match_details")
    endpoint = "/api/v1/me/saves/current_run"
    clients = []
    for path in paths:
        original = path.read_text(encoding="utf-8")
        # The native save file may end with a line break; the API hashes the exact
        # canonical document emitted by Godot before the file's terminal newline.
        document = original.rstrip("\r\n")
        client = TestClient(api, base_url=ORIGIN, headers={"Origin": ORIGIN})
        assert check(client.get("/internal/ready"))["migration"] == "0009_match_details"
        check(client.post("/api/v1/auth/register", json={
            "username": "old_" + uuid4().hex[:16], "password": "isolated-only-verify",
        }), 201)
        uploaded = check(client.put(endpoint, json={
            "snapshot": document, "expected_cloud_revision": 0, "request_id": str(uuid4()),
        }))
        before = check(client.get(endpoint))
        assert uploaded["cloud_revision"] == 1 and before["snapshot"] == document
        clients.append((client, before))
    command.upgrade(migration, "0010_coop_rooms")
    for client, before in clients:
        after = check(client.get(endpoint))
        assert after == before and check(client.get("/internal/ready"))["migration"] == "0010_coop_rooms"
        fingerprint = hashlib.sha256(after["snapshot"].encode()).hexdigest()
        print(f"Migration preserved {after['manifest_id']} cloud revision {after['cloud_revision']} sha256={fingerprint}")
        client.close()


if __name__ == "__main__":
    originals = [Path(value) for value in sys.argv[1:]]
    assert originals and all(path.is_file() for path in originals), "Supply original native JSON saves"
    verify(originals)
