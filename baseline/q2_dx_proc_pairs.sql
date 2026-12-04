-- Q2 baseline: what conditions and treatments go together?
-- The most common diagnosis-and-procedure combinations across the whole network,
-- run against the clinical schema exactly as it is (no cleaning, no indexes).
--
-- Counting rule: a pair is counted once per encounter in which both appear.
-- Joining diagnoses to procedures on encounter_id multiplies rows (3 diagnoses x
-- 4 procedures = 12 rows), and the same code can be recorded twice on one encounter,
-- so we count DISTINCT encounters per pair rather than joined rows.
-- Codes are used exactly as entered: no normalising of case, dots or spaces.
-- So this is NOT directly comparable with reports/q2_dx_proc_pairs.sql, which merges
-- spellings of the same code (F-15): there, 'E11.9' and 'e119' count as one diagnosis.

SELECT
    d.icd10_code,
    max(d.icd10_description)      AS diagnosis,
    p.cpt_code,
    max(p.cpt_description)        AS procedure,
    count(DISTINCT d.encounter_id) AS encounters
FROM clinical.diagnoses d
JOIN clinical.procedures p ON p.encounter_id = d.encounter_id
GROUP BY d.icd10_code, p.cpt_code
ORDER BY encounters DESC, d.icd10_code, p.cpt_code
LIMIT 25;
