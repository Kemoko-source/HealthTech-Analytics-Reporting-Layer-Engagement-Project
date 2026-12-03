# Improvement beyond the brief: "Can I trust today's numbers?"

## The problem, in Efua's terms

The brief asks for fast answers on a nightly schedule. It does not say what happens on the
night something goes wrong. Without this improvement, nobody would know:

- **If last night's refresh failed**, the reports still answer instantly, with yesterday's
  (or last week's) figures, and nothing on screen says so.
- **If the refresh "succeeded" on bad input**, such as a half-finished extract, a table
  emptied by mistake upstream, or a new data error rejecting thousands of rows, it would
  publish wrong figures. They might show volumes halved for a specialty, or revenue missing
  for a month.

Either way the first person to notice could be a board member, mid-meeting. Our diagnosis
shows the source data has real problems (`docs/data_findings.md`), so this is a likely
failure, not a theoretical one.

## What was built

**1. A quality gate in the nightly refresh** (`sql/04_refresh.sql`). After loading and before
publishing, the refresh compares the new load with the last good one and **refuses to
publish** if:

| Check | Limit | Why this limit |
|---|---|---|
| Visits dropped | more than 5% | Clinical history only grows; a drop means missing data |
| Bills dropped | more than 5% | Same |
| Rows rejected into quarantine | more than 2% of incoming rows | Normally about 0.1% (730 of about 650,000 on the sample); a jump means a new data problem |

A refused run is logged as failed with a plain reason, for example *"Quality gate: visits fell
from 277376 to 138688 since the last good run"*. The previous night's answers stay in place.
If a drop is genuine, such as records archived on purpose, a person can push it through with
`CALL reporting.refresh(p_force => true)`. That is a deliberate step, never automatic.

**2. A one-line status check** (`sql/05_data_status.sql`, `reports/q0_data_status.sql`). Anyone
can run it before a meeting:

```sql
SELECT * FROM reporting.data_status;
```

| status | message (example) |
|---|---|
| OK | Figures are up to date (updated 03 Dec 2026 14:09). |
| UPDATING | Tonight's update is running. Figures shown are from 02 Dec 2026 02:03. |
| STALE | Figures are from 01 Dec 2026 02:04, not last night: the latest update failed and was not published. Mention this if you present them. |
| NOT READY | No figures yet: the reporting layer has never been refreshed. |

It also shows the latest visit date included, the number of visits and the rows set aside.
It reads only the refresh log, so it answers instantly, even during a refresh. STALE also
covers a missed night (no good run in 26 hours) and a refresh that died without finishing.

## Proof it works

`tests/refresh_tests.sh`, test 5, on the sample. All 24 tests pass:

```
== 5. Quality gate and data status
PASS  status is OK after a good refresh
PASS  a 50% drop in visits fails the run
PASS  the log says why
PASS  answers unchanged after the blocked run
PASS  status warns the figures are stale
PASS  a forced refresh succeeds
PASS  status is OK again
```

The test simulates the drop by editing the last good run's recorded counts. The clinical
data is never touched.

**Cost:** about 0.1 s per refresh on the sample (a few row counts), about 1 s at 3×. No new
tables, no new software: one view and about 30 lines in the refresh.

## What it is worth to Efua

- **No wrong numbers in front of the board without a warning.** A broken load is stopped
  before anyone sees it, and an old one is labelled as old.
- **A 5-second pre-meeting check** that her analysts can run themselves, with no database
  knowledge needed.
- **Faster fixes:** the log says what went wrong and when, so the team starts from a reason
  rather than a hunch.

## Limits

- The limits (5%, 2%, 26 hours) are starting values chosen from the sample. They should be
  reviewed after a month of real nightly runs.
- The gate catches **sudden** changes. A slow drift (a few more bad rows each night) would
  pass; the quarantine counts in `refresh_log` let the team chart that trend if needed.
- Nobody is alerted automatically: someone has to look. Sending an email or chat message on
  STALE is the natural next step, outside this lab's scope.
