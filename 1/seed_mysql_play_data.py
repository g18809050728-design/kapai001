"""Seed accounts, real-engine playthroughs, and cloud saves for MySQL 0009.

Preview: python 1/seed_mysql_play_data.py
Generate playthroughs: python 1/seed_mysql_play_data.py --prepare-playthroughs playthroughs.json
Write: set KAPAI_SEED_SECRET to a private 32+ byte value, then use --apply
Recover usernames and passwords: python 1/seed_mysql_play_data.py --show-credentials

Based on kapai_prod_20261202T083827Z.zip. Uses the API's KAPAI_DB_* variables.
Timestamps below are Beijing local time; the database stores UTC. Existing rows
are never updated. Repeated runs do not duplicate rows.
Keep the same KAPAI_SEED_SECRET to reproduce passwords and historical identifiers.
Godot executes the actual game commands and creates snapshots that can be restored
by the game. Direct MySQL insertion does not set a browser session cookie.
"""

import argparse
import base64
import hashlib
import hmac
import json
import os
import shutil
import subprocess
import tempfile
from datetime import datetime, timedelta, timezone
from pathlib import Path
from uuid import UUID, uuid5


NAMESPACE = UUID("48890553-d658-476c-9f8b-5551eac60b92")
BEIJING = timezone(timedelta(hours=8))
MANIFEST = "campus_four_year_relics"
SOURCE = "client_reported"
SESSION_AGE = timedelta(days=7)
ROOT = Path(__file__).resolve().parents[1]
ORIGINAL_USERNAME_STEMS = (
    "amber", "atlas", "birch", "cedar", "dawn", "ember", "harbor", "kira",
    "luna", "milo", "nova", "olive", "orbit", "pixel", "river", "sage",
)

# Account keys and their order identify existing accounts and runs.
REGISTRATIONS = {
    "20261128_01": "2026-11-28T09:17:36",
    "20261128_02": "2026-11-28T13:42:11",
    "20261128_03": "2026-11-28T19:08:54",
    "20261129_01": "2026-11-29T08:51:09",
    "20261129_02": "2026-11-29T11:26:47",
    "20261129_03": "2026-11-29T16:03:28",
    "20261129_04": "2026-11-29T21:14:05",
    "20261130_01": "2026-11-30T10:08:23",
    "20261130_02": "2026-11-30T14:37:52",
    "20261130_03": "2026-11-30T18:56:14",
    "20261201_01": "2026-12-01T07:49:31",
    "20261201_02": "2026-12-01T12:15:06",
    "20261201_03": "2026-12-01T17:41:58",
    "20261201_04": "2026-12-01T20:32:44",
    "20261202_01": "2026-12-02T09:36:17",
    "20261202_02": "2026-12-02T15:04:39",
    "20261202_03": "2026-12-02T18:26:27",
    "20261203_01": "2026-11-28T16:22:43",
    "20261203_02": "2026-11-29T12:58:16",
    "20261203_03": "2026-11-30T16:45:02",
    "20261203_04": "2026-12-01T19:29:51",
}

# Login names follow the account service's ASCII rules. Display names can use Chinese.
ACCOUNT_NAMES = {
    "20261128_01": ("xiaozhou233", "小周233"),
    "20261128_02": ("banshuyouzi", "半熟柚子"),
    "20261128_03": ("soda_77", "汽水77"),
    "20261129_01": ("mianbaozai", "面包仔"),
    "20261129_02": ("shiqi_z", "十七"),
    "20261129_03": ("noodles4am", "凌晨四点吃面"),
    "20261129_04": ("kk27", "KK27"),
    "20261130_01": ("buzhaoji", "不着急"),
    "20261130_02": ("beifangdemao", "北方的猫"),
    "20261130_03": ("aloe7", "Aloe7"),
    "20261201_01": ("xiaoxiong06", "小熊06"),
    "20261201_02": ("zhoumo404", "周末404"),
    "20261201_03": ("grapejelly", "葡萄冻"),
    "20261201_04": ("qinghe16", "青禾16"),
    "20261202_01": ("yaoyaoya", "遥遥呀"),
    "20261202_02": ("mantouplus", "馒头加倍"),
    "20261202_03": ("vanillaq", "香草Q"),
    "20261203_01": ("xiakemoyu", "下课摸鱼"),
    "20261203_02": ("yueye98", "月野98"),
    "20261203_03": ("tangyuan_ovo", "汤圆ovo"),
    "20261203_04": ("westwind", "西风"),
}


