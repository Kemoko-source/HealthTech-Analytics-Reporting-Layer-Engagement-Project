# ADR-002: Diagnoses and procedures are two link tables, paired only for Q2

**Status:** Accepted · **Date:** 2026-12-03

## Context

A visit has many diagnoses and many procedures, and the clinical system never says which
procedure treated which diagnosis. Q2 ("what conditions and treatments go together?") can
only be answered by pairing every diagnosis with every procedure on the same visit. Done
carelessly, that pairing multiplies everything else attached to the visit: joining bills
through it counts one bill once per pair (topic 8.1, "counting things twice").

Two data problems sit in the same place: diagnosis codes are written in two formats (F-15:
37 codes that are really 20), and the same code is sometimes recorded twice on one visit.

## Decision

- **Two link (bridge) tables keyed on the visit:** `encounter_diagnosis (encounter_id,
  icd10_code, is_primary)` and `encounter_procedure (encounter_id, cpt_code)`. Primary key
  on both columns, so a code appears at most once per visit.
- **Codes are cleaned on the way in:** diagnosis codes trimmed, upper-cased and rewritten in
  the dotted form (`I509` → `I50.9`), checked against `dim_diagnosis`. The original value is
  kept in the source; any code that cannot be mapped goes to `quarantine`.
- **Pairing happens once, in `mv_dx_proc_pair`**, counting **distinct visits** per pair, not
  joined rows. A pair seen on a visit counts once for that visit.
- **No money and no visit counts are ever computed through the pairing.** Revenue joins
  `fact_billing` to `fact_encounter` directly.
- All diagnoses are paired, not only the primary one, because 1,515 visits have several
  primaries and 2,806 have none (F-16).

## Alternatives considered

| Option | Why not |
|---|---|
| Diagnosis and procedure columns on `fact_encounter` (arrays or first-only) | Arrays hide the relationship from ordinary SQL; "first only" silently drops data |
| Store every diagnosis × procedure pair as a fact table | 950k rows at default scale for information the two link tables already hold; every other measure would have to avoid it |
| Primary diagnosis only | Simpler, but the primary flag is unreliable (F-16) and leadership asked about conditions in general |
| Weighting each pair (1 / number of pairs on the visit) | Gives totals that add up to visit counts, but the numbers are hard to explain in a meeting; not needed for "which combinations are common" |

## Consequences

- Each condition is counted once under one code; Q2's ranking is no longer split in two.
- The Q2 answer still carries a caveat: procedures do not fit specialties (F-20), so most
  pairs look like coincidence. The design cannot fix the source's linking.
- **Cost if wrong:** if HealthTech later records which diagnosis justified each procedure, a
  direct `diagnosis–procedure` link replaces the pairing; the two link tables stay.
