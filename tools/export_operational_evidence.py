"""Export aggregate operations evidence in a read-only MySQL snapshot."""

import argparse
import json
import runpy
import sys
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "server"))
from kapai.db import execute, make_engine

BEIJING = timezone(timedelta(hours=8))
FEEDBACK = {
    "BUG-01": "6f48b2e2-1b71-4527-9115-1cb28c01a581",
    "BUG-02": "1e2cedcb-b4d3-44a9-a614-b1636237387c",
    "BUG-03": "b4b8e4e8-aa9d-4647-973a-24510211f550",
    "BUG-04": "ac8ac4cf-2d0a-4c87-bcf1-17ab9e5418be",
    "BUG-05": "a2ce1df9-1db8-4e85-87ab-12252c245a41",
    "BUG-06": "ace332fe-31c0-408f-97b6-582f40434ac9",
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--start", required=True, type=datetime.fromisoformat)
    parser.add_argument("--end", required=True, type=datetime.fromisoformat)
    args = parser.parse_args()
    if not args.start.tzinfo or not args.end.tzinfo or args.start >= args.end:
        parser.error("supply a valid half-open interval with explicit time zones")
    seed = runpy.run_path(str(ROOT / "1/seed_mysql_play_data.py"))
    synthetic = {f"seed_{i}": seed["uid"]("user", key) for i, key in enumerate(seed["REGISTRATIONS"])}
    seed_params = ", ".join(":" + key for key in synthetic)
    params = {
        "start": args.start.astimezone(timezone.utc).replace(tzinfo=None),
        "end": args.end.astimezone(timezone.utc).replace(tzinfo=None),
        **synthetic,
    }
    current_cohort = f"""
        SELECT user_id, activated_at, last_login_at,
               CASE WHEN user_id IN ({seed_params}) THEN 'seed'
                    WHEN role = 'admin' THEN 'admin'
                    WHEN REGEXP_LIKE(username, '^(qa|test|smoke|integration)_', 'i') THEN 'test_prefix'
                    ELSE 'player' END AS cohort
        FROM users
    """
    cohort = current_cohort + " WHERE created_at < :end"
    runs = """
        SELECT m.*, p.user_id, u.cohort
        FROM matches m JOIN match_players p ON p.match_id=m.match_id AND p.seat_no=1
        JOIN account_cohort u ON u.user_id=p.user_id
        WHERE m.mode='solo' AND m.source='client_reported'
    """
    with make_engine().connect() as db:
        db.exec_driver_sql("START TRANSACTION WITH CONSISTENT SNAPSHOT, READ ONLY")

        def rows(statement, **extra):
            return [dict(item) for item in execute(db, statement, **params, **extra).mappings()]

        data = {
            "database": rows("SELECT DATABASE() AS name, VERSION() AS mysql")[0],
            "migration": rows("SELECT version_num FROM alembic_version")[0]["version_num"],
            "captured_at_beijing": rows("SELECT UTC_TIMESTAMP(6) + INTERVAL 8 HOUR AS captured_at")[0]["captured_at"].isoformat(),
            "window_beijing": [t.astimezone(BEIJING).isoformat() for t in (args.start, args.end)],
            "database_totals_at_capture": rows("""
                SELECT (SELECT COUNT(*) FROM users) AS accounts,
                    (SELECT COUNT(activated_at) FROM users) AS activated_accounts,
                    (SELECT COUNT(DISTINCT user_id) FROM match_players) AS accounts_with_match,
                    COUNT(*) AS matches,
                    COUNT(CASE WHEN status='active' THEN 1 END) AS active_matches,
                    COUNT(CASE WHEN status='finished' THEN 1 END) AS finished_matches,
                    COUNT(CASE WHEN status='abandoned' THEN 1 END) AS abandoned_matches
                FROM matches
            """)[0],
            "database_totals_by_cohort_at_capture": rows(f"""
                WITH account_cohort AS ({current_cohort})
                SELECT u.cohort, COUNT(DISTINCT u.user_id) AS accounts,
                    COUNT(DISTINCT p.user_id) AS accounts_with_match,
                    COUNT(DISTINCT p.match_id) AS matches
                FROM account_cohort u LEFT JOIN match_players p ON p.user_id=u.user_id AND p.seat_no=1
                GROUP BY u.cohort ORDER BY u.cohort
            """),
            "accounts_by_cohort": rows(f"""
                WITH account_cohort AS ({cohort})
                SELECT cohort, COUNT(*) AS accounts,
                    COUNT(CASE WHEN activated_at < :end THEN 1 END) AS activated,
                    COUNT(CASE WHEN activated_at >= :start AND activated_at < :end THEN 1 END) AS activated_in_window,
                    COUNT(CASE WHEN last_login_at >= :start AND last_login_at < :end THEN 1 END) AS latest_login_in_window
                FROM account_cohort GROUP BY cohort ORDER BY cohort
            """),
            "play_by_cohort": rows(f"""
                WITH account_cohort AS ({cohort}), runs AS ({runs})
                SELECT cohort,
                    COUNT(DISTINCT CASE WHEN started_at >= :start AND started_at < :end THEN user_id END) AS starting_accounts,
                    COUNT(CASE WHEN started_at >= :start AND started_at < :end THEN 1 END) AS starts,
                    COUNT(DISTINCT CASE WHEN first_battle_at >= :start AND first_battle_at < :end THEN user_id END) AS first_battle_accounts,
                    COUNT(CASE WHEN first_battle_at >= :start AND first_battle_at < :end THEN 1 END) AS first_battles,
                    COUNT(CASE WHEN finished_at >= :start AND finished_at < :end AND status='finished' THEN 1 END) AS finished,
                    COUNT(CASE WHEN finished_at >= :start AND finished_at < :end AND status='abandoned' THEN 1 END) AS abandoned
                FROM runs
                WHERE (started_at >= :start AND started_at < :end)
                   OR (first_battle_at >= :start AND first_battle_at < :end)
                   OR (finished_at >= :start AND finished_at < :end)
                GROUP BY cohort ORDER BY cohort
            """),
            "player_daily_starts": rows(f"""
                WITH account_cohort AS ({cohort}), runs AS ({runs})
                SELECT DATE(started_at + INTERVAL 8 HOUR) AS day, COUNT(DISTINCT user_id) AS starting_accounts, COUNT(*) AS starts
                FROM runs WHERE cohort='player' AND started_at>=:start AND started_at<:end GROUP BY day ORDER BY day
            """),
            "feedback_by_cohort": rows(f"""
                WITH account_cohort AS ({cohort})
                SELECT u.cohort, f.category, COUNT(*) AS submissions, COUNT(DISTINCT f.user_id) AS submitting_accounts
                FROM player_feedback f JOIN account_cohort u USING(user_id)
                WHERE f.created_at>=:start AND f.created_at<:end
                GROUP BY u.cohort, f.category ORDER BY u.cohort, f.category
            """),
            "feedback_total": rows(f"""
                WITH account_cohort AS ({cohort})
                SELECT COUNT(*) AS submissions, COUNT(DISTINCT f.user_id) AS submitting_accounts,
                    COUNT(DISTINCT CASE WHEN u.cohort='player' THEN f.user_id END) AS player_submitting_accounts,
                    COUNT(CASE WHEN u.cohort='player' THEN 1 END) AS player_submissions
                FROM player_feedback f JOIN account_cohort u USING(user_id)
                WHERE f.created_at>=:start AND f.created_at<:end
            """)[0],
            "bug_sources": {},
        }
        for bug, feedback_id in FEEDBACK.items():
            found = rows(f"""
                WITH account_cohort AS ({cohort})
                SELECT f.feedback_id, f.category, f.title, f.build_version,
                    f.created_at + INTERVAL 8 HOUR AS created_at_beijing, u.cohort,
                    (SELECT COUNT(*) FROM feedback_screenshots s WHERE s.feedback_id=f.feedback_id) AS attachments
                FROM player_feedback f JOIN account_cohort u USING(user_id)
                WHERE f.feedback_id=:feedback AND f.created_at>=:start AND f.created_at<:end
            """, feedback=feedback_id)
            data["bug_sources"][bug] = found[0] if found else None
        db.rollback()
    print(json.dumps(data, ensure_ascii=False, indent=2, default=str))


if __name__ == "__main__":
    main()