def uid(kind, key):
    return str(uuid5(NAMESPACE, f"kapai-20261128-1203:{kind}:{key}"))


def utc(local):
    return local.astimezone(timezone.utc).replace(tzinfo=None)


def credential(secret, kind, key):
    digest = hmac.new(secret, f"kapai-seed:{kind}:{key}".encode(), hashlib.sha256).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode("ascii")


def registration_username_for(secret, key):
    digest = hmac.new(secret, f"kapai-seed:username:{key}".encode(), hashlib.sha256).digest()
    stem = ORIGINAL_USERNAME_STEMS[digest[0] % len(ORIGINAL_USERNAME_STEMS)]
    suffix = base64.b32encode(digest[1:6]).decode("ascii").lower()[:7]
    return f"{stem}_{suffix}"


def password_for(secret, key):
    return credential(secret, "password", key)[:24]


def schedule():
    for key, local_time in REGISTRATIONS.items():
        yield key, datetime.fromisoformat(local_time).replace(tzinfo=BEIJING)


def play_plan(entries):
    plan = []
    for position, (key, _) in enumerate(entries):
        ordinal = int(key[-2:])
        day_number = position // 4
        characters = ("P01", "P02", "P03", "P04")
        count = 2 if ordinal % 2 == 0 else 1
        plan.append({"key": key, "runs": list(range(1, count + 1)),
                     "characters": [characters[(position + i) % 4] for i in range(count)],
                     "seed": 2026112800 + position * 101,
                     "turns": 1 + (position % 3),
                     "complete_first_battle": (position + day_number) % 4 == 0})
    return plan


def godot_binary(explicit):
    candidates = [explicit, os.getenv("KAPAI_GODOT_BIN"), shutil.which("godot"),
                  r"D:\chrome\godot\Godot_v4.7.2-stable_win64_console.exe"]
    for candidate in candidates:
        if candidate and Path(candidate).is_file():
            return str(Path(candidate).resolve())
    raise RuntimeError("Godot 4.7.2 is required; set --godot or KAPAI_GODOT_BIN")


def generate_playthroughs(plan, godot):
    with tempfile.TemporaryDirectory(prefix="kapai-seed-") as directory:
        folder = Path(directory)
        plan_path = folder / "plan.json"
        output_path = folder / "playthroughs.json"
        plan_path.write_text(json.dumps(plan, ensure_ascii=False), encoding="utf-8")
        environment = os.environ.copy()
        environment["APPDATA"] = str(folder / "appdata")
        environment["LOCALAPPDATA"] = str(folder / "localappdata")
        environment["XDG_DATA_HOME"] = str(folder / "data")
        environment["XDG_CONFIG_HOME"] = str(folder / "config")
        environment["XDG_CACHE_HOME"] = str(folder / "cache")
        process = subprocess.run(
            [godot_binary(godot), "--headless", "--path", str(ROOT), "--script",
             "res://1/generate_seed_playthroughs.gd", "--", str(plan_path), str(output_path)],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
            env=environment, timeout=240, check=False)
        if process.returncode or not output_path.is_file():
            raise RuntimeError("Godot playthrough generation failed: " +
                               (process.stderr or process.stdout)[-2000:])
        return json.loads(output_path.read_text(encoding="utf-8"))


