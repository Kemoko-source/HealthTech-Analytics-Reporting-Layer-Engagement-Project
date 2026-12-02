-- Data diagnosis: read-only checks on the clinical extract, labelled F-01, F-02, ...
-- Run on the sample load (./scripts/load.sh), so counts describe the real extract:
--     docker compose exec db psql -P pager=off -f /workspace/diagnosis/diagnosis_checks.sql
-- Nothing here changes data. Each check returns one row of counts.
-- Orphan checks use LEFT JOIN ... IS NULL: NOT IN (subquery) falls back to row-by-row
-- scanning on this server and does not finish.

\pset footer off
\echo '=== MONEY ============================================================'

\echo 'F-01 Duplicate bills: same encounter, same amount, same date'
SELECT count(*)              AS duplicate_groups,
       sum(copies - 1)       AS extra_bills,
       sum((copies - 1) * charge_amount) AS overstated_charges
FROM (
    SELECT encounter_id, charge_amount, billed_at, count(*) AS copies
    FROM clinical.billing
    GROUP BY encounter_id, charge_amount, billed_at
    HAVING count(*) > 1
) dup;

\echo 'F-02 Bills whose encounter does not exist'
SELECT count(*)               AS orphan_bills,
       sum(b.charge_amount)   AS charged,
       sum(b.paid_amount)     AS collected
FROM clinical.billing b
LEFT JOIN clinical.encounters e ON e.encounter_id = b.encounter_id
WHERE e.encounter_id IS NULL;

\echo 'F-03 Payment status compared with the amounts'
SELECT payment_status,
       count(*)                                              AS bills,
       count(*) FILTER (WHERE paid_amount = charge_amount)   AS paid_in_full,
       count(*) FILTER (WHERE paid_amount = 0)               AS paid_nothing,
       round(avg(paid_amount / nullif(charge_amount, 0)), 2) AS avg_share_paid
FROM clinical.billing
GROUP BY payment_status
ORDER BY payment_status;

\echo 'F-04 Unusual amounts and dates on bills'
SELECT count(*) FILTER (WHERE b.charge_amount < 0)              AS negative_charges,
       count(*) FILTER (WHERE b.paid_amount > b.charge_amount)  AS paid_more_than_charged,
       count(*) FILTER (WHERE b.charge_amount IS NULL)          AS missing_charge,
       count(*) FILTER (WHERE b.billed_at < e.admission_date)   AS billed_before_visit
FROM clinical.billing b
LEFT JOIN clinical.encounters e ON e.encounter_id = b.encounter_id;

\echo 'F-05 Encounters without any bill, by visit type'
SELECT e.visit_type,
       count(*)                                      AS encounters,
       count(*) FILTER (WHERE b.encounter_id IS NULL) AS without_bill
FROM clinical.encounters e
LEFT JOIN (SELECT DISTINCT encounter_id FROM clinical.billing) b ON b.encounter_id = e.encounter_id
GROUP BY e.visit_type
ORDER BY e.visit_type;

\echo '=== READMISSIONS AND VISITS ==========================================='

\echo 'F-06 Patients with a visit after a discharge marked "expired" (died)'
SELECT count(DISTINCT e.patient_id) AS patients,
       count(*)                     AS visits_after_death
FROM (
    SELECT patient_id, min(discharge_date) AS died_on
    FROM clinical.encounters
    WHERE discharge_disposition = 'expired'
    GROUP BY patient_id
) d
JOIN clinical.encounters e
  ON e.patient_id = d.patient_id
 AND e.admission_date > d.died_on;

\echo 'F-07 Impossible or missing dates on encounters'
SELECT count(*) FILTER (WHERE discharge_date < admission_date)                     AS discharge_before_admission,
       count(*) FILTER (WHERE discharge_date IS NULL)                              AS never_closed,
       count(*) FILTER (WHERE discharge_date IS NULL AND visit_type = 'outpatient') AS never_closed_outpatient,
       count(*) FILTER (WHERE visit_type = 'outpatient' AND discharge_date > admission_date) AS multi_day_outpatient,
       count(*) FILTER (WHERE admission_date > DATE '2026-08-31')                  AS after_extract_end
FROM clinical.encounters;

\echo 'F-08 Never-closed encounters by age (days open at end of extract, 2026-08-31)'
SELECT visit_type,
       count(*) FILTER (WHERE DATE '2026-08-31' - admission_date <= 30) AS open_30_days_or_less,
       count(*) FILTER (WHERE DATE '2026-08-31' - admission_date >  30) AS open_over_30_days
FROM clinical.encounters
WHERE discharge_date IS NULL
GROUP BY visit_type;

