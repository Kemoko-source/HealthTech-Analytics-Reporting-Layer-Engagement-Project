# ERD: the clinical system as it is

Source: `M04_Resources/schema.sql`, schema `clinical`. Primary keys only; **no foreign keys
and no other indexes exist**. Every relationship below is implied by column names and
confirmed (or contradicted) by the checks in `diagnosis/diagnosis_checks.sql`. Dashed lines
mean "implied, not enforced".

![Source ERD](erd_source.png)

*PNG last exported from [erd_source.drawio](erd_source.drawio) on 2026-12-03. The .drawio file is the master: re-export the PNG after any edit and update this date.*

Editable source: [erd_source.drawio](erd_source.drawio) (open with draw.io or the VS Code draw.io extension).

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
