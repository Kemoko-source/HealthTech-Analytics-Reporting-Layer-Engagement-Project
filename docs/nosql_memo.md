# Should any of this move to MongoDB (or another NoSQL store)?

**To:** Dr. Efua Mensah and the analytics team · **Date:** 2026-12-03

Part of the team wants to move reporting to MongoDB. This memo works through each workload
in this engagement and asks which kind of store fits it. Short answer: **none of the four
leadership questions fits a document or key-value store well.** Two small workloads would
fit one, and PostgreSQL already covers both.

## What each kind of store is good at

| Store | Good at | Poor at |
|---|---|---|
| Document (MongoDB) | Fetching or saving **one whole thing at once**: a patient's chart, a form, data whose shape changes often | Questions that join many kinds of record, or total across the whole history |
| Key-value (Redis) | Returning a ready-made value by its name in under a millisecond | Any question it was not prepared for in advance |
| Relational (PostgreSQL) | Joining records, totals and distinct counts over everything, enforcing rules about the data | Records whose shape differs from row to row (although its `jsonb` column type handles this) |

## Workload by workload

| Workload | What it needs | Best fit | Why |
|---|---|---|---|
| Q1 visits and distinct patients by specialty, month and visit type | A pass over all visits, joined to providers and specialties, counting each patient once | Relational | Distinct counts across the whole history are a relational strength. In MongoDB they are an aggregation pipeline over every document, the same work done more slowly |
| Q2 diagnosis and procedure combinations | Many diagnoses × many procedures per visit (ADR-002) | Relational | Nesting both lists inside each visit document works, but pairing them still means unwinding every visit on every request. Our stored answer reads a few hundred rows instead |
| Q3 30-day readmissions | Each discharge compared with **the same patient's later visits** | Relational, with caveats | A document per patient holding all their visits would make this check easy. But Q1, Q2 and Q4 group by visit, specialty and bill, and a store can be shaped around only one of those. And the real issue with Q3 is its definition (ADR-005), which a database cannot fix |
| Q4 revenue by specialty and month | Bills joined to visits, with duplicates and orphaned bills removed | Relational | Finding orphans and duplicates (F-01, F-02) means checking references. A schemaless store does not check them at all |
| Provider department history | Periods with start and end dates (ADR-004) | Relational | Questions like "which department was this provider in on that date?" are range joins |
| **Quarantined rows** | Keep a rejected row of any table exactly as it arrived, with the reason | **Document** | Rows come in different shapes from different tables. We already store them as `jsonb` in PostgreSQL (`reporting.quarantine`) |
| **Serving the four answers to a dashboard** | Return a finished answer instantly | **Key-value** | The answer is ready-made and is fetched by name. The stored answers already return in milliseconds (`docs/timings.md`), so a separate cache adds nothing yet |

## Why the rest stays relational

1. **The questions are joins and totals.** All four cross at least three tables and summarise
   the whole history. Relational databases are built for this.
2. **The data needs rules more than flexibility.** Most of the problems we found are
   **broken references and impossible values**: bills for visits that do not exist, visits
   for unknown patients, discharges before admissions (`docs/data_findings.md`). A
   schemaless store would accept more of these silently. The reporting layer enforces
   foreign keys and checks, and quarantines the rows that break them.
3. **The slowness was never caused by the database product.** Reports were slow because
   they recalculated everything from raw data on every request, on the clinical database
   itself. Pre-computing the answers in a separate layer fixed that (milliseconds instead of
   seconds) without changing the product.
4. **Cost and risk.** A second database product means a migration, new skills, new backups
   and a second copy of patient data to secure. The brief keeps us on PostgreSQL. Nothing
   measured here would justify the change.

## When to revisit

- If the team builds a **patient-timeline screen** for clinicians (one patient's whole
  history, read as a unit), consider a document model for that screen only. Even then,
  PostgreSQL `jsonb` would probably be enough.
- If many users hit dashboards at once and the stored answers stop being instant, add a
  key-value cache in front of them. Our measurements show no sign of this yet.