\echo 'F-09 Encounters pointing to a patient or provider that does not exist'
SELECT count(*) FILTER (WHERE pa.patient_id  IS NULL) AS unknown_patient,
       count(*) FILTER (WHERE pr.provider_id IS NULL) AS unknown_provider,
       count(*) FILTER (WHERE e.patient_id  IS NULL)  AS blank_patient,
       count(*) FILTER (WHERE e.provider_id IS NULL)  AS blank_provider
FROM clinical.encounters e
LEFT JOIN clinical.patients  pa ON pa.patient_id  = e.patient_id
LEFT JOIN clinical.providers pr ON pr.provider_id = e.provider_id;

\echo '=== SPECIALTY AND DEPARTMENT ==========================================='

\echo 'F-10 Encounter specialty (front-end copy) disagrees with the provider''s specialty'
SELECT count(*)                                              AS encounters_with_known_provider,
       count(*) FILTER (WHERE e.specialty_id <> p.specialty_id) AS specialty_mismatch,
       count(DISTINCT e.provider_id) FILTER (WHERE e.specialty_id <> p.specialty_id) AS providers_involved
FROM clinical.encounters e
JOIN clinical.providers p ON p.provider_id = e.provider_id;

\echo 'F-11 Department recorded on encounters: first month it appears'
SELECT min(admission_date) FILTER (WHERE department_id IS NOT NULL) AS first_with_department,
       max(admission_date) FILTER (WHERE department_id IS NULL)     AS last_without_department,
       count(*) FILTER (WHERE department_id IS NULL)                AS encounters_without_department,
       round(100.0 * count(*) FILTER (WHERE department_id IS NULL) / count(*), 1) AS pct_without
FROM clinical.encounters;

\echo 'F-12 Encounter department disagrees with the provider''s current department (after the upgrade)'
SELECT count(*)                                                   AS encounters_with_department,
       count(*) FILTER (WHERE e.department_id <> p.department_id) AS differs_from_current,
       count(DISTINCT e.provider_id) FILTER (WHERE e.department_id <> p.department_id) AS providers_involved
FROM clinical.encounters e
JOIN clinical.providers p ON p.provider_id = e.provider_id
WHERE e.department_id IS NOT NULL;

\echo 'F-13 Providers seen in more than one department after the upgrade'
SELECT n_departments, count(*) AS providers
FROM (
    SELECT provider_id, count(DISTINCT department_id) AS n_departments
    FROM clinical.encounters
    WHERE department_id IS NOT NULL
    GROUP BY provider_id
) x
GROUP BY n_departments
ORDER BY n_departments;

\echo 'F-14 Encounter department does not match the encounter specialty (by name)'
SELECT count(*)                                              AS encounters_with_department,
       count(*) FILTER (WHERE d.department_name <> s.specialty_name) AS department_specialty_mismatch,
       count(*) FILTER (WHERE d.department_id IS NULL)       AS unknown_department
FROM clinical.encounters e
LEFT JOIN clinical.departments d ON d.department_id = e.department_id
JOIN clinical.specialties     s ON s.specialty_id  = e.specialty_id
WHERE e.department_id IS NOT NULL;

\echo '=== DIAGNOSES AND PROCEDURES ==========================================='

\echo 'F-15 Diagnosis codes written in more than one format'
SELECT count(DISTINCT icd10_code)                                AS codes_as_entered,
       count(DISTINCT upper(replace(trim(icd10_code), '.', ''))) AS codes_after_normalising,
       count(*) FILTER (WHERE icd10_code !~ '\.' AND length(icd10_code) > 3) AS rows_missing_dot,
       count(DISTINCT icd10_description)                         AS descriptions
FROM clinical.diagnoses;

\echo 'F-16 Primary diagnosis per encounter (expected: exactly one)'
SELECT primaries, count(*) AS encounters
FROM (
    SELECT encounter_id, count(*) FILTER (WHERE is_primary) AS primaries
    FROM clinical.diagnoses
    GROUP BY encounter_id
) x
GROUP BY primaries
ORDER BY primaries;

\echo 'F-17 Diagnoses and procedures pointing to an encounter that does not exist'
SELECT 'diagnoses' AS source, count(*) AS rows, count(*) FILTER (WHERE e.encounter_id IS NULL) AS orphans
FROM clinical.diagnoses x LEFT JOIN clinical.encounters e ON e.encounter_id = x.encounter_id
UNION ALL
SELECT 'procedures', count(*), count(*) FILTER (WHERE e.encounter_id IS NULL)
FROM clinical.procedures x LEFT JOIN clinical.encounters e ON e.encounter_id = x.encounter_id;

\echo 'F-18 Diagnoses and procedures dated outside their encounter'
SELECT 'diagnoses' AS source,
       count(*) FILTER (WHERE x.diagnosed_at < e.admission_date) AS before_admission,
       count(*) FILTER (WHERE x.diagnosed_at > e.discharge_date) AS after_discharge
