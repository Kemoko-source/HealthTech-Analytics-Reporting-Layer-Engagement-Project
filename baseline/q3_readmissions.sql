-- Q3 baseline: which specialties keep readmitting patients?
-- 30-day readmission rate per specialty, using the brief's definition literally:
-- "a discharge followed by a new encounter for the same patient within 30 days".
-- Run against the clinical schema exactly as it is (no cleaning, no indexes).
--
-- Choices made to apply that definition as written (each one is a hole to report):
--   * Index visit   = any encounter with a discharge date, of any visit type.
--   * Readmission   = any other encounter for the same patient admitted on the
--                     discharge day or up to 30 days after it, of any visit type.
--   * Blame         = the specialty of the visit the patient was discharged from.
--   * Not excluded  = transfers, planned readmissions, patients who died,
--                     discharges in the last 30 days of the extract.
--   * Open visits (no discharge date) cannot start a readmission and are left out.
--
-- The first draft ran the readmission check once per discharge and never finished
-- (evidence/q3_naive_attempt_x4.txt). Here the check sits in a WHERE EXISTS, which
-- PostgreSQL runs as one pass over all encounters (a semi-join).

WITH discharges AS (
    -- every visit that ended, i.e. every possible starting point for a readmission
    SELECT encounter_id, patient_id, specialty_id, discharge_date
    FROM clinical.encounters
    WHERE discharge_date IS NOT NULL
),
readmitted AS (
    -- the discharges followed by another visit for the same patient within 30 days
    SELECT d.encounter_id
    FROM discharges d
    WHERE EXISTS (
        SELECT 1
        FROM clinical.encounters n
        WHERE n.patient_id     = d.patient_id
          AND n.encounter_id  <> d.encounter_id
          AND n.admission_date BETWEEN d.discharge_date AND d.discharge_date + 30
    )
)
SELECT
    s.specialty_name,
    count(*)                 AS discharges,
    count(r.encounter_id)    AS readmitted,
    round(100.0 * count(r.encounter_id) / count(*), 1) AS readmission_rate_pct
FROM discharges d
LEFT JOIN readmitted r          ON r.encounter_id = d.encounter_id
LEFT JOIN clinical.specialties s ON s.specialty_id = d.specialty_id
GROUP BY s.specialty_name
ORDER BY readmission_rate_pct DESC;
