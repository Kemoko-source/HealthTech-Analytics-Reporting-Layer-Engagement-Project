-- Q4 on the reporting layer: where does the money come from?
-- Charged and collected per specialty per billing month. Duplicate bills and bills
-- with no visit are excluded (they are in reporting.quarantine).
SELECT specialty_name,
       billed_month,
       bills,
       charged,
       collected
FROM reporting.mv_revenue_month
ORDER BY specialty_name, billed_month;
