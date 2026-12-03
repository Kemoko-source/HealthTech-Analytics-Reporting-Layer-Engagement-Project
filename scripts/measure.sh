#!/usr/bin/env bash
# Measurement template: one cold run, then N warm runs, report the warm median.
#   ./scripts/measure.sh <query.sql> [warm_runs=5]
# Cold = right after a database restart (empty shared_buffers). The Docker VM's OS
# file cache can survive a restart, so "cold" here is cold for PostgreSQL only.

# --- Safety settings ---------------------------------------------------------
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

# --- Arguments ---------------------------------------------------------------
query="$1"               # path relative to the project root, e.g. baseline/q1.sql
runs="${2:-5}"           # number of warm runs (default 5)

# --- Time one execution ------------------------------------------------------
# \timing prints "Time: N ms" (measured by psql, so it includes sending the rows);
# \o /dev/null throws the result rows away so only the timing line is kept.
time_once() {
    docker compose exec -T db psql -X -q -v ON_ERROR_STOP=1 \
        -c '\timing on' -c '\o /dev/null' -f "/workspace/$query" \
        | sed -n 's/^Time: \([0-9.]*\) ms.*/\1/p' | tail -1
}

# --- Cold run: restart empties PostgreSQL's cache ----------------------------
docker compose restart db >/dev/null 2>&1
docker compose up -d --wait db >/dev/null 2>&1
cold=$(time_once)

# --- Warm runs: data is now cached; take the median --------------------------
warm=()
for _ in $(seq "$runs"); do warm+=("$(time_once)"); done
median=$(printf '%s\n' "${warm[@]}" | sort -n | awk '{a[NR]=$1} END {print (NR%2 ? a[(NR+1)/2] : (a[NR/2]+a[NR/2+1])/2)}')

# --- Report ------------------------------------------------------------------
printf '%s | cold %s ms | warm median %s ms | warm runs: %s\n' \
    "$query" "$cold" "$median" "${warm[*]}"
