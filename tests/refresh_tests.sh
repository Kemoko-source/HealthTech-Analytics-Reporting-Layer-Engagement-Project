#!/usr/bin/env bash
# Tests for the reporting layer. Run after ./scripts/rebuild.sh:
#   ./tests/refresh_tests.sh
# 1. Running the refresh twice gives identical answers.
# 2. The answers reconcile with the clinical data (nothing lost or double-counted).
# 3. A failed refresh is logged and leaves last night's answers in place.
# 4. A second refresh started while one is running exits without doing anything.
# 5. The quality gate blocks a load that shrank, and data_status reports it (improvement).
# Only the reporting schema is touched; clinical is read, never changed.

set -uo pipefail
export MSYS_NO_PATHCONV=1
cd "$(dirname "$0")/.."

psql_db() { docker compose exec -T db psql -X -v ON_ERROR_STOP=1 "$@"; }
failures=0
check() {   # check <description> <expected> <actual>; an empty result (query failed) never passes
    if [ -n "$3" ] && [ "$2" = "$3" ]; then echo "PASS  $1"
    else echo "FAIL  $1 (expected '$2', got '$3')"; failures=$((failures + 1)); fi
}

# One checksum over all four stored answers: any change in any row changes it.
answers_md5() {
    psql_db -Atc "
        SELECT md5(string_agg(t, '|' ORDER BY t)) FROM (
            SELECT 'q1' || m::text AS t FROM reporting.mv_specialty_month   m UNION ALL
            SELECT 'q2' || m::text      FROM reporting.mv_dx_proc_pair      m UNION ALL
            SELECT 'q3' || m::text      FROM reporting.mv_readmission_month m UNION ALL
            SELECT 'q4' || m::text      FROM reporting.mv_revenue_month     m) x"
}
last_run() { psql_db -Atc "SELECT $1 FROM reporting.refresh_log ORDER BY refresh_id DESC LIMIT 1"; }
run_count() { psql_db -Atc "SELECT count(*) FROM reporting.refresh_log"; }

echo "== 1. Refresh twice"
first=$(answers_md5);  first_counts=$(last_run row_counts)
./scripts/refresh.sh >/dev/null
second=$(answers_md5); second_counts=$(last_run row_counts)
check "answers identical after a second refresh" "$first" "$second"
check "row counts identical after a second refresh" "$first_counts" "$second_counts"

echo "== 2. Reconciliation with clinical"
# Each row: name, value in reporting, value in clinical. Captured first (not piped into
# the loop) so a failing query counts as a failure and the loop runs in this shell.
if ! reconciliation=$(psql_db -At -F ' ' -c "
    SELECT 'visits',        (SELECT sum(encounters) FROM reporting.mv_specialty_month),
                            (SELECT count(*) FROM clinical.encounters)
    UNION ALL
    SELECT 'charges',       (SELECT sum(charged) FROM reporting.mv_revenue_month)
                          + (SELECT coalesce(sum((row_data->>'charge_amount')::numeric), 0)
                             FROM reporting.quarantine WHERE source_table = 'billing'),
                            (SELECT sum(charge_amount) FROM clinical.billing)
    UNION ALL
    SELECT 'discharges',    (SELECT sum(literal_discharges) FROM reporting.mv_readmission_month),
                            (SELECT count(*) FROM clinical.encounters WHERE discharge_date IS NOT NULL)
    UNION ALL
    SELECT 'literal_readmissions',
                            (SELECT sum(literal_readmitted) FROM reporting.mv_readmission_month),
                            (SELECT count(*) FROM clinical.encounters i
                             WHERE i.discharge_date IS NOT NULL AND EXISTS (
                                 SELECT 1 FROM clinical.encounters n
                                 WHERE n.patient_id = i.patient_id AND n.encounter_id <> i.encounter_id
                                   AND n.admission_date BETWEEN i.discharge_date AND i.discharge_date + 30))
    UNION ALL
    SELECT 'diagnosis_codes', (SELECT count(*) FROM reporting.dim_diagnosis),
                              (SELECT count(DISTINCT upper(replace(trim(icd10_code), '.', '')))
                               FROM clinical.diagnoses)"); then
    check "reconciliation query runs" "ok" "error"
fi
while read -r name reporting clinical; do
    [ -n "$name" ] && check "$name: reporting matches clinical" "$clinical" "$reporting"
done <<< "$reconciliation"

echo "== 3. A failed refresh keeps the previous answers"
before=$(answers_md5)
# Make the next load fail: a rule no visit can satisfy, checked only for new rows.
psql_db -q -c "ALTER TABLE reporting.fact_encounter ADD CONSTRAINT test_force_failure CHECK (false) NOT VALID"
./scripts/refresh.sh >/dev/null 2>&1
check "failed run is logged as failed" "failed" "$(last_run status)"
check "answers unchanged after the failed run" "$before" "$(answers_md5)"
psql_db -q -c "ALTER TABLE reporting.fact_encounter DROP CONSTRAINT test_force_failure"

echo "== 4. Two refreshes cannot overlap"
runs_before=$(run_count)
./scripts/refresh.sh >/dev/null 2>&1 &
first_pid=$!
sleep 3                                                     # let the first one take the lock
second_output=$(./scripts/refresh.sh 2>&1)
wait "$first_pid"
case "$second_output" in
    *"already running"*) check "second refresh exits while the first runs" "yes" "yes" ;;
    *)                   check "second refresh exits while the first runs" "yes" "no" ;;
esac
check "only one new run in the log" "$((runs_before + 1))" "$(run_count)"
check "the first run succeeded" "succeeded" "$(last_run status)"

echo "== 5. Quality gate and data status"
check "status is OK after a good refresh" "OK" "$(psql_db -Atc "SELECT status FROM reporting.data_status")"
before=$(answers_md5)
# Pretend the last good run had twice as many visits, so tonight's load looks like a 50% drop.
psql_db -q -c "
    UPDATE reporting.refresh_log
    SET row_counts = jsonb_set(row_counts, '{fact_encounter}', to_jsonb((row_counts->>'fact_encounter')::bigint * 2))
    WHERE refresh_id = (SELECT max(refresh_id) FROM reporting.refresh_log WHERE status = 'succeeded')"
./scripts/refresh.sh >/dev/null 2>&1
check "a 50% drop in visits fails the run" "failed" "$(last_run status)"
case "$(last_run error)" in
    "Quality gate: visits fell"*) check "the log says why" "yes" "yes" ;;
    *)                            check "the log says why" "yes" "no" ;;
esac
check "answers unchanged after the blocked run" "$before" "$(answers_md5)"
check "status warns the figures are stale" "STALE" "$(psql_db -Atc "SELECT status FROM reporting.data_status")"
# A known, genuine drop can be pushed through by hand; the new good run clears the warning.
psql_db -q -c "SET ROLE reporting_owner" -c "CALL reporting.refresh(p_force => true)"
check "a forced refresh succeeds" "succeeded" "$(last_run status)"
check "status is OK again" "OK" "$(psql_db -Atc "SELECT status FROM reporting.data_status")"

echo
if [ "$failures" -eq 0 ]; then echo "All tests passed."; else echo "$failures test(s) failed."; exit 1; fi
