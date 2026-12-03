-- Q1 on the reporting layer: how busy is each specialty, month by month?
-- Reads the stored answer (one row per specialty, visit type and month).
SELECT specialty_name,
       visit_type,
       admission_month,
       encounters,
       distinct_patients
FROM reporting.mv_specialty_month
ORDER BY specialty_name, visit_type, admission_month;
