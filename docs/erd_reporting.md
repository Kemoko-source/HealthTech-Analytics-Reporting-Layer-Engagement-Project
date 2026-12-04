# ERD: the reporting layer

Schema `reporting`, in the same database as `clinical`, which it only reads
([ADR-006](adr/ADR-006-reporting-schema-location.md)). Rebuilt nightly from `clinical`
([ADR-003](adr/ADR-003-precomputed-answers-and-refresh.md)), except `dim_provider`, which
keeps its history across refreshes ([ADR-004](adr/ADR-004-provider-department-history.md)).

**Grain of the central table:** one row of `fact_encounter` = one patient visit (one clinical
encounter) as recorded in the clinical system ([ADR-001](adr/ADR-001-grain-fact-encounter.md)).

![Reporting ERD](erd_reporting.png)

*PNG last exported from [erd_reporting.drawio](erd_reporting.drawio) on 2026-12-03. The .drawio file is the master: re-export the PNG after any edit and update this date.*

Editable source: [erd_reporting.drawio](erd_reporting.drawio) (open with draw.io or the VS Code draw.io extension).

## Stored answers (materialized views, refreshed nightly)

| View | Answers | Grain (one row = ) | Built from |
|---|---|---|---|
| `mv_specialty_month` | Q1 | specialty × visit type × admission month | `fact_encounter` |
| `mv_dx_proc_pair` | Q2 | diagnosis code × procedure code | `encounter_diagnosis` ⋈ `encounter_procedure` |
| `mv_readmission_month` | Q3 | specialty × discharge month | `fact_encounter` flags |
| `mv_revenue_month` | Q4 | specialty × billing month | `fact_billing` ⋈ `fact_encounter` |

The view `data_status` (the improvement, `docs/improvement.md`) reads only `refresh_log` and
says whether the stored answers are current and safe to present.

## How this differs from the source

| Source problem | Reporting layer |
|---|---|
| No keys enforced | Every FK declared and indexed; bad rows go to `quarantine` with a reason |
| Department overwritten on move | `dim_provider` keeps one row per department period |
| Diagnosis codes in two formats | One dotted code per condition in `dim_diagnosis` |
| Duplicate bills | One row per real bill in `fact_billing` |
| Readmission computed per request | Flags computed once per refresh, on the visit row |
| Every question scans all history | Each answer is a stored view of a few hundred rows |

Patient names, birth dates and addresses are not copied: no report needs them.
