#!/usr/bin/env bash
# The nightly refresh (ADR-003). Schedule: every night at 02:00, e.g. with cron:
#   0 2 * * *  cd /path/to/project && ./scripts/refresh.sh >> refresh.log 2>&1
# Runs as reporting_owner, which can read clinical but not change it.
# Exits non-zero if the refresh failed, so the scheduler can alert.

set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

psql_db() { docker compose exec -T db psql -X -v ON_ERROR_STOP=1 "$@"; }

psql_db -q -c "SET ROLE reporting_owner" -c "CALL reporting.refresh()"

# Report the run just made.
psql_db -c "
    SELECT refresh_id, status, finished_at - started_at AS duration, row_counts, error
    FROM reporting.refresh_log ORDER BY refresh_id DESC LIMIT 1"

status=$(psql_db -Atc "SELECT status FROM reporting.refresh_log ORDER BY refresh_id DESC LIMIT 1")
[ "$status" = "succeeded" ] || { echo "Refresh $status." >&2; exit 1; }
