-- 03 The four stored answers (ADR-003): materialized views over the facts.
-- Each has a unique index so it can be refreshed CONCURRENTLY: a report reading the
-- old answer is never blocked while the new one is computed.
-- Created empty-but-populated (facts are empty at this point); reporting.refresh() fills them.

SET ROLE reporting_owner;

-- Q1: how busy is each specialty, month by month?
-- Distinct patients are exact at this grain and must not be summed across months.
CREATE MATERIALIZED VIEW reporting.mv_specialty_month AS
SELECT s.specialty_id,
       s.specialty_name,
       f.visit_type,
       f.admission_month,
       count(*)                     AS encounters,
       count(DISTINCT f.patient_id) AS distinct_patients
FROM reporting.fact_encounter f
JOIN reporting.dim_specialty  s ON s.specialty_id = f.specialty_id
GROUP BY s.specialty_id, s.specialty_name, f.visit_type, f.admission_month;
CREATE UNIQUE INDEX ON reporting.mv_specialty_month (specialty_id, visit_type, admission_month);

-- Q2: which diagnoses and procedures go together?
-- Link tables hold each code once per visit, so count(*) = distinct visits per pair.
CREATE MATERIALIZED VIEW reporting.mv_dx_proc_pair AS
SELECT d.icd10_code,
       dd.description AS diagnosis,
       p.cpt_code,
       dp.description AS procedure,
       count(*)       AS encounters
FROM reporting.encounter_diagnosis d
JOIN reporting.encounter_procedure p  ON p.encounter_id = d.encounter_id
JOIN reporting.dim_diagnosis       dd ON dd.icd10_code  = d.icd10_code
JOIN reporting.dim_procedure       dp ON dp.cpt_code    = p.cpt_code
GROUP BY d.icd10_code, dd.description, p.cpt_code, dp.description;
CREATE UNIQUE INDEX ON reporting.mv_dx_proc_pair (icd10_code, cpt_code);

-- Q3: which specialties keep readmitting patients?
-- Counts, not rates, so months and specialties can be added up before dividing.
-- ADR-005 definition and the brief's literal one side by side.
CREATE MATERIALIZED VIEW reporting.mv_readmission_month AS
SELECT s.specialty_id,
       s.specialty_name,
       date_trunc('month', f.discharge_date)::date               AS discharge_month,
       count(*) FILTER (WHERE f.is_readmission_index)            AS index_discharges,
       count(*) FILTER (WHERE f.is_readmitted_30d)               AS readmitted,
       count(*)                                                  AS literal_discharges,
       count(*) FILTER (WHERE f.is_readmitted_30d_literal)       AS literal_readmitted
FROM reporting.fact_encounter f
JOIN reporting.dim_specialty  s ON s.specialty_id = f.specialty_id
WHERE f.discharge_date IS NOT NULL
GROUP BY s.specialty_id, s.specialty_name, date_trunc('month', f.discharge_date);
CREATE UNIQUE INDEX ON reporting.mv_readmission_month (specialty_id, discharge_month);

-- Q4: where does the money come from?
CREATE MATERIALIZED VIEW reporting.mv_revenue_month AS
SELECT s.specialty_id,
       s.specialty_name,
       b.billed_month,
       count(*)             AS bills,
       sum(b.charge_amount) AS charged,
       sum(b.paid_amount)   AS collected
FROM reporting.fact_billing   b
JOIN reporting.fact_encounter f ON f.encounter_id = b.encounter_id
JOIN reporting.dim_specialty  s ON s.specialty_id = f.specialty_id
GROUP BY s.specialty_id, s.specialty_name, b.billed_month;
CREATE UNIQUE INDEX ON reporting.mv_revenue_month (specialty_id, billed_month);

RESET ROLE;
