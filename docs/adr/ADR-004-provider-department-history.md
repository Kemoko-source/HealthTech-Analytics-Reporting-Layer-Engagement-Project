# ADR-004: Provider department history is kept as dated versions, and partly reconstructed

**Status:** Accepted · **Date:** 2026-12-03

## Context

Compliance requires that reports about the past show where a provider worked **at the
time**. The clinical system stores only the current department (`providers.department_id`)
and overwrites it when a provider moves. The only historical evidence is the department
written on each visit, which exists only from **2025-07-01** (F-11: 41% of visits have none).

Evidence from the extract (`docs/data_findings.md` §4):
- 29 known providers appear in two departments after July 2025; 28 of them end in their
  current department, so the moves are real.
- Only 2 moves are clean switches; 27 overlap for weeks to months.

## Decision

**From now on (tracked, high confidence).** `dim_provider` has one row per provider per
department period (`valid_from`, `valid_to`, `is_current`), a slowly changing dimension
Type 2. Each refresh compares every provider's current department with their open row; on a
change it closes the old row (`valid_to` = refresh date − 1) and opens a new one
(`history_source = 'tracked'`). This table is never rebuilt.

**2025-07-01 onward (observed, medium confidence).** Built once at first load: for each
provider, take the department most of their visits were in, per month; merge consecutive
months with the same department into one period (`history_source = 'observed'`). The month a
provider's majority department changes is the estimated move date. One-off visits in another
department (cover shifts) do not create a period.

**Before 2025-07-01 (assumed, low confidence).** Nothing records it. Each provider is
assumed to have been in the **first department observed in July 2025**, not today's
department: it is the closest evidence in time (`history_source = 'assumed'`). Periods start
at the provider's hire date.

**How visits use it.** A visit takes its own recorded department when there is one;
otherwise the department of the provider version valid on the admission date
(`fact_encounter.department_source` says which).

## Alternatives considered

| Option | Why not |
|---|---|
| Type 1 (overwrite with current) | What the source does; rewrites history, which compliance forbids |
| Department columns on the visit only | Works from July 2025 but leaves 41% of visits blank and gives no provider-level history |
| Type 2 tracked from today, no reconstruction | Honest but throws away 14 months of real evidence |
| Assume today's department for the past | Simple, but wrong for every provider who moved; the first observed department is closer in time |
| History table maintained by a trigger on `clinical.providers` | Most precise, but touches the clinical database |

## Consequences

- Reports by department for July 2025 onward reflect where providers actually were.
- Reports before July 2025 by department are **estimates**, marked as such; their confidence
  is stated in the memo, not hidden.
- Not recoverable: moves by the 218 unknown provider IDs (F-09), and any move made and
  reversed before July 2025.
- Changes are seen at nightly granularity: a move is dated to the refresh that saw it.
- **Cost if wrong:** if the overlap periods are real dual appointments rather than
  transitions, the majority rule assigns each month to one department; that would need a
  provider-to-department many-to-many instead.
