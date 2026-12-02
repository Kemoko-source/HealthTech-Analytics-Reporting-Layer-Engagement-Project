-- Q4 baseline: where does the money come from?
-- Revenue per specialty per month from billing, run against the clinical schema
-- exactly as it is (no cleaning, no indexes).
--
-- Choices:
--   * Two money columns, because "revenue" means different things to different readers:
--       charged   = what was billed (charge_amount)
--       collected = what was actually received (paid_amount)
--   * Month       = month the bill was raised (billed_at), as finance would report it.
--   * Specialty   = the specialty recorded on the billed encounter.
--   * LEFT JOINs  so bills whose encounter is missing still count (specialty shows empty)
--                 instead of the money silently disappearing.
--   * Bills are summed as they are: duplicates and negative charges are not removed.

SELECT
    s.specialty_name,
    date_trunc('month', b.billed_at)::date AS billing_month,
    count(*)                               AS bills,
    sum(b.charge_amount)                   AS charged,
    sum(b.paid_amount)                     AS collected
FROM clinical.billing b
LEFT JOIN clinical.encounters  e ON e.encounter_id = b.encounter_id
LEFT JOIN clinical.specialties s ON s.specialty_id = e.specialty_id
GROUP BY s.specialty_name, billing_month
ORDER BY s.specialty_name, billing_month;
