-- MySQL 8.0. Use a restored database. Dates are Beijing calendar dates, inclusive.
-- Set either value to a date such as '2026-11-28' to limit that end of the range.
SET @analysis_start_date = NULL;
SET @analysis_end_date = NULL;
SET @start_utc = CAST(@analysis_start_date AS DATETIME) - INTERVAL 8 HOUR;
SET @end_utc = CAST(@analysis_end_date AS DATETIME) + INTERVAL 1 DAY - INTERVAL 8 HOUR;

START TRANSACTION WITH CONSISTENT SNAPSHOT, READ ONLY;

-- Totals across the whole snapshot. Activity below is grouped by event date.
SELECT COUNT(*) AS accounts,
       COUNT(activated_at) AS activated_accounts,
       COUNT(last_login_at) AS accounts_with_recorded_login
FROM users;

-- One active account per day across all three milestones. Imported history
-- has no original activity timestamp. Visitor counts cover retained events.
WITH raw_matches AS (
    SELECT m.started_at, m.first_battle_at, m.finished_at, p.user_id
    FROM matches AS m
    JOIN match_players AS p ON p.match_id = m.match_id AND p.seat_no = 1
    WHERE m.mode = 'solo' AND m.source = 'client_reported'
), milestones AS (
    SELECT started_at AS occurred_at, user_id, 'start' AS kind FROM raw_matches
    UNION ALL
    SELECT first_battle_at, user_id, 'first_battle' FROM raw_matches
    UNION ALL
    SELECT finished_at, user_id, 'end' FROM raw_matches
), daily_signups AS (
    SELECT DATE(activated_at + INTERVAL 8 HOUR) AS activity_date,
           COUNT(*) AS new_accounts
    FROM users
    WHERE activated_at IS NOT NULL
      AND (@start_utc IS NULL OR activated_at >= @start_utc)
      AND (@end_utc IS NULL OR activated_at < @end_utc)
    GROUP BY activity_date
), daily_visits AS (
    SELECT DATE(received_at + INTERVAL 8 HOUR) AS activity_date,
           COUNT(DISTINCT visitor_id) AS visitor_browsers
    FROM game_events
    WHERE event_type = 'menu_opened'
      AND (@start_utc IS NULL OR received_at >= @start_utc)
      AND (@end_utc IS NULL OR received_at < @end_utc)
    GROUP BY activity_date
), daily_matches AS (
    SELECT DATE(occurred_at + INTERVAL 8 HOUR) AS activity_date,
           COUNT(DISTINCT user_id) AS active_accounts,
           SUM(kind = 'start') AS starts,
           SUM(kind = 'first_battle') AS first_battles,
           SUM(kind = 'end') AS ends
    FROM milestones
    WHERE occurred_at IS NOT NULL
      AND (@start_utc IS NULL OR occurred_at >= @start_utc)
      AND (@end_utc IS NULL OR occurred_at < @end_utc)
    GROUP BY activity_date
), activity_days AS (
    SELECT activity_date FROM daily_signups
    UNION
    SELECT activity_date FROM daily_visits
    UNION
    SELECT activity_date FROM daily_matches
)
SELECT d.activity_date, COALESCE(s.new_accounts, 0) AS new_accounts,
       COALESCE(v.visitor_browsers, 0) AS visitor_browsers,
       COALESCE(m.active_accounts, 0) AS active_accounts,
       COALESCE(m.starts, 0) AS starts,
       COALESCE(m.first_battles, 0) AS first_battles,
       COALESCE(m.ends, 0) AS ends
FROM activity_days AS d
LEFT JOIN daily_signups AS s USING (activity_date)
LEFT JOIN daily_visits AS v USING (activity_date)
LEFT JOIN daily_matches AS m USING (activity_date)
ORDER BY d.activity_date;

-- Match funnel by start date and the dimensions used in admin statistics.
-- Include manual entries and corrections. Exclusions affect only this report.
WITH runs AS (
    SELECT COALESCE(a.started_at, m.started_at) AS started_at,
           COALESCE(a.game_version, m.game_version) AS game_version,
           COALESCE(a.character_id, p.character_id) AS character_id,
           COALESCE(a.difficulty, p.difficulty) AS difficulty,
           p.user_id, 0 AS manual,
           COALESCE(a.first_battle, m.first_battle_at IS NOT NULL) AS first_battle,
           COALESCE(a.finished, m.status = 'finished') AS finished,
           CASE
               WHEN COALESCE(a.finished, m.status = 'finished') THEN
                   CASE WHEN m.status = 'finished' AND p.result->>'$.result' IN ('won', 'lost')
                        THEN p.result->>'$.result' ELSE 'settled' END
               WHEN m.status = 'abandoned' THEN 'abandoned'
               ELSE 'pending'
           END AS outcome
    FROM matches AS m
    JOIN match_players AS p ON p.match_id = m.match_id AND p.seat_no = 1
    LEFT JOIN stats_adjustments AS a ON a.match_id = m.match_id
    WHERE m.mode = 'solo' AND m.source = 'client_reported' AND COALESCE(a.excluded, 0) = 0
    UNION ALL
    SELECT started_at, game_version, character_id, difficulty, NULL, 1,
           first_battle, finished, IF(finished, 'settled', 'pending')
    FROM stats_adjustments
    WHERE match_id IS NULL AND excluded = 0
)
SELECT DATE(started_at + INTERVAL 8 HOUR) AS start_date, game_version,
       character_id, difficulty, COUNT(DISTINCT user_id) AS accounts,
       COUNT(*) AS starts, SUM(manual) AS manual_entries,
       SUM(first_battle) AS first_battles, SUM(finished) AS finished,
       SUM(outcome = 'won') AS won, SUM(outcome = 'lost') AS lost,
       SUM(outcome = 'abandoned') AS abandoned, SUM(outcome = 'settled') AS settled_unknown,
       SUM(outcome = 'pending') AS pending
FROM runs
WHERE (@start_utc IS NULL OR started_at >= @start_utc)
  AND (@end_utc IS NULL OR started_at < @end_utc)
GROUP BY start_date, game_version, character_id, difficulty
ORDER BY start_date, game_version, character_id, difficulty;

-- Raw settlement detail by finish date. Missing resources remain NULL.
SELECT DATE(m.finished_at + INTERVAL 8 HOUR) AS finish_date,
       p.character_id, p.difficulty, p.result->>'$.result' AS outcome,
       COUNT(*) AS records, COUNT(p.detail) AS records_with_detail,
       AVG(JSON_VALUE(p.detail, '$.money' RETURNING UNSIGNED)) AS avg_money,
       AVG(JSON_VALUE(p.detail, '$.vitality' RETURNING UNSIGNED)) AS avg_vitality,
       AVG(JSON_VALUE(p.detail, '$.max_vitality' RETURNING UNSIGNED)) AS avg_max_vitality
FROM matches AS m
JOIN match_players AS p ON p.match_id = m.match_id AND p.seat_no = 1
WHERE m.mode = 'solo' AND m.source = 'client_reported' AND m.finished_at IS NOT NULL
  AND (@start_utc IS NULL OR m.finished_at >= @start_utc)
  AND (@end_utc IS NULL OR m.finished_at < @end_utc)
GROUP BY finish_date, p.character_id, p.difficulty, outcome
ORDER BY finish_date, p.character_id, p.difficulty, outcome;

COMMIT;
