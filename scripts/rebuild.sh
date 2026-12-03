#!/usr/bin/env bash
# Full rebuild from nothing: load the clinical extract, build the reporting layer,
# run the first refresh, and prove the clinical schema was not changed.
#   ./scripts/rebuild.sh        sample extract
#   ./scripts/rebuild.sh 4      scaled data (scaled/x4)
# This erases provider history; the nightly job is scripts/refresh.sh.

# --- Safety settings ---------------------------------------------------------
set -euo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

psql_db() { docker compose exec -T db psql -X -v ON_ERROR_STOP=1 "$@"; }

# Fingerprint of everything in the clinical schema: tables, columns, indexes,
# triggers, privileges. Any object we added or changed there would alter it.
fingerprint() {
    psql_db -Atc "
        SELECT count(*) || ' objects, md5 ' || md5(string_agg(
                   c.relname || ':' || c.relkind::text || ':' || coalesce(c.relacl::text, '') || ':' ||
                   c.relhasindex || ':' || c.relhastriggers || ':' || c.relnatts, ',' ORDER BY c.relname))
        FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'clinical'"
}

# --- 1. Clinical extract, exactly as shipped ---------------------------------
./scripts/load.sh "${1:-}"
before=$(fingerprint)

# --- 2. Reporting layer, files applied in order ------------------------------
for f in sql/[0-9]*.sql; do
    echo "== $f"
    psql_db -q -f "/workspace/$f"
done

# --- 3. First refresh ---------------------------------------------------------
./scripts/refresh.sh

# --- 4. Proof that clinical was not touched ----------------------------------
after=$(fingerprint)
echo "clinical before: $before"
echo "clinical after : $after"
if [ "$before" != "$after" ]; then
    echo "FAIL: the clinical schema changed during the build." >&2
    exit 1
fi
echo "OK: clinical schema unchanged."
