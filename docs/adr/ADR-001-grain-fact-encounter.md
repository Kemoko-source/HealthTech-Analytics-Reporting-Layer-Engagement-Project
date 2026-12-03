# ADR-001: One row of the central table is one patient visit

**Status:** Accepted · **Date:** 2026-12-03

## Context

Leadership's four questions count visits (Q1), compare a patient's visits with each other
(Q3), pair the diagnoses and procedures of a visit (Q2), and total the bills of visits (Q4).
The clinical system records care at several levels: patient, encounter, diagnosis line,
procedure line, bill line. The central fact table needs one level, fixed before any table
is written, because every load, view and report depends on it.

## Decision

> **One row of `fact_encounter` = one patient visit (one clinical encounter), as recorded in
> the clinical system.**

Each row carries the visit's own specialty, the provider version valid on the admission date,
the department (recorded, or from provider history), dates, length of stay, and the
readmission flags from ADR-005. Lines that are finer than a visit live in their own tables:
`encounter_diagnosis`, `encounter_procedure` (ADR-002) and `fact_billing` (one row per bill).

Encounters with an unknown provider or patient (F-09) are kept, pointing at an "unknown"
member, so visit totals still match the source. Encounters with impossible dates (F-07) are
kept for counting and excluded only from length of stay and readmissions.

## Alternatives considered

| Grain | Why not |
|---|---|
| One row per diagnosis–procedure pair | Multiplies each visit by its pairs: a visit with 3 diagnoses and 4 procedures becomes 12 rows. Q1 and Q4 would have to undo that every time, and a forgotten DISTINCT double-counts |
| One row per bill | Visits without a bill (2,806, F-05) disappear from volume reports; visits with two bills count twice |
| One row per patient per month (pre-aggregated) | Fast for Q1 but loses the visit-to-visit sequence Q3 needs, and cannot answer a new question at a different grain |
| One row per day of a stay | Useful for bed occupancy, which no one asked for; multiplies inpatient rows by length of stay |

## Consequences

- Q1, Q3 and Q4 each read one row per visit; nothing has to be de-duplicated at query time.
- Distinct-patient counts are **not additive**: patients per month cannot be summed into
  patients per quarter. The stored Q1 answer is computed at its exact reporting grain; a new
  period needs its own count.
- **Cost if wrong:** if leadership later needs per-bed-day or per-procedure measures, those
  need a new fact table beside this one, not a change to it. Changing this grain itself would
  mean rewriting the load and all four answers.
