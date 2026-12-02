# ERD: the clinical system as it is

Source: `M04_Resources/schema.sql`, schema `clinical`. Primary keys only; **no foreign keys
and no other indexes exist**. Every relationship below is implied by column names and
confirmed (or contradicted) by the checks in `diagnosis/diagnosis_checks.sql`. Dashed lines
mean "implied, not enforced".

```mermaid
erDiagram
    specialties {
        integer specialty_id PK
        text    specialty_name
    }
    departments {
        integer department_id PK
        text    department_name
        integer hospital_id "no hospitals table"
        text    hospital_name "repeated per department"
    }
    providers {
        integer provider_id PK
        text    full_name
        integer specialty_id "no FK"
        integer department_id "CURRENT department only"
        text    npi
        boolean active
        date    hired_at
    }
    patients {
        integer patient_id PK
        text    first_name
        text    last_name
        date    date_of_birth
        text    sex "free text, 10 codings (F-21)"
        text    city
        text    region
        date    registered_at
    }
    encounters {
        integer encounter_id PK
        integer patient_id "no FK; 95 unknown (F-09)"
        integer provider_id "no FK; 218 unknown IDs (F-09)"
        integer department_id "empty before 2025-07-01 (F-11)"
        text    visit_type "outpatient | emergency | inpatient"
        date    admission_date
        date    discharge_date "empty if never closed (F-08)"
        text    admission_source
        text    discharge_disposition "expired unreliable (F-06)"
        integer specialty_id "copy written by front end (F-10)"
    }
    diagnoses {
        integer diagnosis_id PK
        integer encounter_id "no FK"
        text    icd10_code "two formats (F-15)"
        text    icd10_description
        boolean is_primary "0-3 per encounter (F-16)"
        date    diagnosed_at
    }
    procedures {
        integer procedure_id PK
        integer encounter_id "no FK"
        text    cpt_code
        text    cpt_description
        date    performed_at
        integer provider_id "no FK"
    }
    billing {
        integer billing_id PK
        integer encounter_id "no FK; 311 orphans (F-02)"
        numeric charge_amount
        text    payer_type
        date    billed_at
        numeric paid_amount
        text    payment_status "unrelated to amounts (F-03)"
    }

    specialties ||..o{ providers   : "specialty of"
    departments ||..o{ providers   : "current department of"
    patients    ||..o{ encounters  : "has"
    providers   ||..o{ encounters  : "sees"
    departments |o..o{ encounters  : "where (from 2025-07)"
    specialties ||..o{ encounters  : "copied onto"
    encounters  ||..o{ diagnoses   : "has"
    encounters  ||..o{ procedures  : "has"
    providers   ||..o{ procedures  : "performs"
    encounters  ||..o{ billing     : "billed as"
```

## What the diagram shows about the reporting problem

- **Diagnoses and procedures are both children of an encounter**, with no link between them.
  "Which diagnosis goes with which procedure" (Q2) can only be answered by pairing every
  diagnosis with every procedure on the same encounter: a many-to-many through the encounter.
- **Specialty is stored twice** (on the provider and copied onto the encounter), and the
  two disagree on 1,397 visits (F-10).
- **Department history does not exist.** `providers.department_id` is overwritten when a
  provider moves; `encounters.department_id` only starts on 2025-07-01.
- **Nothing is enforced.** Orphan bills, unknown providers and unknown patients all load
  without complaint.
- The design is normalised for recording care one transaction at a time; every leadership
  question needs several of these tables joined and all history scanned.