def replace_run_ids(value, mapping):
    def replace_string(item):
        for old, new in mapping.items():
            item = item.replace(old, new)
        return item

    if isinstance(value, dict):
        return {replace_string(key): replace_run_ids(item, mapping)
                for key, item in value.items()}
    if isinstance(value, list):
        return [replace_run_ids(item, mapping) for item in value]
    return replace_string(value) if isinstance(value, str) else value


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def checked_snapshot(snapshot):
    body = {key: value for key, value in snapshot.items() if key != "checksum"}
    digest = hashlib.sha256(canonical(body).encode("utf-8")).hexdigest()
    if snapshot.get("checksum") != digest:
        raise RuntimeError("Godot snapshot checksum mismatch")
    return canonical(snapshot).encode("utf-8")


def normalize_playthroughs(raw, plan):
    if len(raw) != len(plan):
        raise RuntimeError("Godot returned the wrong number of accounts")
    normalized = []
    for account, spec in zip(raw, plan):
        if account.get("key") != spec["key"] or len(account.get("runs", [])) != len(spec["runs"]):
            raise RuntimeError(f"Godot playthrough mismatch: {spec['key']}")
        for run in account["runs"]:
            checked_snapshot(run["snapshot"])
        if account["profile"] is not None:
            checked_snapshot(account["profile"])
        mapping = {run["run_id"]: uid("run", f"{spec['key']}:{index}")
                   for index, run in enumerate(account["runs"], 1)}
        account = replace_run_ids(account, mapping)
        for run in account["runs"]:
            snapshot = run["snapshot"]
            snapshot["checksum"] = hashlib.sha256(canonical(
                {key: value for key, value in snapshot.items() if key != "checksum"}
            ).encode("utf-8")).hexdigest()
            checked_snapshot(snapshot)
            detail = run.get("detail")
            if (not isinstance(detail, dict) or not isinstance(detail.get("route"), list)
                    or any(not isinstance(node, dict) for node in detail["route"])):
                raise RuntimeError(f"Invalid game record detail for {spec['key']}")
            if (snapshot["run_id"] != run["run_id"] or
                    snapshot["payload"]["run"]["run_id"] != run["run_id"] or
                    snapshot["manifest_id"] != MANIFEST):
                raise RuntimeError(f"Invalid game snapshot for {spec['key']}")
        profile = account["profile"]
        if profile is not None:
            profile["checksum"] = hashlib.sha256(canonical(
                {key: value for key, value in profile.items() if key != "checksum"}
            ).encode("utf-8")).hexdigest()
            checked_snapshot(profile)
        normalized.append(account)
    return normalized


def ensure_schema(db):
    from sqlalchemy import text

    expected = {
        "users": {"user_id", "username", "nickname", "password_hash", "role",
                  "created_at", "activated_at", "last_login_at"},
        "matches": {"match_id", "mode", "source", "status", "game_version", "manifest_id",
                    "started_at", "first_battle_at", "finished_at"},
        "match_players": {"match_id", "user_id", "seat_no", "client_run_id",
                          "character_id", "difficulty", "result", "detail"},
        "game_events": {"event_id", "event_type", "user_id", "visitor_id", "match_id",
                        "data", "received_at"},
        "auth_sessions": {"token_hash", "user_id", "expires_at", "mfa"},
        "rate_limits": {"bucket", "window_start", "attempts"},
        "save_slots": {"user_id", "slot_key", "cloud_revision"},
        "save_versions": {"user_id", "slot_key", "cloud_revision", "request_id", "run_id",
                          "run_revision", "schema_version", "content_version", "content_hash",
                          "manifest_id", "checksum", "snapshot", "saved_at"},
        "save_receipts": {"user_id", "slot_key", "request_id", "cloud_revision",
                          "checksum", "created_at"},
    }
    rows = db.execute(text("""
        SELECT TABLE_NAME, COLUMN_NAME FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN
          ('users', 'matches', 'match_players', 'game_events', 'auth_sessions',
           'rate_limits', 'save_slots', 'save_versions', 'save_receipts')
    """)).all()
    found = {table: set() for table in expected}
    for table, column in rows:
        found[table].add(column)
    missing = {table: sorted(columns - found[table]) for table, columns in expected.items()
               if columns - found[table]}
    if missing:
        raise RuntimeError(f"MySQL schema is missing required columns: {missing}")
    version = db.execute(text("SELECT version_num FROM alembic_version")).scalar_one()
    if version != "0009_match_details":
        raise RuntimeError(f"Expected Alembic 0009_match_details, found {version}")


