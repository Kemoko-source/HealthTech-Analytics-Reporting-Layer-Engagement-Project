# ADR-005: Readmission means an unplanned return to hospital within 30 days of an inpatient discharge

**Status:** Accepted, to be confirmed against the penalty scheme by Dr. Mensah · **Date:** 2026-12-03

## Context

The brief defines a readmission as "a discharge followed by a new encounter for the same
patient within 30 days" and asks whether that definition has holes. Applied literally, every
specialty scores 24–28%, and two thirds of the "readmissions" are outpatient follow-up
appointments (`docs/data_findings.md` §3). A readmission penalty starts next fiscal year, so
the rate has to measure avoidable returns, not routine care.

## Decision

A visit is an **index discharge** when all hold:
- visit type is `inpatient`;
- it has a discharge date on or after its admission date (excludes F-07, F-08);
- disposition is not `transferred` or `planned_readmission`;
- the discharge is at least 30 days before the end of the loaded data (its window is over).

It is **readmitted** when the same patient has another visit that:
- is `inpatient` or `emergency`;
- is admitted **1 to 30 days** after the index discharge (same-day returns are treated as
  transfers or continuations of care);
- did not arrive as a `transfer`.

The readmission is **charged to the specialty that discharged the patient**: that is where
the discharge decision was made.

Deaths are **not** used as an exclusion, because the `expired` marker is unreliable: 72% of
patients marked as died have later visits (F-06). This is a stated caveat.

The brief's literal definition is stored beside it (`is_readmitted_30d_literal`) so the
difference can be shown, not argued.

## Alternatives considered

| Option | Why not |
|---|---|
| The brief's definition, literally | Counts follow-ups, clinic visits and transfers; every specialty looks the same |
| Count from admission date instead of discharge | Long stays would use up the window inside the hospital |
| Charge to the readmitting specialty | Blames the department that received the patient, not the one whose discharge failed |
| Also exclude deaths | Correct in principle, but on this data it would exclude the wrong patients |
| Include same-day returns | Most are transfers between units; would inflate surgical and emergency rates |

## Consequences

- A lower rate that differs between specialties, so it can point at where to act.
- The last 30 days of data never show readmissions until their window closes; recent months
  are marked provisional.
- Readmissions split across duplicate patient records (F-22) are still missed.
- **Cost if wrong:** the penalty scheme will have its own official definition. The rules
  live in one place (the refresh step that sets the flags), so changing them is one edit
  followed by a refresh; confirm against the scheme before the first penalty report.
