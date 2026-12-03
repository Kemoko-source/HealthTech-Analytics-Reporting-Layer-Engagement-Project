# ADR-006: A separate reporting schema that only reads the clinical one

**Status:** Accepted · **Date:** 2026-12-03

## Context

Leadership approved a reporting layer on condition that the clinical database is never
touched: analyst queries were slowing bedside systems. Everything must stay on PostgreSQL
and on existing infrastructure. The team is split between adding indexes to the clinical
database and moving to MongoDB.

## Decision

- The reporting layer is a **separate schema, `reporting`, in the same database**.
- **Nothing is created in `clinical`:** no indexes, views, triggers or columns. This is
  proven by comparing the list of objects in `clinical` before and after the build.
- The refresh runs as a dedicated login that can **only read** `clinical` and owns
  `reporting`. Analysts get a login that can only read `reporting`.
- In production, the refresh should read from a copy (replica) of the clinical database, so
  even the nightly read never competes with bedside work. Recommended, not built here.

## Alternatives considered

| Option | Why not |
|---|---|
| Add indexes to the clinical tables | Forbidden by the brief. Also ineffective: Q1, Q2 and Q4 read every row, so an index does not help them, and every index slows every bedside write |
| Separate database on the same server | A stronger wall, but reading `clinical` from it needs a cross-database link (`postgres_fdw`): more setup, another thing to fail, same server load |
| Move to MongoDB | A new product, which the brief rules out this year; and all four questions are joins and totals, which is relational work. See `docs/nosql_memo.md` |
| Raise server memory or sort memory | Not allowed without justification; it only delays the problem, since time grows with the data |

## Consequences

- One server, one backup, one place to look.
- The reporting refresh and the clinical system still share one server; the refresh is
  scheduled at night and its duration is measured.
- **Cost if wrong:** if reporting load ever threatens the clinical system, the `reporting`
  schema moves to its own database or server unchanged; only the refresh's source
  connection changes.
