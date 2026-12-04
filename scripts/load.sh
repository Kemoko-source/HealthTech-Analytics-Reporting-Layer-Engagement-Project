#!/usr/bin/env bash
# Fresh load of the clinical schema with the unmodified schema.sql and load.sql.
#   ./scripts/load.sh        sample CSVs in M04_Resources/data
#   ./scripts/load.sh 4      scaled/x4/data (create it first with scripts/scale_up.py 4)

# --- Safety settings ---------------------------------------------------------
set -euo pipefail                # stop at the first error or unset variable
export MSYS_NO_PATHCONV=1        # Git Bash: don't turn /workspace into a Windows path
cd "$(dirname "$0")/.."          # always run from the project root

# --- Choose the data folder --------------------------------------------------
# load.sql reads 'data/<table>.csv' relative to where psql runs, so we only
# change the folder psql runs in; load.sql itself stays untouched.
if [ -n "${1:-}" ]; then
    data_dir="/workspace/scaled/x$1"
    [ -d "scaled/x$1/data" ] || { echo "Run: python scripts/scale_up.py $1" >&2; exit 1; }
else
    data_dir="/workspace/M04_Resources"
fi

# --- Start the database and wait until it accepts connections ----------------
docker compose up -d --wait db

# psql_in <folder> <psql args...>: run psql inside the container, working in <folder>,
# stopping on any SQL error.
psql_in() { docker compose exec -T -w "$1" db psql -v ON_ERROR_STOP=1 "${@:2}"; }

# --- Load ---------------------------------------------------------------------
# If the first step fails, ON_ERROR_STOP makes psql exit non-zero and set -e stops the
# script, so the CSV load (and the ANALYZE inside load.sql) never runs on a broken schema.
psql_in /workspace/M04_Resources -q -f schema.sql             # drop + recreate the clinical schema
psql_in "$data_dir" -f /workspace/M04_Resources/load.sql      # copy CSVs in, ANALYZE, print row counts
