# Data diagnosis: the clinical extract as it is

**Purpose.** Show, with measurements, why the clinical schema cannot answer leadership's four
questions in a meeting, and list every data problem found, ranked by the risk it poses to
the numbers leadership will see.

**What was measured.**

| Item | Value |
|---|---|
| Server | PostgreSQL 16.15, 1 CPU, 1 GB memory, `shared_buffers=128MB`, other settings default |
| Sample extract (findings counted here) | 40,520 patients · 318 providers · 138,688 encounters · 255,612 diagnoses · 126,377 procedures · 136,612 bills · 33 departments · 12 specialties |
| Default scale (×4) | 162,080 patients · 554,752 encounters · 1,022,448 diagnoses · 546,448 bills |
| 3× default (×12) | 486,240 patients · 1,664,256 encounters · 3,067,344 diagnoses · 1,639,344 bills |
| Extract window | 2024-09-01 to 2026-08-31 (24 months) |

Scaled data is produced by `scripts/scale_up.py`, which copies patients and everything that
belongs to them with shifted IDs. Every problem below therefore appears 4× and 12× as often
in the scaled data; counts here come from the original extract.

Evidence: `evidence/rowcounts_*.txt`, `evidence/q*_baseline_plan_x4.txt`,
`evidence/timings_baseline_x*.txt`, `evidence/diagnosis_checks_sample.txt`.
Checks: `diagnosis/diagnosis_checks.sql` (read-only, labelled F-01 to F-26).

---

## 1. The four questions against the clinical schema

Queries: `baseline/q1`–`q4`. Written as an analyst would: plain joins and grouping, no
indexes, no cleaning. Timing: one cold run after a database restart, then five warm runs;
the warm median is reported.

| Question | Default scale: cold / warm | 3× scale: cold / warm | Why it is slow (from the plan) |
|---|---|---|---|
| Q1 Specialty volume by month | 1.8 s / 1.8 s | 6.2 s / 5.8 s | Reads every encounter; distinct-patient count sorts 24 MB on disk (memory per sort: 4 MB) |
| Q2 Diagnosis–procedure pairs | 13.3 s / 13.1 s | 41.2 s / 45.4 s | Join produces ~950k pair rows; distinct counting sorts ~100 MB on disk |
| Q3 Readmission rate (first draft) | cancelled after 10+ min | not attempted | Check ran once per discharge (552k times), each a full scan of encounters |
| Q3 Readmission rate (rewritten) | 1.7 s / 1.6 s | 4.9 s / 3.4 s | One pass over encounters (semi-join); hash table spills to disk in 8 batches |
| Q4 Revenue by specialty by month | 2.4 s / 2.2 s | 7.6 s / 7.7 s | Reads every bill and joins every encounter |

**What this proves.**
- Every answer is recomputed from all history on every request, so time grows at least in
  step with the data (×3 data gave ×2.1 to ×3.6 time). Next year's ~20% growth makes every
  report slower, permanently.
- Q2 is already beyond a meeting's patience at default scale and reaches 45 s at 3×.
- The natural way to write the readmission query does not finish. That is the "nobody can
  compute a readmission rate in under an hour" complaint, reproduced.
- Q2's warm runs are no faster than its cold run: the cost is sorting on disk, not reading
  tables, so a bigger cache would not help.
- All four run on the same server as bedside systems; each one is a full read of the largest
  tables. This is why the DBA blocks analysts in business hours.
- Note on "cold": a restart empties PostgreSQL's cache, but the Docker VM's file cache can
  survive, so cold times are a lower bound.

**The answers themselves are also unreliable** because of the problems in section 2: Q2 counts
each condition under two codes (F-15), Q4 includes duplicate bills (F-01), and Q3 uses a
definition that mostly counts routine follow-ups (section 3).

---

## 2. Findings, ranked by risk

Risk = how badly the problem distorts a number leadership will act on, multiplied by how
many rows it touches. **High:** changes one of the four reported answers. **Medium:**
distorts history, a subgroup, or a future report. **Low:** real but outside the four reports.

Decision codes: **Fix** = correct while loading the reporting layer (the clinical original is unchanged);
**Quarantine** = keep out of reports, store with the reason; **Flag** = report the problem
and leave the business decision to HealthTech; **Accept** = not an error.

### High risk