def ensure_game_content(db, playthroughs):
    from sqlalchemy import text

    snapshot = playthroughs[0]["runs"][0]["snapshot"]
    for account in playthroughs:
        for run in account["runs"]:
            candidate = run["snapshot"]
            if (candidate["content_version"], candidate["content_hash"]) != (
                    snapshot["content_version"], snapshot["content_hash"]):
                raise RuntimeError("Playthroughs use different game content")
    found = db.execute(text("""
        SELECT COUNT(*) FROM save_versions
        WHERE manifest_id=:manifest AND content_version=:version AND content_hash=:hash
    """), dict(manifest=MANIFEST, version=snapshot["content_version"],
               hash=snapshot["content_hash"])).scalar_one()
    if not found:
        raise RuntimeError("Generated game content does not match the production snapshot")


def existing(db, query, **values):
    from sqlalchemy import text

    return db.execute(text(query), values).mappings().first()


def add_user(db, key, registered, hasher, secret):
    from sqlalchemy import text

    user_id = uid("user", key)
    username, nickname = ACCOUNT_NAMES[key]
    old = existing(db, """
        SELECT user_id,username,role,password_hash,created_at,activated_at
        FROM users WHERE user_id=:id OR username=:name
    """,
                   id=user_id, name=username)
    if old:
        if (old["user_id"] != user_id or old["username"] != username or old["role"] != "player"
                or old["created_at"] != utc(registered) or old["activated_at"] != utc(registered)):
            raise RuntimeError(f"Account identity collision: {username}")
        try:
            hasher.verify(old["password_hash"], password_for(secret, key))
        except Exception as error:
            raise RuntimeError(f"Existing account has an unrecoverable seed password: {username}") from error
        return user_id, False
    password_hash = hasher.hash(password_for(secret, key))
    db.execute(text("""
        INSERT INTO users (user_id,username,nickname,password_hash,role,
                           created_at,activated_at)
        VALUES (:id,:name,:nickname,:password,'player',:registered,:registered)
    """), dict(id=user_id, name=username, nickname=nickname, password=password_hash,
               registered=utc(registered)))
    return user_id, True


def add_session(db, key, user_id, registered, secret):
    from sqlalchemy import text

    token = credential(secret, "session", key)
    token_hash = hashlib.sha256(token.encode()).hexdigest()
    old = existing(db, "SELECT user_id,expires_at FROM auth_sessions WHERE token_hash=:hash",
                   hash=token_hash)
    expires = utc(registered + SESSION_AGE)
    if old:
        if old["user_id"] != user_id or old["expires_at"] != expires:
            raise RuntimeError(f"Session identity collision: {key}")
        return False
    db.execute(text("""
        INSERT INTO auth_sessions (token_hash,user_id,expires_at,mfa)
        VALUES (:hash,:user,:expires,FALSE)
    """), dict(hash=token_hash, user=user_id, expires=expires))
    return True


def add_rate_limit(db, name, identity, client, occurred):
    from sqlalchemy import text

    window = int(occurred.timestamp()) // 900
    inserted = 0
    for label, value in (("address", client), ("identity", identity)):
        bucket = hashlib.sha256(f"{name}:{label}:{value}".encode()).hexdigest()
        old = existing(db, "SELECT attempts FROM rate_limits WHERE bucket=:bucket AND window_start=:window",
                       bucket=bucket, window=window)
        if old:
            continue
        db.execute(text("""
            INSERT INTO rate_limits (bucket,window_start,attempts) VALUES (:bucket,:window,1)
        """), dict(bucket=bucket, window=window))
        inserted += 1
    return inserted


