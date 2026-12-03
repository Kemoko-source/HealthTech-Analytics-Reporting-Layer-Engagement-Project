-- 04 The nightly refresh (ADR-003). Run as:   SET ROLE reporting_owner; CALL reporting.refresh();
--
-- What one run does, in order:
--   1. takes a lock so two refreshes can never overlap (a second one exits at once)
--   2. writes a 'running' row in refresh_log and commits it, so a failure is still recorded
--   3. inside one sub-transaction: updates the small dimensions, records provider
--      department moves (ADR-004), rebuilds all facts from clinical, quarantines bad rows,
--      refreshes the four stored answers
--   4. quality gate (improvement, docs/improvement.md): before publishing, compares the
--      new load with the last good run; a sharp drop or too many rejected rows fails the run
--   5. marks the run 'succeeded' with row counts, or 'failed' with the error; on failure
--      every change from step 3 is rolled back, so reports keep last night's answers
-- Running it twice in a row gives the same result.

SET ROLE reporting_owner;

-- Diagnosis codes arrive as 'I50.9', 'I509', ' i50.9 ' (F-15): one dotted form for all.
-- Strip dots and spaces, upper-case, then put the dot back after the third character.
-- Written as one expression (no FROM) so PostgreSQL inlines it into the calling query;
-- a version with a sub-select was called row by row and made the refresh 5x slower.
CREATE FUNCTION reporting.normalise_icd10(code text) RETURNS text
LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
    SELECT nullif(regexp_replace(upper(regexp_replace(code, '[.[:space:]]', '', 'g')),
                                 '^(.{3})(.+)$', '\1.\2'), '')
$$;


