# HealthTech Reporting Layer — Implementation Plan

Working plan for the M04 engagement. We follow the order from Learning Path
topic 13: **measure the pain → diagnose → declare the grain → build → measure at
both scales → write**. Every claim in a deliverable must trace back to a query
or a timing we saved in `evidence/`.

> **Status (2026-12-03): built.** This was the plan written before the build. Where the
> build differs, the build and the ADRs are right; see "What changed from the plan" below.
> The current layout is in the README.

## What changed from the plan, and why

| Plan | Built | Why |
|---|---|---|
| `staging` schema between clinical and reporting | No staging schema. Cleaning happens in the load queries (`sql/04_refresh.sql`); rejected rows go to `reporting.quarantine` with the reason | One schema fewer to build and secure; the clean-up rules fit in the load queries, and quarantine keeps the evidence |
| `dim_date` | Not built; months are `date_trunc` columns on the facts | Every report groups by month only; no fiscal calendar or holidays were asked for |
| `dim_patient` | Not built; `patient_id` stays on `fact_encounter` | No report needs patient attributes; leaving names and birth dates out is also safer |
| — | `dim_diagnosis`, `dim_procedure` added | One normalised code per condition (F-15) for Q2 |
| `sql/00..07` (eight files) | `sql/01..05` (five files): roles and schema, tables, stored answers, refresh with quality gate, status view | Fewer files, one concern each |
| `scripts/lib.sh`, `scripts/scale.sh` | Not needed | Each script reads `.env` through Docker Compose; scaling is two `scale_up.py` commands in the README |
| SQL tests with rollback | Shell tests (`tests/refresh_tests.sh`) | The refresh commits on its own (to log failures), so it cannot be tested inside a rolled-back transaction |

---

## 0. What we have, and what is missing

In the folder now (`M04_Resources/`, which we never edit):
`schema.sql`, `load.sql`, and 8 CSVs (about 138k encounters, 40.5k patients, 318 providers,
255k diagnoses, 126k procedures, 136k billing rows, 33 departments, 12 specialties).

**Not provided, so we built them ourselves (kept minimal):**

| File | What it does |
|---|---|
| `docker-compose.yml` | PG 16.15, 1 CPU, 1 GB, `shared_buffers=128MB` — limits verified with `docker inspect` |
| `.env.example` / `.env` | Password only in the git-ignored `.env` |
| `README.md` | Setup, scaling, measuring |
| `scripts/scale_up.py` | Copies patients→billing with shifted IDs; default factor **4** (≈555k encounters), 3× = **12** |
| `scripts/load.sh` | Fresh load of sample (`load.sh`) or scaled data (`load.sh 4`) with the unmodified bundle |
| `scripts/measure.sh` | Measurement template: 1 cold run (after restart) + N warm runs → median |

Because the scaler is ours, the findings must say how scaled data was made
(copies keep every problem; providers are not copied).

---

## 1. Project layout

```
project/
  M04_Resources/            # provided bundle, untouched
  .env  .env.example  .gitignore  .gitattributes
  docker-compose.yml        # provided (or identical limits)
  scripts/
    lib.sh                  # load_env
    rebuild.sh              # fresh clinical load + build reporting layer
    scale.sh                # scale_up.py at 1x and 3x, then load
    refresh.sh              # run the scheduled refresh once
    measure.sh              # timing harness (warm median + cold run)
  baseline/                 # the four questions against clinical, as-is
    q1_specialty_volume.sql  q2_dx_proc_pairs.sql
    q3_readmissions.sql      q4_revenue.sql
  diagnosis/
    diagnosis_checks.sql    # read-only checks F-01, F-02, ...
  sql/                      # reporting layer, applied in order
    00_roles.sql            # read-only role on clinical, owner role on reporting
    01_schema.sql           # staging + reporting schemas
    02_dimensions.sql       # dim_date, dim_specialty, dim_department, dim_patient, dim_provider (SCD2)
    03_facts.sql            # fact_encounter, fact_billing, bridges
    04_aggregates.sql       # pre-computed answers
    05_load_functions.sql   # staged load + Type 2 load + refresh
    06_quality_gate.sql     # checks that block a bad refresh from publishing
    07_improvement.sql
  reports/                  # the four questions against the reporting layer
  tests/                    # SQL tests (rollback), refresh-twice test
  evidence/                 # raw EXPLAIN / timing output, row counts
  docs/
    erd_source.(png|md)  erd_reporting.(png|md)
    data_findings.md
    adr/ADR-001..00N-*.md
    nosql_memo.md
    timings.md
    client_memo.md
    improvement.md
  README.md
```