def add_event(db, key, kind, user_id, match_id, occurred, data=None, visitor_id=None):
    from sqlalchemy import text

    event_id = uid("event", f"{key}:{kind}")
    old = existing(db, """
        SELECT user_id,visitor_id,match_id,event_type FROM game_events WHERE event_id=:id
    """, id=event_id)
    if old:
        if (old["user_id"], old["visitor_id"], old["match_id"], old["event_type"]) != (
                user_id, visitor_id, match_id, kind):
            raise RuntimeError(f"Event identity collision: {event_id}")
        return False
    db.execute(text("""
        INSERT INTO game_events (event_id,event_type,user_id,visitor_id,match_id,data,received_at)
        VALUES (:id,:kind,:user,:visitor,:match,:data,:occurred)
    """), dict(id=event_id, kind=kind, user=user_id, visitor=visitor_id, match=match_id,
               data=canonical(data), occurred=utc(occurred)))
    return True


def run_times(key, registered, index, result):
    ordinal = int(key[-2:])
    start = registered + timedelta(minutes=20 + ordinal * 7 + (index - 1) * 100)
    first_battle = start + timedelta(minutes=18)
    finished = start + timedelta(minutes=8 if result and result["result"] == "abandoned" else 42)
    saved = start + timedelta(minutes=50)
    return start, first_battle, finished, saved


def ensure_past_activity(entries, playthroughs, now):
    for (key, registered), account in zip(entries, playthroughs):
        last_run = account["runs"][-1]
        _, _, _, latest = run_times(key, registered, len(account["runs"]), last_run["result"])
        if account["profile"] is not None:
            latest += timedelta(minutes=1)
        if latest > now:
            raise RuntimeError(f"Activity for {key} would occur in the future: {latest.isoformat()}")


def add_match(db, key, index, user_id, registered, run, records):
    from sqlalchemy import text

    run_key = f"{key}:{index}"
    match_id = uid("match", run_key)
    milestones = {record["kind"]: record["detail"] for record in records}
    if not records or records[0]["kind"] != "start":
        raise RuntimeError(f"Missing real game start: {run_key}")
    result = milestones.get("finish")
    if result is not None and result["result"] != run["result"]["result"]:
        raise RuntimeError(f"Game result mismatch: {run_key}")
    if (result is None) != (run["result"] is None):
        raise RuntimeError(f"Missing game finish: {run_key}")
    status = "active" if result is None else "abandoned" if result["result"] == "abandoned" else "finished"
    start, first_battle, finished, saved = run_times(key, registered, index, result)
    snapshot = run["snapshot"]
    version = snapshot["content_version"]
    battle_done = "first_battle" in milestones
    old = existing(db, """
        SELECT m.source,m.game_version,m.status,p.user_id,p.client_run_id FROM matches m
        JOIN match_players p ON p.match_id=m.match_id
        WHERE m.match_id=:match
    """, match=match_id)
    if old:
        if (old["source"], old["game_version"], old["status"], old["user_id"], old["client_run_id"]) != (
                SOURCE, version, status, user_id, run["run_id"]):
            raise RuntimeError(f"Match identity collision: {match_id}")
    else:
        db.execute(text("""
            INSERT INTO matches (match_id,mode,source,status,game_version,manifest_id,
                                 started_at,first_battle_at,finished_at)
            VALUES (:id,'solo',:source,:status,:version,:manifest,:started,:battle,:finished)
        """), dict(id=match_id, source=SOURCE, status=status,
                   version=version, manifest=MANIFEST, started=utc(start),
                   battle=utc(first_battle) if battle_done else None,
                   finished=utc(finished) if result else None))
        db.execute(text("""
            INSERT INTO match_players (match_id,user_id,seat_no,client_run_id,
                                       character_id,difficulty,result,detail)
            VALUES (:match,:user,1,:run,:character,'normal',:result,:detail)
        """), dict(match=match_id, user=user_id, run=run["run_id"],
                   character=run["character_id"],
                   result=canonical({field: result[field] for field in
                                     ("result", "reason", "ending_id", "term")}) if result else None,
                   detail=canonical(run["detail"]) if result else None))
    events = int(add_event(db, run_key, "run_started", user_id, match_id, start))
    if battle_done:
        events += int(add_event(db, run_key, "first_battle_completed", user_id, match_id,
                                first_battle, milestones["first_battle"]))
    if result:
        events += int(add_event(db, run_key, "run_finished", user_id, match_id, finished))
    return int(not old), events, saved