| ID | Finding | How detected | Count (sample) | Impact | Decision |
|---|---|---|---|---|---|
| F-01 | **Duplicate bills**: same encounter, same amount, same date | F-01: group billing by encounter, amount, date; count > 1 | 420 extra bills; 872,821 overstated charges | Q4 revenue overstated | **Fix**: keep one bill per group, log removed copies |
| F-06 | **Patients marked as died who have later visits** | F-06: first `expired` discharge per patient, joined to later admissions | 1,812 of 2,515 "deceased" patients (72%); 9,400 later visits | The death marker cannot be trusted. Readmission rules that exclude deaths would exclude the wrong people; if the deaths are real, later visits are filed under the wrong patient | **Flag** to clinical records. Readmission figures carry a caveat; deaths are not used as an exclusion until confirmed |
| F-15 | **Diagnosis codes in two formats** (`I50.9` and `I509`) | F-15: distinct codes before and after removing dots and spaces and upper-casing | 37 codes that are really 20; 15,114 rows without the dot | Q2 splits each condition in two and undercounts it; any diagnosis report is wrong | **Fix**: normalise to the dotted form; keep the original value |
| F-03 | **Payment status unrelated to amounts** | F-03: share paid and paid-in-full, per status | "Paid" bills average 69% paid; "outstanding" also 68%; paid-in-full rate the same (about one third) in every status | Any report by payment status (outstanding debt, write-offs) is meaningless | **Flag**. Revenue reports use amounts (charged, collected), never status |
| F-20 | **Procedures do not fit specialties** | F-20: most common procedure per specialty | Chemotherapy is the top procedure in Emergency Medicine; hip replacement in Obstetrics; every specialty uses all 15 codes | Q2's combinations are mostly noise: only breast cancer with chemotherapy (2× any other pair) stands out. Procedures may be linked to the wrong encounters | **Flag**. Q2 is delivered with that caveat; cannot be repaired from the data |
| F-02 | **Bills for encounters that do not exist** | F-02: billing left-joined to encounters | 311 bills; 636,178 charged; 0 collected | Money with no specialty or month of care; Q4 either drops it silently or shows "unknown" | **Quarantine**, reported as a separate "unassigned" total; zero collected suggests test or placeholder bills — ask billing |
| F-09 | **Visits pointing to unknown providers or patients** | F-09: encounters left-joined to providers and patients | 240 visits under 218 unknown provider IDs; 95 visits with unknown patients | Visits with no provider department; unknown-patient visits cannot be linked for readmission | **Fix**: keep the visits, attach to an "Unknown" provider/patient so totals still add up |

### Medium risk

| ID | Finding | How detected | Count (sample) | Impact | Decision |
|---|---|---|---|---|---|
| F-11 | **No department recorded before the system upgrade** | F-11: first and last month with and without `department_id` | Empty for every visit before 2025-07-01: 57,434 visits (41%) | Department history for the first 10 months is lost (see section 4) | **Flag**; history rebuilt where possible |
| F-12 / F-13 | **Providers seen in two departments** after the upgrade | F-12: visit department vs provider's current department; F-13: departments per provider | 29 known providers, 3,649 visits differ from current department | Evidence that providers move; reports by current department misplace their past work | **Fix**: provider department history (section 4) |
| F-10 | **Visit specialty disagrees with provider's specialty** | F-10: `encounters.specialty_id` vs `providers.specialty_id` | 1,397 visits across 314 providers | Specialty totals differ depending on which column a report uses | **Decide**: use the visit's specialty (recorded at the time); flag the disagreement |
| F-14 | **Visit department does not match visit specialty** | F-14: department name vs specialty name | 2,681 of 81,254 visits with a department | Department and specialty reports will not reconcile | **Flag** |
| F-07 | **Discharge before admission** | F-07 | 180 visits | Negative stays; readmission windows built from impossible dates | **Quarantine** from length-of-stay and readmission; keep in visit counts |
| F-08 | **Inpatient stays never closed** | F-08: open visits by age at extract end | 312 inpatient visits open more than 30 days (253 open ≤ 30 days are plausibly still in hospital) | Cannot start a readmission; stays look endless | **Flag** the 312; treat ≤ 30 days as genuinely open |
| F-22 | **Possible duplicate patients** (same name and birth date) | F-22 | 240 groups, 481 patients | A readmission split across two records is missed; distinct-patient counts slightly high | **Flag**; merging patients is a clinical-records decision |
| F-16 | **Several "primary" diagnoses; visits with none** | F-16; count of encounters without diagnoses | 1,515 visits with 2–3 primaries; 2,806 visits with no diagnosis | A "primary diagnosis" report double-counts; some visits invisible to Q2 | **Flag**; Q2 uses all diagnoses, not only primaries |
| F-05 | **Visits with no bill** | F-05 | 2,806 (2,279 outpatient) | Revenue per visit understated, or some visits are not billable | **Flag**: may be legitimate (free clinics); ask finance |
| F-18 | **Diagnoses or procedures dated after discharge** | F-18 | 314 diagnoses, 159 procedures | Minor; dates not used in the four reports | **Flag** |

### Low risk

