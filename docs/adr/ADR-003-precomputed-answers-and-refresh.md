# ADR-003: Store the four answers and rebuild them nightly

**Status:** Accepted · **Date:** 2026-12-03

## Context

Every baseline query recomputes its answer from all history on every request: 1.6 s to
13.1 s at default scale and 3.4 s to 45.4 s at 3× (`docs/data_findings.md` §1). The
answers only change when new data arrives. Leadership needs them "instantly, mid-meeting",
on a documented refresh schedule, and the clinical tables have **no "last modified"
column**, so changed rows (a bill moving from outstanding to paid) cannot be detected.

## Decision

**What is pre-computed**

| Stored answer | Grain | Why stored |
|---|---|---|
| `mv_specialty_month` (Q1) | specialty × visit type × month | Distinct-patient counts need a sort over all visits |
| `mv_dx_proc_pair` (Q2) | diagnosis × procedure | The pairing join is the most expensive query (45 s at 3×) |
| `mv_readmission_month` (Q3) | specialty × discharge month | Comparing each discharge with the patient's later visits |
| `mv_revenue_month` (Q4) | specialty × billing month | Every bill joined to its visit |
| Readmission flags on `fact_encounter` | per visit | Computed once so the view and any drill-down agree |

Reports read only these views: a few hundred rows each.

**How the refresh works**

1. One procedure, `reporting.refresh()`, run nightly at **02:00** (outside the business
   hours in which analysts are blocked, and after the day's clinical work is recorded).
2. An advisory lock stops two refreshes overlapping; a second one exits immediately.
3. Facts and link tables are **rebuilt in full** from `clinical`, inside one transaction.
   Either the whole refresh commits or none of it does.
4. `dim_provider` is the exception: it is updated **incrementally** (ADR-004), never
   rebuilt, so its history survives.
5. The four views are refreshed at the end of the same transaction.
6. Every run writes `refresh_log` (start, end, row counts, status, error) and every rejected
   row goes to `quarantine` with its reason.
7. Running the refresh twice in a row gives the same row counts and answers (tested).

## Alternatives considered

| Option | Why not |
|---|---|
| No pre-computation: star schema only, query the facts live | Better than the source, but Q2 and Q1 still sort all visits per request; would not stay instant at 3× |
| Incremental refresh (only new or changed rows) | Faster nightly, but the source cannot tell us what changed; a missed update gives a silently wrong answer. Worth revisiting only if the full rebuild stops fitting the night |
| Summary tables maintained by triggers on `clinical` | Touches the clinical database, which is forbidden, and slows every bedside write |
| Refresh several times a day | Leadership reports monthly; nightly is enough, and each refresh reads the clinical tables in full |
| Materialized views straight on `clinical`, no star | Simplest, but repeats the cleaning rules in every view and cannot keep provider history |

## Consequences

- Answers are as fresh as last night. Today's visits appear tomorrow: stated in the memo.
- Each refresh reads all of `clinical` once a night: about 2.5 min at default scale and 8 min
  at 3× (`docs/timings.md`), while the four reports drop from 1.6–45 s to under 6 ms. If
  the refresh ever outgrows the night, incremental loading is the next step.
- Before publishing, a quality gate refuses a load that shrank or rejected too many rows
  (`docs/improvement.md`).
- **Cost if wrong:** if leadership needs same-day figures, the schedule changes, not the
  design.
- The four views are refreshed `CONCURRENTLY` (each has a unique index), so a report
  reading an answer is never blocked by the refresh. Measured on the sample: concurrent and
  plain refresh cost the same (about 1 s for all four).
- Known cost, accepted: foreign keys are checked row by row during the load, about 10 s of
  the sample refresh (load 18.7 s with keys, 8.1 s without). Dropping and re-adding the
  keys around the load would save that, at the price of more moving parts; revisit only if
  the refresh outgrows its window.
- Tested (`tests/refresh_tests.sh`): a second run gives identical answers; answers
  reconcile with clinical; a failed run is logged and leaves the previous answers in place;
  a refresh started during another exits without changes.
