"""Exercise Unicode credentials against the migrated, isolated application database."""
import os
from datetime import timedelta
from uuid import uuid4

from fastapi.testclient import TestClient
from kapai.accounts import normalize_username, issue_token
from kapai.db import execute, one
from kapai.main import api, engine

assert os.environ["KAPAI_DB_NAME"] == "kapai_dev"
origin = os.environ["KAPAI_ORIGIN"]
route = "/api/v1"
created = []


def client():
    return TestClient(api, base_url=origin, headers={"Origin": origin}, client=("unicode-test-" + uuid4().hex, 50000))


def check(response, status=200):
    assert response.status_code == status, (response.status_code, response.text)
    return response.json()


try:
    with engine.connect() as db:
        column = one(db, "SELECT CHARACTER_SET_NAME, COLLATION_NAME FROM information_schema.COLUMNS "
                         "WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='users' AND COLUMN_NAME='username'")
        assert column["CHARACTER_SET_NAME"] == "utf8mb4" and column["COLLATION_NAME"] == "utf8mb4_bin"
    assert normalize_username(" CAFÉ_学员 ") == normalize_username("cafe\u0301_学员")
    short_name = "".join(chr(0x4e00 + int(part, 16)) for part in [uuid4().hex[:3], uuid4().hex[:3]])
    for username in [short_name, "春风_" + uuid4().hex[:8], "École_" + uuid4().hex[:8], "学𠮷_" + uuid4().hex[:8]]:
        user = client()
        check(user.post(route + "/auth/register", json={"username": username, "password": "12345"}), 422)
        account = check(user.post(route + "/auth/register", json={"username": username, "password": "123456"}), 201)
        created.append(account["user_id"])
        assert account["username"] == normalize_username(username)
        check(client().post(route + "/auth/register", json={"username": username.upper(), "password": "123456"}), 409)
        check(user.post(route + "/auth/logout", json={}))
        assert check(user.post(route + "/auth/login", json={"identifier": username, "password": "123456"}))["user_id"] == account["user_id"]
        check(user.post(route + "/auth/login", json={"identifier": username, "password": "123457"}), 401)
        with engine.begin() as db:
            token = issue_token(db, account["user_id"], "reset", timedelta(minutes=5))
        check(client().post(route + "/auth/reset", json={"token": token, "password": "12345"}), 422)
        check(client().post(route + "/auth/reset", json={"token": token, "password": "654321"}))
        check(user.get(route + "/auth/session"))
        assert check(user.post(route + "/auth/login", json={"identifier": username, "password": "654321"}))["user_id"] == account["user_id"]
    for username in ["坏 名字", "坏@名字", "😀名字", "_名字", "名", "名" * 25]:
        check(client().post(route + "/auth/register", json={"username": username, "password": "123456"}), 422)
    print("Unicode accounts: UTF8 migration; two-character/CJK/Latin/supplementary names; NFC; duplicate; six-character login/reset; five-character rejection; invalid names passed")
finally:
    with engine.begin() as db:
        for user_id in created:
            execute(db, "DELETE FROM users WHERE user_id=:id", id=user_id)