FROM clinical.diagnoses x JOIN clinical.encounters e ON e.encounter_id = x.encounter_id
UNION ALL
SELECT 'procedures',
       count(*) FILTER (WHERE x.performed_at < e.admission_date),
       count(*) FILTER (WHERE x.performed_at > e.discharge_date)
FROM clinical.procedures x JOIN clinical.encounters e ON e.encounter_id = x.encounter_id;

\echo 'F-19 Procedure performed by a different provider from the encounter''s (may be legitimate)'
SELECT count(*)                                              AS procedures,
       count(*) FILTER (WHERE x.provider_id <> e.provider_id) AS other_provider,
       count(*) FILTER (WHERE pr.provider_id IS NULL)        AS unknown_provider
FROM clinical.procedures x
JOIN clinical.encounters e      ON e.encounter_id = x.encounter_id
LEFT JOIN clinical.providers pr ON pr.provider_id = x.provider_id;

\echo 'F-20 Does the procedure fit the specialty? Top procedures per specialty'
SELECT s.specialty_name,
       count(*)                                    AS procedures,
       count(DISTINCT x.cpt_code)                  AS distinct_procedure_codes,
       mode() WITHIN GROUP (ORDER BY x.cpt_description) AS most_common_procedure
FROM clinical.procedures x
JOIN clinical.encounters  e ON e.encounter_id = x.encounter_id
JOIN clinical.specialties s ON s.specialty_id = e.specialty_id
GROUP BY s.specialty_name
ORDER BY s.specialty_name;

\echo '=== PATIENTS AND PROVIDERS ============================================='

\echo 'F-21 Sex coded in several ways'
SELECT coalesce(nullif(sex, ''), '(blank)') AS sex_as_entered, count(*) AS patients
FROM clinical.patients
GROUP BY 1
ORDER BY 2 DESC;

\echo 'F-22 Possible duplicate patients: same name and date of birth'
SELECT count(*)            AS duplicate_groups,
       sum(copies)         AS patients_involved
FROM (
    SELECT lower(first_name), lower(last_name), date_of_birth, count(*) AS copies
    FROM clinical.patients
    GROUP BY 1, 2, 3
    HAVING count(*) > 1
) dup;

\echo 'F-23 Impossible patient dates'
SELECT count(*) FILTER (WHERE p.date_of_birth > p.registered_at)  AS born_after_registration,
       count(*) FILTER (WHERE p.date_of_birth > DATE '2026-08-31') AS born_after_extract,
       count(*) FILTER (WHERE p.date_of_birth < DATE '1900-01-01') AS born_before_1900,
       count(*) FILTER (WHERE p.date_of_birth IS NULL)            AS no_birth_date
FROM clinical.patients p;

\echo 'F-24 Visits before the patient was born or before the provider was hired'
SELECT count(*) FILTER (WHERE e.admission_date < pa.date_of_birth) AS visit_before_birth,
       count(*) FILTER (WHERE e.admission_date < pr.hired_at)       AS visit_before_provider_hired,
       count(*) FILTER (WHERE NOT pr.active)                        AS visits_with_inactive_provider
FROM clinical.encounters e
LEFT JOIN clinical.patients  pa ON pa.patient_id  = e.patient_id
LEFT JOIN clinical.providers pr ON pr.provider_id = e.provider_id;

\echo 'F-25 Provider NPI: duplicates and failed check digit (Luhn with the 80840 prefix)'
SELECT count(*)                       AS providers,
       count(*) - count(DISTINCT npi) AS duplicate_npi,
       count(*) FILTER (WHERE NOT luhn_ok) AS failed_check_digit
FROM (
    SELECT p.npi,
           (SELECT sum(CASE WHEN pos % 2 = 0
                            THEN (digit * 2) / 10 + (digit * 2) % 10
                            ELSE digit END) % 10 = 0
            FROM (SELECT pos, substr(reverse('80840' || p.npi), pos, 1)::int AS digit
                  FROM generate_series(1, 15) AS pos) d) AS luhn_ok
    FROM clinical.providers p
) x;

\echo 'F-26 Reference tables: providers pointing to unknown specialties or departments'
SELECT count(*) FILTER (WHERE s.specialty_id  IS NULL) AS unknown_specialty,
       count(*) FILTER (WHERE d.department_id IS NULL) AS unknown_department,
       count(*) FILTER (WHERE d.department_name <> s2.specialty_name) AS department_differs_from_specialty
FROM clinical.providers p
LEFT JOIN clinical.specialties s  ON s.specialty_id  = p.specialty_id
LEFT JOIN clinical.departments d  ON d.department_id = p.department_id
LEFT JOIN clinical.specialties s2 ON s2.specialty_id = p.specialty_id;
