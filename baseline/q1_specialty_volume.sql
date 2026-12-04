-- Q1 baseline: how busy is each specialty, month by month?
-- Encounters and distinct patients per specialty, visit type and admission month,
-- run against the clinical schema exactly as it is (no cleaning, no indexes).
--
-- Specialty taken from encounters.specialty_id: it is recorded on the encounter
-- itself, so it reflects the visit at the time. providers.specialty_id is the
-- provider's specialty today and would rewrite history if a provider changed.
-- LEFT JOIN so encounters with a missing or unknown specialty are counted, not dropped.
-- Month = month of admission (admission_month). Q4 uses billing_month on purpose: revenue
-- is reported by when the bill was raised, which can fall in a later month than the visit.

SELECT
    s.specialty_name,
    e.visit_type,
    date_trunc('month', e.admission_date)::date AS admission_month,
    count(*)                                     AS encounters,
    count(DISTINCT e.patient_id)                 AS distinct_patients
FROM clinical.encounters e
LEFT JOIN clinical.specialties s ON s.specialty_id = e.specialty_id
GROUP BY s.specialty_name, e.visit_type, admission_month
ORDER BY s.specialty_name, e.visit_type, admission_month;