---

## 2. The six sessions

### Session 1 — Environment + "before" numbers (≈ 3 h)
Goal: the pain, proven with real timings, before anything else exists.

1. `git init`, `.gitignore` (`.env`), `.gitattributes`, `.env` from `.env.example`.
2. `docker compose up -d`, load schema + data. **Write down the 8 row counts** from `load.sql` → `evidence/rowcounts_sample.txt`.
3. **Start `scale_up.py` at the default factor in the background now** (it is the long wait).
4. Write the four baseline queries against `clinical` exactly as an analyst would (plain JOIN/GROUP BY, no indexes, no tricks):
   - Q1 encounters + distinct patients by specialty × visit type × month
   - Q2 top diagnosis–procedure pairs network-wide
   - Q3 30-day readmission rate by specialty (self-join / window on patient)
   - Q4 revenue by specialty × month from billing
5. Build `scripts/measure.sh` to the program's template: N warm runs → median (+ p95/max), one cold run (`docker compose restart db` before it; note that the OS page cache inside the Docker VM may survive, and say so).
6. Save `EXPLAIN (ANALYZE, BUFFERS)` for each — the plans are the evidence of *why* it is slow (seq scans, hash joins spilling to disk on 4 MB `work_mem`).

**Rule:** baselines are measured at the scaled size (default factor, then 3×), not on the sample.

### Session 2 — Diagnose the data (≈ 3 h)
Goal: `docs/data_findings.md`, every problem with *how detected, impact, risk rank*.

Read-only checks in `diagnosis/diagnosis_checks.sql`, each labelled F-NN. Hypotheses to test (not conclusions — "not everything that looks wrong is wrong"):

| Area | Check |
|---|---|
| Patients | `sex` coded many ways (F/Female/…); duplicate people (same name + DOB); DOB in the future / after registration |
| Providers | specialty/department orphans; duplicate or invalid NPI (Luhn check); hired after their own encounters |
| Encounters | orphan patient/provider; `discharge < admission`; open encounters (NULL discharge) and how old; `visit_type` spelling/case; future dates; **`department_id` empty before the system upgrade — find the cut-over date**; `specialty_id` (front-end copy) disagreeing with the provider's specialty |
| Diagnoses | ICD-10 codes in several formats (case, dot, spaces) → same condition counted as different; same code with different descriptions; zero or several primaries per encounter; orphans |
| Procedures | performed outside the encounter window; provider differs from encounter provider (may be legit — consults); orphans |
| Billing | several bills per encounter (duplicate vs legit split?); negative charges (refunds/adjustments — probably legit); `paid > charge`; status vocabulary; billed before admission; encounters with no bill |
| Departments | hospital name spelled differently for the same `hospital_id` |

Rank by **risk to Efua**: wrong money / wrong readmission penalty figure first, wrong counts next, cosmetic last. Each finding gets a decision: *fix in staging*, *quarantine*, or *flag, don't fix* (business decision).

Also here: **the readmission definition holes** (Q3) and **provider-history recoverability** (see §4) — both are findings with evidence.

### Session 3 — Design: grain, ERDs, ADRs drafted (≈ 2.5 h)
Goal: decide before DDL. Grain sentence written first.