-- --- Provider department history (ADR-004) -----------------------------------
CREATE PROCEDURE reporting.load_dim_provider()
LANGUAGE plpgsql AS $$
BEGIN
    -- First load only: rebuild what history the clinical data still holds.
    --   observed: monthly majority department from visits (recorded since 2025-07-01);
    --             consecutive months in the same department merge into one period
    --   assumed : before the first observation, the first observed department
    --             (or today's department if the provider has no recorded visit)
    IF NOT EXISTS (SELECT 1 FROM reporting.dim_provider WHERE provider_id <> -1) THEN
        INSERT INTO reporting.dim_provider
              (provider_id, full_name, specialty_id, department_id, valid_from, valid_to, history_source)
        WITH monthly AS (
            SELECT e.provider_id,
                   date_trunc('month', e.admission_date)::date          AS month,
                   mode() WITHIN GROUP (ORDER BY e.department_id)       AS department_id
            FROM clinical.encounters e
            JOIN clinical.providers  p ON p.provider_id = e.provider_id
            WHERE e.department_id IS NOT NULL
            GROUP BY e.provider_id, date_trunc('month', e.admission_date)
        ),
        flagged AS (       -- 1 where the department differs from the previous month
            SELECT *, (department_id IS DISTINCT FROM
                       lag(department_id) OVER (PARTITION BY provider_id ORDER BY month))::int AS is_change
            FROM monthly
        ),
        numbered AS (      -- running count of changes = period number
            SELECT *, sum(is_change) OVER (PARTITION BY provider_id ORDER BY month) AS period_no
            FROM flagged
        ),
        periods AS (
            SELECT provider_id, department_id, min(month) AS valid_from
            FROM numbered
            GROUP BY provider_id, department_id, period_no
        ),
        observed AS (      -- each period ends the day before the next one starts
            SELECT provider_id, department_id, valid_from,
                   coalesce(lead(valid_from) OVER w - 1, DATE '9999-12-31') AS valid_to,
                   row_number() OVER w                                       AS period_order
            FROM periods
            WINDOW w AS (PARTITION BY provider_id ORDER BY valid_from)
        ),
        assumed AS (
            SELECT p.provider_id,
                   coalesce(o.department_id, p.department_id)  AS department_id,
                   coalesce(p.hired_at, DATE '1900-01-01')     AS valid_from,
                   coalesce(o.valid_from - 1, DATE '9999-12-31') AS valid_to
            FROM clinical.providers p
            LEFT JOIN observed o ON o.provider_id = p.provider_id AND o.period_order = 1
        ),
        history AS (
            SELECT provider_id, department_id, valid_from, valid_to, 'assumed' AS history_source
            FROM assumed
            WHERE valid_from <= valid_to
            UNION ALL
            SELECT provider_id, department_id, valid_from, valid_to, 'observed'
            FROM observed
        )
        SELECT h.provider_id, p.full_name, p.specialty_id, h.department_id,
               h.valid_from, h.valid_to, h.history_source
        FROM history h
        JOIN clinical.providers p ON p.provider_id = h.provider_id;
    END IF;

    -- Every load: name and specialty are corrected in place (not history).
    UPDATE reporting.dim_provider d
    SET    full_name = p.full_name, specialty_id = p.specialty_id
    FROM   clinical.providers p
    WHERE  p.provider_id = d.provider_id
      AND  (d.full_name, d.specialty_id) IS DISTINCT FROM (p.full_name, p.specialty_id);

    -- Every load: a provider whose department changed gets their current period closed
    -- yesterday and a new period opened today.
    WITH moved AS (
        UPDATE reporting.dim_provider d
        SET    valid_to = current_date - 1
        FROM   clinical.providers p
        WHERE  p.provider_id = d.provider_id
          AND  d.is_current
          AND  d.department_id IS DISTINCT FROM p.department_id
          AND  d.valid_from < current_date
        RETURNING d.provider_id
    )
    INSERT INTO reporting.dim_provider
          (provider_id, full_name, specialty_id, department_id, valid_from, history_source)
    SELECT p.provider_id, p.full_name, p.specialty_id, p.department_id, current_date, 'tracked'
    FROM clinical.providers p
    JOIN moved m ON m.provider_id = p.provider_id;

    -- Every load: providers who joined since the last refresh.
    INSERT INTO reporting.dim_provider
          (provider_id, full_name, specialty_id, department_id, valid_from, history_source)
    SELECT p.provider_id, p.full_name, p.specialty_id, p.department_id,
           coalesce(p.hired_at, current_date), 'tracked'
    FROM clinical.providers p
    WHERE NOT EXISTS (SELECT 1 FROM reporting.dim_provider d WHERE d.provider_id = p.provider_id);
END
$$;


-- --- Facts, links and quarantine ---------------------------------------------
CREATE PROCEDURE reporting.load_facts(p_refresh_id integer)
LANGUAGE plpgsql AS $$
DECLARE
    v_data_end date := (SELECT max(admission_date) FROM clinical.encounters);
BEGIN
    TRUNCATE reporting.fact_billing, reporting.encounter_diagnosis,
             reporting.encounter_procedure, reporting.fact_encounter;

    -- Visits that cannot be placed in time are kept out.
    INSERT INTO reporting.quarantine (refresh_id, source_table, source_id, reason, row_data)
    SELECT p_refresh_id, 'encounters', e.encounter_id, 'missing admission date or visit type', to_jsonb(e)
    FROM clinical.encounters e
    WHERE e.admission_date IS NULL OR e.visit_type IS NULL;

    -- One row per visit. Readmission rules (ADR-005) are written once, here.
    INSERT INTO reporting.fact_encounter
    WITH src AS (
        SELECT e.*,
               coalesce(                                                       -- open visit: NULL -> false
                    e.visit_type = 'inpatient'
                AND e.discharge_date >= e.admission_date                       -- closed, dates possible
                AND coalesce(e.discharge_disposition, '') NOT IN ('transferred', 'planned_readmission')
                AND e.discharge_date <= v_data_end - 30                        -- 30-day window is over
               , false) AS is_index
        FROM clinical.encounters e
        WHERE e.admission_date IS NOT NULL AND e.visit_type IS NOT NULL
    ),
    readmitted AS (    -- index discharges followed by an unplanned inpatient/emergency return
        SELECT i.encounter_id
        FROM src i
        WHERE i.is_index
          AND EXISTS (
              SELECT 1 FROM clinical.encounters n
              WHERE n.patient_id = i.patient_id
                AND n.encounter_id <> i.encounter_id
                AND n.visit_type IN ('inpatient', 'emergency')
                AND n.admission_source IS DISTINCT FROM 'transfer'
                AND n.admission_date BETWEEN i.discharge_date + 1 AND i.discharge_date + 30)
    ),
    readmitted_literal AS (   -- the brief's wording: any discharge, any new visit within 30 days
        SELECT i.encounter_id
        FROM src i
        WHERE i.discharge_date IS NOT NULL
          AND EXISTS (
              SELECT 1 FROM clinical.encounters n
              WHERE n.patient_id = i.patient_id
                AND n.encounter_id <> i.encounter_id
                AND n.admission_date BETWEEN i.discharge_date AND i.discharge_date + 30)
    )
    SELECT e.encounter_id,
           e.patient_id,
           coalesce(dp.provider_key, -1),
           coalesce(s.specialty_id, -1),
           coalesce(e.department_id, dp.department_id),
           CASE WHEN e.department_id  IS NOT NULL THEN 'recorded'
                WHEN dp.department_id IS NOT NULL THEN 'provider_history'
                ELSE 'unknown' END,
           e.visit_type,
           e.admission_date,
           e.discharge_date,
           date_trunc('month', e.admission_date)::date,
           CASE WHEN e.discharge_date >= e.admission_date THEN e.discharge_date - e.admission_date END,
           e.admission_source,
           e.discharge_disposition,
           e.is_index,
           r.encounter_id  IS NOT NULL,
           rl.encounter_id IS NOT NULL
    FROM src e
    LEFT JOIN reporting.dim_provider  dp ON dp.provider_id = e.provider_id
                                        AND e.admission_date BETWEEN dp.valid_from AND dp.valid_to
    LEFT JOIN reporting.dim_specialty s  ON s.specialty_id = e.specialty_id
    LEFT JOIN readmitted              r  ON r.encounter_id  = e.encounter_id
    LEFT JOIN readmitted_literal      rl ON rl.encounter_id = e.encounter_id;

    -- Diagnoses: codes normalised, one row per code per visit; orphans and blanks quarantined.
    INSERT INTO reporting.quarantine (refresh_id, source_table, source_id, reason, row_data)
    SELECT p_refresh_id, 'diagnoses', d.diagnosis_id,
           CASE WHEN f.encounter_id IS NULL THEN 'unknown encounter' ELSE 'missing code' END, to_jsonb(d)
    FROM clinical.diagnoses d
    LEFT JOIN reporting.fact_encounter f ON f.encounter_id = d.encounter_id
    WHERE f.encounter_id IS NULL OR reporting.normalise_icd10(d.icd10_code) IS NULL;

    INSERT INTO reporting.encounter_diagnosis (encounter_id, icd10_code, is_primary)
    SELECT d.encounter_id, reporting.normalise_icd10(d.icd10_code), bool_or(coalesce(d.is_primary, false))
    FROM clinical.diagnoses d
    JOIN reporting.fact_encounter f ON f.encounter_id = d.encounter_id
    WHERE reporting.normalise_icd10(d.icd10_code) IS NOT NULL
    GROUP BY d.encounter_id, reporting.normalise_icd10(d.icd10_code);

    -- Procedures: one row per code per visit; orphans and blanks quarantined.
    INSERT INTO reporting.quarantine (refresh_id, source_table, source_id, reason, row_data)
    SELECT p_refresh_id, 'procedures', x.procedure_id,
           CASE WHEN f.encounter_id IS NULL THEN 'unknown encounter' ELSE 'missing code' END, to_jsonb(x)
    FROM clinical.procedures x
    LEFT JOIN reporting.fact_encounter f ON f.encounter_id = x.encounter_id
    WHERE f.encounter_id IS NULL OR nullif(trim(x.cpt_code), '') IS NULL;

    INSERT INTO reporting.encounter_procedure (encounter_id, cpt_code)
    SELECT DISTINCT x.encounter_id, trim(x.cpt_code)
    FROM clinical.procedures x
    JOIN reporting.fact_encounter f ON f.encounter_id = x.encounter_id
    WHERE nullif(trim(x.cpt_code), '') IS NOT NULL;

    -- Bills: the first of each set of duplicates is kept (F-01); bills with no visit (F-02)
    -- and the extra copies go to quarantine. One pass over billing.
    WITH ranked AS (
        SELECT b.*,
               f.encounter_id IS NOT NULL AS has_visit,
               row_number() OVER (PARTITION BY b.encounter_id, b.charge_amount, b.billed_at
                                  ORDER BY b.billing_id) AS copy_no
        FROM clinical.billing b
        LEFT JOIN reporting.fact_encounter f ON f.encounter_id = b.encounter_id
    ),
    rejected AS (
        INSERT INTO reporting.quarantine (refresh_id, source_table, source_id, reason, row_data)
        SELECT p_refresh_id, 'billing', r.billing_id,
               CASE WHEN NOT r.has_visit THEN 'unknown encounter' ELSE 'duplicate bill' END,
               to_jsonb(r) - 'has_visit' - 'copy_no'
        FROM ranked r
        WHERE NOT r.has_visit OR r.copy_no > 1
    )
    INSERT INTO reporting.fact_billing
          (billing_id, encounter_id, billed_month, charge_amount, paid_amount, payer_type, payment_status)
    SELECT billing_id, encounter_id, date_trunc('month', billed_at)::date,
           charge_amount, paid_amount, payer_type, payment_status
    FROM ranked
    WHERE has_visit AND copy_no = 1;
END
$$;


-- --- The nightly job ---------------------------------------------------------
-- p_force => true skips the quality gate, for a drop that is known to be genuine
-- (for example records archived from the clinical system). Use it by hand, never in cron.
CREATE PROCEDURE reporting.refresh(p_force boolean DEFAULT false)
LANGUAGE plpgsql AS $$
DECLARE
    v_refresh_id integer;
    v_lock_key   constant bigint := hashtext('reporting.refresh');
    -- Quality gate limits. Clinical history only grows, so the new load should never
    -- be much smaller than the last good one; normally about 0.1% of rows are rejected.
    c_max_drop        constant numeric := 0.05;   -- visits or bills down more than 5%
    c_max_quarantined constant numeric := 0.02;   -- more than 2% of incoming rows rejected
    v_previous   jsonb;                           -- row counts of the last good run
    v_visits     bigint;
    v_bills      bigint;
    v_rejected   bigint;
    v_kept       bigint;
BEGIN
    IF NOT pg_try_advisory_lock(v_lock_key) THEN
        RAISE NOTICE 'A refresh is already running; this one exits without changes.';
        RETURN;
    END IF;

    INSERT INTO reporting.refresh_log (status) VALUES ('running')
    RETURNING refresh_id INTO v_refresh_id;
    COMMIT;                                   -- the 'running' row survives a failure

    BEGIN
        DELETE FROM reporting.quarantine;

        INSERT INTO reporting.dim_specialty (specialty_id, specialty_name)
        SELECT specialty_id, specialty_name FROM clinical.specialties
        ON CONFLICT (specialty_id) DO UPDATE SET specialty_name = EXCLUDED.specialty_name;

        INSERT INTO reporting.dim_department (department_id, department_name, hospital_id, hospital_name)
        SELECT department_id, department_name, hospital_id, hospital_name FROM clinical.departments
        ON CONFLICT (department_id) DO UPDATE
        SET department_name = EXCLUDED.department_name,
            hospital_id     = EXCLUDED.hospital_id,
            hospital_name   = EXCLUDED.hospital_name;

        INSERT INTO reporting.dim_diagnosis (icd10_code, description)
        SELECT reporting.normalise_icd10(icd10_code), min(icd10_description)
        FROM clinical.diagnoses
        WHERE reporting.normalise_icd10(icd10_code) IS NOT NULL
        GROUP BY 1
        ON CONFLICT (icd10_code) DO UPDATE SET description = EXCLUDED.description;

        INSERT INTO reporting.dim_procedure (cpt_code, description)
        SELECT trim(cpt_code), min(cpt_description)
        FROM clinical.procedures
        WHERE nullif(trim(cpt_code), '') IS NOT NULL
        GROUP BY 1
        ON CONFLICT (cpt_code) DO UPDATE SET description = EXCLUDED.description;

        CALL reporting.load_dim_provider();
        CALL reporting.load_facts(v_refresh_id);

        -- Quality gate: refuse to publish a load that looks broken. RAISE jumps to the
        -- EXCEPTION block below, so the run is logged as failed with this message and the
        -- previous answers stay in place.
        SELECT row_counts INTO v_previous FROM reporting.refresh_log
        WHERE status = 'succeeded' ORDER BY refresh_id DESC LIMIT 1;   -- none on the first run
        SELECT count(*) INTO v_visits   FROM reporting.fact_encounter;
        SELECT count(*) INTO v_bills    FROM reporting.fact_billing;
        SELECT count(*) INTO v_rejected FROM reporting.quarantine;
        v_kept := v_visits + v_bills
                + (SELECT count(*) FROM reporting.encounter_diagnosis)
                + (SELECT count(*) FROM reporting.encounter_procedure);

        IF NOT p_force THEN
            IF v_visits < (v_previous->>'fact_encounter')::bigint * (1 - c_max_drop) THEN
                RAISE EXCEPTION 'Quality gate: visits fell from % to % since the last good run',
                    v_previous->>'fact_encounter', v_visits;
            END IF;
            IF v_bills < (v_previous->>'fact_billing')::bigint * (1 - c_max_drop) THEN
                RAISE EXCEPTION 'Quality gate: bills fell from % to % since the last good run',
                    v_previous->>'fact_billing', v_bills;
            END IF;
            IF v_rejected > (v_rejected + v_kept) * c_max_quarantined THEN
                RAISE EXCEPTION 'Quality gate: % of % incoming rows were rejected (limit % percent)',
                    v_rejected, v_rejected + v_kept, c_max_quarantined * 100;
            END IF;
        END IF;

        ANALYZE reporting.fact_encounter, reporting.fact_billing,
                reporting.encounter_diagnosis, reporting.encounter_procedure, reporting.dim_provider;

        REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.mv_specialty_month;
        REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.mv_dx_proc_pair;
        REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.mv_readmission_month;
        REFRESH MATERIALIZED VIEW CONCURRENTLY reporting.mv_revenue_month;

        UPDATE reporting.refresh_log
        SET status = 'succeeded',
            finished_at = clock_timestamp(),
            row_counts = jsonb_build_object(
                'fact_encounter',      (SELECT count(*) FROM reporting.fact_encounter),
                'fact_billing',        (SELECT count(*) FROM reporting.fact_billing),
                'encounter_diagnosis', (SELECT count(*) FROM reporting.encounter_diagnosis),
                'encounter_procedure', (SELECT count(*) FROM reporting.encounter_procedure),
                'dim_provider',        (SELECT count(*) FROM reporting.dim_provider),
                'latest_visit',        (SELECT max(admission_date) FROM reporting.fact_encounter),
                'quarantined',         (SELECT coalesce(jsonb_object_agg(reason, n), '{}')
                                        FROM (SELECT source_table || ': ' || reason AS reason, count(*) AS n
                                              FROM reporting.quarantine GROUP BY 1) q))
        WHERE refresh_id = v_refresh_id;
    EXCEPTION WHEN OTHERS THEN
        -- Everything since the COMMIT above is undone; reports keep the previous answers.
        UPDATE reporting.refresh_log
        SET status = 'failed', finished_at = clock_timestamp(), error = SQLERRM
        WHERE refresh_id = v_refresh_id;
    END;
    COMMIT;

    PERFORM pg_advisory_unlock(v_lock_key);
END
$$;

RESET ROLE;