| ID | Finding | How detected | Count (sample) | Impact | Decision |
|---|---|---|---|---|---|
| F-21 | **Sex coded ten ways** (`F`, `f`, `Female`, `M`, `m`, `Male`, `1`, `2`, `U`, blank) | F-21 | Every patient; 6,712 coded `1`/`2` with no documented meaning | Not used in the four reports; any future demographic report is wrong | **Fix**: map to Female / Male / Unknown; `1`/`2` → Unknown until the coding is confirmed |
| F-23 | **Impossible birth dates** | F-23 | 1,645 born after registration; 28 after the extract; 70 before 1900 | Ages wrong; not used in the four reports | **Flag** |
| F-24a | **Visits before the patient was born** | F-24 | 139 | Same | **Flag** |

### Looked wrong, accepted as correct

| ID | Observation | Why it is accepted |
|---|---|---|
| F-04 | 141 negative charges | Consistent with refunds and adjustments; kept in revenue |
| F-04 | 577 bills paid more than charged | Plausible overpayment pending refund; kept, flagged to finance |
| F-24b | 5,229 visits with now-inactive providers | Providers left after the visit; history, not error |
| F-19 | 208 procedures by a provider other than the visit's | Consultations and assisting providers |
| — | Hospital name repeated on every department row | Consistent for every hospital (F-26 and direct check): redundant storage, not inconsistency |
| F-25 | 290 of 318 NPIs fail the check digit; none duplicated | NPIs look randomly assigned in this extract. Not used by any report; noted, not acted on |
| F-26 | Providers' specialties and departments all exist and match by name | Reference data is clean |

---

## 3. The readmission definition and its holes (Q3)

The brief's definition: *a discharge followed by a new encounter for the same patient within
30 days.* Applied literally (default scale), every specialty lands between 24% and 28%.
Measured on the 138,356 readmissions it produces (one readmission can fall in several rows):

| Hole | Count | Effect |
|---|---|---|
| Return visit is an outpatient appointment | 91,984 (66%) | Planned follow-ups counted as failures — the main distortion |
| Index visit was itself an outpatient appointment | 74,872 (54%) | A clinic visit "readmits" |
| Transfer involved | 22,740 | One continuous stay counted twice |
| Return on the discharge day | 8,892 | Mostly transfers or continuations |
| Discharge marked `planned_readmission` | 6,724 | The return was intended |
| Patient marked as died, then returned (F-06) | 3,100 | Data error |
| Discharges in the last 30 days of the extract | 22,444 | Their 30 days are not over; recent months look better than they are |
| Never-closed visits (F-08) | 2,260 | Cannot start a readmission |
| Discharge before admission (F-07) | 720 | Window computed from impossible dates |
| Duplicate patients (F-22) | 240 groups (sample) | Readmissions split across records are missed |

Also undefined: **which specialty is accountable** (the discharging one or the readmitting
one) and **whether the 30 days run from discharge or admission**.

**Proposed definition** (decided in an ADR): an inpatient discharge, alive and not
transferred or planned, followed by an unplanned inpatient or emergency admission for the
same patient 1–30 days later; charged to the discharging specialty; discharges in the last
30 days of the data excluded until their window closes.

---

## 4. Provider department history: what is recoverable

`providers.department_id` holds only today's department. The only historical signal is the
department written on each visit, which exists from 2025-07-01 (F-11).

| Period | Share of visits | Recoverable? | Confidence | How |
|---|---|---|---|---|
| 2024-09-01 to 2025-06-30 | 41% | **Lost** | Low | Nothing records the department; the only option is today's department, wrong for anyone who moved before July 2025 |
| 2025-07-01 to 2026-08-31 | 59% | **Partially** | Medium | Each visit's department shows where the provider worked. 29 known providers appear in two departments; **28 of them end in their current department**, so the moves are real and point the right way. Only 2 are clean switches; 27 overlap for weeks to months, which looks like a transition period or loosely entered departments. A move date can be estimated per provider (e.g. the date after which most visits are in the new department) |
| From the first refresh onward | — | **Fully tracked** | High | The reporting layer records every change with its dates |

Not recoverable at all: moves by the 218 unknown provider IDs (F-09), and any move that
happened and reversed before July 2025.

---

## 5. What this diagnosis could not verify

- Whether "expired" or the later visits are the error in F-06 (needs clinical records).
- Whether the 311 bills with no encounter (F-02) are test data, deleted visits, or another
  system's records.
- What `1` and `2` mean in the sex field (F-21).
- Whether procedures are linked to the right visits (F-20): the pattern says no, but only the
  source system's owners can confirm.
- Whether bills are allowed to be split; the one encounter with two different bills
  (421 encounters have two bills, 420 of them exact duplicates) was treated as legitimate.
