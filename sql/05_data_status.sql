-- 05 "Can I trust today's numbers?" (improvement, docs/improvement.md)
-- One row, in plain words, for whoever is about to present the figures:
--   SELECT * FROM reporting.data_status;
-- It reads only refresh_log, so it answers instantly, even while a refresh is running.

SET ROLE reporting_owner;

CREATE VIEW reporting.data_status AS
WITH last_attempt AS (          -- the most recent refresh, whatever its outcome
    SELECT * FROM reporting.refresh_log ORDER BY refresh_id DESC LIMIT 1
), last_good AS (               -- the refresh the reports are currently showing
    SELECT * FROM reporting.refresh_log WHERE status = 'succeeded'
    ORDER BY refresh_id DESC LIMIT 1
), verdict AS (
    SELECT
        CASE
            WHEN g.refresh_id IS NULL                       THEN 'NOT READY'
            WHEN a.status = 'failed'                        THEN 'STALE'
            -- a 'running' row older than 3 hours means the refresh died without finishing
            WHEN a.status = 'running'
             AND a.started_at < now() - interval '3 hours'  THEN 'STALE'
            WHEN a.status = 'running'                       THEN 'UPDATING'
            -- nightly at 02:00: anything older than 26 hours means a night was missed
            WHEN g.finished_at < now() - interval '26 hours' THEN 'STALE'
            ELSE 'OK'
        END AS status,
        a, g
    FROM (SELECT 1) one
    LEFT JOIN last_attempt a ON true
    LEFT JOIN last_good    g ON true
)
SELECT
    status,
    CASE status
        WHEN 'NOT READY' THEN 'No figures yet: the reporting layer has never been refreshed.'
        WHEN 'UPDATING'  THEN 'Tonight''s update is running. Figures shown are from '
                              || to_char((g).finished_at, 'DD Mon YYYY HH24:MI') || '.'
        WHEN 'OK'        THEN 'Figures are up to date (updated '
                              || to_char((g).finished_at, 'DD Mon YYYY HH24:MI') || ').'
        ELSE 'Figures are from ' || to_char((g).finished_at, 'DD Mon YYYY HH24:MI')
             || ', not last night: the latest update '
             || CASE (a).status WHEN 'failed' THEN 'failed and was not published.'
                                ELSE 'did not finish or did not run.' END
             || ' Mention this if you present them.'
    END                                                     AS message,
    (g).finished_at                                         AS figures_as_of,
    ((g).row_counts->>'latest_visit')::date                 AS latest_visit_in_figures,
    ((g).row_counts->>'fact_encounter')::bigint             AS visits_in_figures,
    (SELECT sum(value::bigint)
     FROM jsonb_each_text((g).row_counts->'quarantined'))   AS rows_set_aside,
    (a).started_at                                          AS last_attempt_at,
    (a).status                                              AS last_attempt_status,
    (a).error                                               AS last_attempt_error
FROM verdict;

COMMENT ON VIEW reporting.data_status IS
    'One-row health check: are the reporting figures current and safe to present?';

RESET ROLE;
