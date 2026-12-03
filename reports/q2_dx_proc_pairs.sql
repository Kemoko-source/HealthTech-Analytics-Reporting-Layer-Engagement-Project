-- Q2 on the reporting layer: the 25 most common diagnosis-and-procedure combinations.
-- Codes are normalised, so each condition is counted once (F-15). Counts are visits.
SELECT icd10_code,
       diagnosis,
       cpt_code,
       procedure,
       encounters
FROM reporting.mv_dx_proc_pair
ORDER BY encounters DESC, icd10_code, cpt_code
LIMIT 25;