def add_cloud_slot(db, key, user_id, slot, versions):
    from sqlalchemy import text

    old = existing(db, """
        SELECT cloud_revision FROM save_slots WHERE user_id=:user AND slot_key=:slot
    """, user=user_id, slot=slot)
    if old:
        latest = existing(db, """
            SELECT checksum FROM save_versions
            WHERE user_id=:user AND slot_key=:slot AND cloud_revision=:revision
        """, user=user_id, slot=slot, revision=len(versions))
        if old["cloud_revision"] != len(versions) or not latest or latest["checksum"] != versions[-1][0]["checksum"]:
            raise RuntimeError(f"Cloud save collision: {key}/{slot}")
        return 0, 0, 0
    db.execute(text("INSERT INTO save_slots (user_id,slot_key,cloud_revision) VALUES (:user,:slot,0)"),
               dict(user=user_id, slot=slot))
    for revision, (snapshot, saved_at) in enumerate(versions, 1):
        request_id = uid("save-request", f"{key}:{slot}:{revision}")
        values = dict(user=user_id, slot=slot, cloud=revision, request=request_id,
                      run_id=snapshot["run_id"], run_revision=snapshot["revision"],
                      schema=snapshot["schema_version"], version=snapshot["content_version"],
                      content_hash=snapshot["content_hash"], manifest=snapshot["manifest_id"],
                      checksum=snapshot["checksum"], raw=checked_snapshot(snapshot),
                      saved=utc(saved_at))
        db.execute(text("""
            INSERT INTO save_versions
              (user_id,slot_key,cloud_revision,request_id,run_id,run_revision,schema_version,
               content_version,content_hash,manifest_id,checksum,snapshot,saved_at)
            VALUES
              (:user,:slot,:cloud,:request,:run_id,:run_revision,:schema,:version,:content_hash,
               :manifest,:checksum,:raw,:saved)
        """), values)
        db.execute(text("""
            INSERT INTO save_receipts
              (user_id,slot_key,request_id,cloud_revision,checksum,created_at)
            VALUES (:user,:slot,:request,:cloud,:checksum,:saved)
        """), values)
    db.execute(text("""
        UPDATE save_slots SET cloud_revision=:revision WHERE user_id=:user AND slot_key=:slot
    """), dict(revision=len(versions), user=user_id, slot=slot))
    return 1, len(versions), len(versions)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", action="store_true", help="commit the seed rows to MySQL")
    parser.add_argument("--godot", help="path to the Godot 4.7.2 console executable")
    parser.add_argument("--playthroughs", type=Path, help="load a previously generated playthrough file")
    parser.add_argument("--prepare-playthroughs", type=Path,
                        help="generate real game playthroughs without connecting to MySQL")
    parser.add_argument("--show-credentials", action="store_true",
                        help="print synthetic usernames and passwords to the terminal")
    args = parser.parse_args()
    entries = list(schedule())
    plan = play_plan(entries)
    print("Beijing registration schedule:")
    times_by_day = {}
    for _, registered in sorted(entries, key=lambda entry: entry[1]):
        times_by_day.setdefault(registered.date(), []).append(registered.strftime("%H:%M:%S"))
    for day, times in times_by_day.items():
        print(f"  {day}: {len(times)} accounts ({', '.join(times)})")
    print(f"Total: {len(entries)} accounts, {sum(len(item['runs']) for item in plan)} real-engine runs")
    print("Tables: users, auth_sessions, rate_limits, game_events, matches, match_players, "
          "save_slots, save_versions, save_receipts")
    print(f"Match source: {SOURCE}")
    generated = None
    if args.prepare_playthroughs:
        generated = generate_playthroughs(plan, args.godot)
        generated = normalize_playthroughs(generated, plan)
        args.prepare_playthroughs.write_text(canonical(generated), encoding="utf-8")
        print(f"Prepared {len(generated)} game playthroughs: {args.prepare_playthroughs}")
    if not args.apply and not args.show_credentials:
        print("Preview only. Pass --apply to connect and write.")
        return
    secret = os.environ.get("KAPAI_SEED_SECRET", "").encode("utf-8")
    if len(secret) < 32:
        parser.error("KAPAI_SEED_SECRET must contain at least 32 UTF-8 bytes")
    names = [ACCOUNT_NAMES[key][0] for key, _ in entries]
    if len(set(names)) != len(names):
        parser.error("Configured usernames must be unique")
    if args.show_credentials:
        for key, _ in entries:
            print(f"{ACCOUNT_NAMES[key][0]}: {password_for(secret, key)}")
    if not args.apply:
        return
    import sys

    from argon2 import PasswordHasher

    sys.path.insert(0, str(ROOT / "server"))
    from kapai.db import make_engine

    raw = (json.loads(args.playthroughs.read_text(encoding="utf-8"))
           if args.playthroughs else generated or generate_playthroughs(plan, args.godot))
    playthroughs = normalize_playthroughs(raw, plan)
    ensure_past_activity(entries, playthroughs, datetime.now(BEIJING))
    engine = make_engine()
    hasher = PasswordHasher()
    counts = dict(users=0, sessions=0, rate_limits=0, matches=0, events=0,
                  save_slots=0, save_versions=0, save_receipts=0)
    with engine.begin() as db:
        ensure_schema(db)
        ensure_game_content(db, playthroughs)
        for position, ((key, registered), account) in enumerate(zip(entries, playthroughs), 1):
            client = f"198.51.100.{position}"
            visitor = uid("visitor", key)
            menu_time = registered - timedelta(minutes=5)
            counts["rate_limits"] += add_rate_limit(db, "visitor", visitor, client, menu_time)
            counts["events"] += int(add_event(db, key, "menu_opened", None, None,
                                              menu_time, visitor_id=visitor))
            # Registration buckets record the login name in use at the time of signup.
            original_username = registration_username_for(secret, key)
            counts["rate_limits"] += add_rate_limit(db, "register", original_username, client, registered)
            user_id, added = add_user(db, key, registered, hasher, secret)
            counts["users"] += int(added)
            counts["sessions"] += int(add_session(db, key, user_id, registered, secret))
            records_by_run = {}
            for record in account["records"]:
                records_by_run.setdefault(record["run"]["run_id"], []).append(record)
            current_versions = []
            for index, run in enumerate(account["runs"], 1):
                added_match, added_events, saved = add_match(
                    db, key, index, user_id, registered, run,
                    records_by_run.get(run["run_id"], []))
                counts["matches"] += int(added_match)
                counts["events"] += added_events
                current_versions.append((run["snapshot"], saved))
            cloud = add_cloud_slot(db, key, user_id, "current_run", current_versions)
            for name, amount in zip(("save_slots", "save_versions", "save_receipts"), cloud):
                counts[name] += amount
            if account["profile"] is not None:
                profile_time = current_versions[-1][1] + timedelta(minutes=1)
                cloud = add_cloud_slot(db, key, user_id, "profile",
                                       [(account["profile"], profile_time)])
                for name, amount in zip(("save_slots", "save_versions", "save_receipts"), cloud):
                    counts[name] += amount
    print("Committed rows:", counts)


if __name__ == "__main__":
    main()
