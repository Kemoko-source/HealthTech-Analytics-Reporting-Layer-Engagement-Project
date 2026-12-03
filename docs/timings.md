# Timings: before and after the reporting layer

**Date:** 2026-12-03 · **Server:** PostgreSQL 16.15 in Docker, 1 CPU, 1 GB memory,
`shared_buffers` 128 MB (left at the brief's setting; nothing was tuned).

## How we measured

- **Default scale** = the sample copied 4 times (554,752 visits). **3×** = copied 12 times
  (1,664,256 visits). Row counts: `evidence/rowcounts_x4.txt`, `evidence/rowcounts_x12.txt`.
- Each query: one **cold** run straight after a database restart, then 5 **warm** runs;
  we report the warm median (`scripts/measure.sh`). "Cold" means PostgreSQL's cache was empty;
  the operating system's file cache may still have held data.
- **Before** = `baseline/q*.sql` run against the clinical tables. **After** = `reports/q*.sql`
  run against the reporting layer, built with `./scripts/rebuild.sh 4` and `./scripts/rebuild.sh 12`.
- Raw output: `evidence/timings_baseline_x*.txt`, `evidence/timings_reporting_x*.txt`,
  `evidence/refresh_durations_x*.txt`.

## The four questions

| Question | Before, default | After, default | Before, 3× | After, 3× |
|---|---|---|---|---|
| Q1 visits and patients by specialty and month | 1.80 s (cold 1.82 s) | 5.1 ms (cold 5.2 ms) | 5.84 s (cold 6.21 s) | 3.9 ms (cold 4.1 ms) |
| Q2 diagnosis–procedure combinations | 13.09 s (cold 13.32 s) | 2.4 ms (cold 3.2 ms) | 45.43 s (cold 41.22 s) | 1.7 ms (cold 3.7 ms) |
| Q3 30-day readmissions | 1.64 s* (cold 1.73 s) | 2.9 ms (cold 5.8 ms) | 3.41 s (cold 4.90 s) | 2.8 ms (cold 4.9 ms) |
| Q4 revenue by specialty and month | 2.15 s (cold 2.37 s) | 2.3 ms (cold 3.8 ms) | 7.67 s (cold 7.56 s) | 3.1 ms (cold 4.3 ms) |

\* Q3 "before" is our rewritten baseline. The first, naive version (a lookup per visit) was
cancelled after more than 10 minutes (`evidence/q3_naive_attempt_x4.txt`).

**What this means:**
- **Every answer now comes back in a few thousandths of a second, at both scales.** The
  reports read a stored answer of a few hundred rows, so their time does not grow with the
  number of visits. Before, time grew with the data: Q2 went from 13 s to 45 s at 3×.
- Differences of a millisecond or two between the columns are noise, not a trend.
- **None of these reports touches the clinical tables any more**, so they can run during
  business hours without slowing the bedside systems. That was the real problem.

## What we pay for it: the nightly refresh

The work has moved, not disappeared: it now happens once a night, in `reporting.refresh()`.

| Data | Visits | Refresh duration (3 runs) |
|---|---|---|
| Sample | 138,688 | 22–45 s (varied between sessions on this laptop) |
| Default scale (4×) | 554,752 | 167 s, 152 s, 142 s (about 2.5 min) |
| 3× default (12×) | 1,664,256 | 503 s, 502 s, 476 s (about 8 min) |

- The duration grows roughly in line with the data: 3× the visits takes about 3.3× as long.
  At 20% growth a year, the 3× case is several years away, and 8 minutes still fits easily in
  a 02:00 window.
- About 10 s of the sample refresh is foreign-key checking, kept on purpose (ADR-003). That
  is the first thing to remove if the refresh ever outgrows the night. Loading only changed
  rows is the second, but the clinical tables have no "last changed" column to support it.
- The quality gate (the improvement, `docs/improvement.md`) adds about 0.1 s on the sample.
  Its few row counts would cost about 1 s at 3×. The 4× and 12× refresh times above were
  measured before the gate was added.
- During the refresh, reports keep answering from the previous answers. The stored answers
  are swapped in `CONCURRENTLY`, so nobody waits.
- The clinical schema was compared before and after every build: unchanged at both scales
  (`16 objects, md5 01a8b32a…`, `evidence/rebuild_x4.txt`, `evidence/rebuild_x12.txt`).
