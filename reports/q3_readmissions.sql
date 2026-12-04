-- Q3 on the reporting layer: 30-day readmission rate per specialty, whole period.
-- readmission_rate_pct uses ADR-005 (unplanned inpatient/emergency return after an
-- inpatient discharge); literal_rate_pct uses the brief's wording, for comparison.
-- HEADLINE: quote readmission_rate_pct. literal_rate_pct is shown only so the two
-- definitions can be compared until Dr. Mensah confirms ADR-005.
-- Counts are summed first, then divided, so the rate is weighted correctly.
SELECT specialty_name,
       sum(index_discharges)                                                    AS index_discharges,
       sum(readmitted)                                                          AS readmitted,
       round(100.0 * sum(readmitted) / nullif(sum(index_discharges), 0), 1)     AS readmission_rate_pct,
       round(100.0 * sum(literal_readmitted) / nullif(sum(literal_discharges), 0), 1) AS literal_rate_pct
FROM reporting.mv_readmission_month
GROUP BY specialty_name
ORDER BY readmission_rate_pct DESC;