- **ERD of the source** as it really is (implied relationships, no FKs, the denormalised `specialty_id`, repeated hospital name).
- **Reporting design (star):**
  - `fact_encounter` — **one row per clinical encounter** (proposed grain), with keys to date (admission & discharge), patient, provider *version*, specialty, department, visit type; measures: length of stay, `is_open`, readmission flags.
  - `fact_billing` — one row per billing line (or rolled to encounter — ADR decides), so revenue can't be double-counted through the diagnosis bridge.
  - Diagnosis ↔ procedure many-to-many: `bridge_encounter_diagnosis` + `bridge_encounter_procedure` (cleaned codes), plus a pre-computed `agg_dx_proc_pair` — and we show the *counting-twice* trap explicitly.
  - `dim_provider` **SCD Type 2** (`valid_from`, `valid_to`, `is_current`, department).
  - Pre-computed tables: monthly specialty volume, dx-proc pairs, readmission per index encounter, monthly revenue.
- **Where it lives:** separate `reporting` (+ `staging`) schema vs separate database. Draft the reasoning; in production this would read from a replica. The clinical schema gets **zero** objects added — we prove that with a before/after catalog diff.
- ADR drafts (3–6 total):
  1. Grain of `fact_encounter`
  2. Diagnosis–procedure many-to-many
  3. What we pre-computed, and how it refreshes
  4. Provider department history (SCD2 + what was recovered)
  5. *(optional)* Readmission definition we adopted
  6. *(optional)* Separate schema vs database / no index on clinical / no MongoDB

### Session 4 — Build, load, refresh (≈ 3.5 h)
Goal: a correct layer, rebuilt from scratch with one command.

