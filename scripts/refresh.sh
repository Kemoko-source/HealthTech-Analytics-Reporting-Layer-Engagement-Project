#!/usr/bin/env bash
# The nightly refresh (ADR-003). Schedule: every night at 02:00, e.g. with cron:
#   0 2 * * *  cd /path/to/project && ./scripts/refresh.sh >> refresh.log 2>&1
# Runs as reporting_owner, which can read clinical but not change it.
# Exits non-zero if the refresh failed, so the scheduler can alert.

set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

psql_db() { docker compose exec -T db psql -X -v ON_ERROR_STOP=1 "$@"; }

# The newest run before we start, so we can tell whether this call added one.
last_id_before=$(psql_db -Atc "SELECT coalesce(max(refresh_id), 0) FROM reporting.refresh_log")

# The procedure logs its own failures, so CALL fails only if it could not run at all
# (e.g. the database is down). Say so instead of exiting silently.
if ! psql_db -q -c "SET ROLE reporting_owner" -c "CALL reporting.refresh()"; then
    echo "Refresh could not run (see the error above)." >&2
    exit 1
fi

# No new row means another refresh held the lock and this one did nothing.
last_id=$(psql_db -Atc "SELECT max(refresh_id) FROM reporting.refresh_log")
if [ "$last_id" = "$last_id_before" ]; then
    echo "No new run: another refresh is already running." >&2
    exit 1
fi

# Report the run just made.
psql_db -c "
    SELECT refresh_id, status, finished_at - started_at AS duration, row_counts, error
    FROM reporting.refresh_log ORDER BY refresh_id DESC LIMIT 1"

status=$(psql_db -Atc "SELECT status FROM reporting.refresh_log ORDER BY refresh_id DESC LIMIT 1")
[ "$status" = "succeeded" ] || { echo "Refresh $status." >&2; exit 1; }
