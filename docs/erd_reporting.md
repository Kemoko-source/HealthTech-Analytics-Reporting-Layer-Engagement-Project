# ERD: the reporting layer

Schema `reporting`, in the same database as `clinical`, which it only reads
([ADR-006](adr/ADR-006-reporting-schema-location.md)). Rebuilt nightly from `clinical`
([ADR-003](adr/ADR-003-precomputed-answers-and-refresh.md)), except `dim_provider`, which
keeps its history across refreshes ([ADR-004](adr/ADR-004-provider-department-history.md)).

**Grain of the central table:** one row of `fact_encounter` = one patient visit (one clinical
encounter) as recorded in the clinical system ([ADR-001](adr/ADR-001-grain-fact-encounter.md)).

```mermaid
erDiagram
    dim_specialty {
        integer specialty_id PK
        text    specialty_name
    }
    dim_department {
        integer department_id PK
        text    department_name
        integer hospital_id
        text    hospital_name
    }
    dim_provider {
        integer provider_key PK "one row per provider per department period"
        integer provider_id "clinical ID; -1 = unknown"
        text    full_name
        integer specialty_id FK
        integer department_id FK
        date    valid_from
        date    valid_to "9999-12-31 while current"
        boolean is_current
        text    history_source "observed | assumed | tracked"
    }
    dim_diagnosis {
        text icd10_code PK "normalised, dotted form"
        text description
    }
    dim_procedure {
        text cpt_code PK
        text description
    }
    fact_encounter {
        integer encounter_id PK
        integer patient_id "kept, not a dimension: no patient report needed"
        integer provider_key FK "version valid on admission_date"
        integer specialty_id FK "the visit's own specialty"
        integer department_id FK "recorded, else from provider history"
        text    department_source "recorded | provider_history"
        text    visit_type
        date    admission_date
        date    discharge_date
        date    admission_month
        integer length_of_stay_days
        text    admission_source
        text    discharge_disposition
        boolean is_readmission_index "ADR-005 rules"
        boolean is_readmitted_30d "ADR-005 rules"
        boolean is_readmitted_30d_literal "brief's wording, for comparison"
    }
    encounter_diagnosis {
        integer encounter_id PK, FK
        text    icd10_code PK, FK
        boolean is_primary
    }
    encounter_procedure {
        integer encounter_id PK, FK
        text    cpt_code PK, FK
    }
    fact_billing {
        integer billing_id PK
        integer encounter_id FK
        date    billed_month
        numeric charge_amount
        numeric paid_amount
        text    payer_type
        text    payment_status "kept but not trusted (F-03)"
    }
    quarantine {
        bigint  quarantine_id PK
        integer refresh_id FK
        text    source_table
        integer source_id
        text    reason
        jsonb   row_data
    }
    refresh_log {
        integer     refresh_id PK
        timestamptz started_at
        timestamptz finished_at
        text        status "running | succeeded | failed"
        jsonb       row_counts
        text        error
    }

    dim_specialty  ||--o{ dim_provider        : ""
    dim_department ||--o{ dim_provider        : ""
    dim_provider   ||--o{ fact_encounter      : "version at admission"
    dim_specialty  ||--o{ fact_encounter      : ""
    dim_department |o--o{ fact_encounter      : ""
    fact_encounter ||--o{ encounter_diagnosis : ""
    dim_diagnosis  ||--o{ encounter_diagnosis : ""
    fact_encounter ||--o{ encounter_procedure : ""
    dim_procedure  ||--o{ encounter_procedure : ""
    fact_encounter ||--o{ fact_billing        : ""
    refresh_log    ||--o{ quarantine          : ""
```

## Stored answers (materialized views, refreshed nightly)

| View | Answers | Grain (one row = ) | Built from |
|---|---|---|---|
| `mv_specialty_month` | Q1 | specialty × visit type × admission month | `fact_encounter` |
| `mv_dx_proc_pair` | Q2 | diagnosis code × procedure code | `encounter_diagnosis` ⋈ `encounter_procedure` |
| `mv_readmission_month` | Q3 | specialty × discharge month | `fact_encounter` flags |
| `mv_revenue_month` | Q4 | specialty × billing month | `fact_billing` ⋈ `fact_encounter` |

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
