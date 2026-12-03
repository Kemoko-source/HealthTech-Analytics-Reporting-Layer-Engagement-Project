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
- Two roles separate the duties. `reporting_owner` owns `reporting` and can **only read**
  `clinical` (through the built-in `pg_read_all_data`, so no grant is ever added to a
  clinical table). `reporting_reader` can only read `reporting`. In this lab both are
  group roles without a password: the scripts connect as the lab's admin user and switch
  to `reporting_owner` (`SET ROLE`) before building or refreshing, so every object is
  created and loaded with that role's limited rights. **In production**, create one login
  for the nightly job that is a member of `reporting_owner` only, and one login per analyst
  that is a member of `reporting_reader` only. No one connects as the admin user.
- The database port is published to this machine only (`127.0.0.1`), not to the network.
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