1. DDL with PKs, FKs (each indexed), CHECKs, NOT NULLs — the reporting layer is where integrity lives.
2. Load: clinical → `staging` (clean/standardise, quarantine with reason) → dims → facts → aggregates.
3. Type 2 load for `dim_provider`: close the old row, open a new one when department changes.
4. **Refresh you can run twice:** one transaction, idempotent (running it twice gives the same row counts), concurrent readers keep seeing the old data until commit (or `REFRESH MATERIALIZED VIEW CONCURRENTLY`). Advisory lock so two refreshes can't overlap.
5. `refresh_log` table: start, end, rows, status. Documented schedule (e.g. nightly 02:00, outside the DBA's business-hours block).
6. Tests: refresh twice → identical results; reporting answers reconcile with the clean baseline numbers (same totals, or differences explained by findings).

### Session 5 — Measure at both scales + improvement (≈ 3 h)
Goal: `docs/timings.md` — before vs after, at default factor and 3×.

- Load default-factor data → rebuild → time Q1–Q4 on clinical and on reporting.
- Load 3× data (generated in the background earlier) → repeat.
- Table per question: warm median, cold, rows returned, plan summary, verdict vs "instant enough for a meeting" (we set and defend a budget, e.g. < 1 s warm).
- Also time the **refresh itself** at both scales — the nightly window has to fit too.
- Build the **improvement beyond the brief** (see §5).

### Session 6 — Write it up + fresh-clone check (≈ 3 h)
- `data_findings.md`, ADRs, `nosql_memo.md`, `timings.md`, `improvement.md`, README.
- **One-page memo to Dr. Mensah**: what she asked for → what she gets, the numbers, the findings that change her reports (e.g. readmission rate), recommendation (on indexes on the clinical DB and on MongoDB), and what we **could not verify**.
- Fresh-clone check: clone into an empty folder, follow README, everything rebuilds and tests pass.
- Sloppiness pass against the checklist in §6.

---

## 3. The four questions — what to watch for

| Q | Trap |
|---|---|
| Q1 volume | Distinct patients **can't be summed** across months/visit types → store counts at the reported grain or keep the distinct logic; specialty from encounter copy vs provider — pick one, say why |
| Q2 dx–proc | Codes need normalising first; one encounter with 3 diagnoses × 4 procedures produces 12 pairs — decide whether to count pairs or encounters, primary diagnosis only or all |
| Q3 readmission | Definition holes: open encounters (no discharge), transfers/same-day re-admits, planned returns, deaths, outpatient follow-ups counted as "readmissions", which specialty gets the blame (discharging vs readmitting), last 30 days of the extract can't be judged yet, duplicate patients hide readmissions |
| Q4 revenue | Charged vs paid vs written-off; billing date vs encounter month; joining through diagnoses multiplies money |

## 4. Provider department history — how we'll answer honestly

- Today: `providers.department_id` = current only.
- After the system upgrade, `encounters.department_id` records where the encounter happened → for each provider, ordered encounter departments give **observed intervals** → reconstruct SCD2 rows (with a rule for noise, e.g. one-off cover shifts).
- Before the upgrade: no department on encounters → history is **lost**; best available is "assume current department", marked low confidence.
- We report: % of encounters with recovered department, number of providers with observed moves, confidence per period, and how many past reports would change. From now on the load captures every change.

## 5. Improvement beyond the brief — candidates (pick in Session 4)

1. **Refresh health check + data-quality gate** *(recommended)*: refresh refuses to publish if checks fail (row counts drop, new unknown codes, orphan spike), and a one-query "is today's data fresh and trustworthy?" status Efua's team can check before a meeting. Worth: nobody presents yesterday's or broken numbers to leadership.
2. Readmission watch list: patients discharged in the last 30 days at high readmission risk, per specialty — ahead of the penalty.
3. Data-quality scorecard per hospital to send back to the clinical system owners.

## 6. Sloppiness checklist (from the Professional Hygiene slide)

| Dimension (weight) | How we satisfy it here |
|---|---|
| Readability & naming (1) | `snake_case`, `dim_`/`fact_`/`bridge_`/`agg_` prefixes, one style of SQL formatting, CTEs named for what they mean — the opposite of the contractor's unreadable procs |
| Structure & architecture (2) | clinical → staging → reporting layers, never mixed; one file per concern; no logic hidden in one huge procedure |
| Correctness & robustness (2) | edge cases (NULL discharge, refunds, duplicates) handled explicitly; no leftover debug SELECTs; refresh is idempotent and lock-protected |
| Error handling & observability (2) | refresh logs every run and failure in `refresh_log`; quarantine keeps reasons; no swallowed exceptions in `DO` blocks; no patient names in logs |
| Security & data protection (3) | password only in `.env`; read-only role on clinical; reporting role can't write clinical; no patient names/DOB in report tables beyond what's needed (minimise PHI); no CSV data committed if the program forbids it |
| Config & dependency hygiene (1) | pinned image versions; settings in compose/.env, not hardcoded; any changed PG setting defended in an ADR |
| API & database hygiene (2) | PKs on every table, FK + index each, no `SELECT *` in reports/loads, no N+1 style loops — set-based only |
| Test hygiene (2) | tests with real assertions: refresh-twice, reconciliation to baseline, constraint refusals; no skipped/commented tests |
| Build, delivery & version control (1) | `rebuild.sh` from zero; one commit per milestone with clear messages, no "fix"/"wip" noise; no `.env` or generated scaled CSVs committed |
| Documentation & completeness (1) | README setup in ~3 commands; every deliverable present; no broken references |

## 7. Deliverable → rubric map

| Rubric (20% each) | Where it's earned |
|---|---|
| Analyze — data diagnosis | Sessions 1–2: baseline timings + ranked `data_findings.md` |
| Apply/Create — reporting layer | Sessions 3–5: ERDs, DDL, refresh, timings at 1× and 3×, clinical untouched |
| Evaluate — reasoning | ADRs, readmission holes, provider-history recoverability, NoSQL memo |
| Evaluate/Create — client memo | Session 6, one page, her language |
| Evaluate/Create — improvement | Session 5, built and measured |
