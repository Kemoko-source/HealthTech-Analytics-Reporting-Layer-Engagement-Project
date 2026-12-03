# Memo: leadership reporting is ready

**To:** Dr. Efua Mensah · **From:** Reporting layer engagement team · **Date:** 3 December 2026

## What you asked for, and what you have

Your four leadership questions now answer **in under a hundredth of a second**. Before,
they took 2 to 13 seconds, and up to 45 seconds at three times today's volume. The reports
no longer touch the clinical system at all, so **analysts can run them during business
hours** with no risk to patient care. The clinical database was not changed in any way; we
checked this after every build.

The figures are updated **every night at 02:00** (about 3 minutes today, about 8 minutes at
three times the volume). Today's visits appear tomorrow.

## What changes in your reports

1. **The readmission rate depends on its definition.** Read literally ("any return within
   30 days"), the rate is about **25%**, and Oncology looks worst (27.8%). That count
   includes planned chemotherapy returns, outpatient follow-ups and transfers. Counting only
   **unplanned hospital or emergency returns after an inpatient stay**, the rate is about
   **10%**, and **General Surgery is highest (12.1%)**, with Oncology among the lowest. The
   definition changes which specialty you would act on. Both rates are in the report. **Please
   confirm the definition against the penalty scheme** before the first official report.
2. **Revenue was overstated.** 420 bills were exact duplicates (872,821 too much in
   charges), and 311 bills belong to no visit (636,178). Both are now set aside, not counted.
3. **"Collected" uses the amount actually paid.** The payment status field does not match
   the amounts, so it is not used.
4. **Departments before July 2025 are estimates.** The source did not record a department
   on 41% of visits; we infer it from the provider. From now on, every provider move is
   recorded.
5. **Diagnosis codes were written several ways** ("I50.9", "I509"). They are now merged, so
   each condition is counted once in the diagnosis–procedure ranking.

## Our recommendations

- **Do not add indexes to the clinical database.** Three of the four questions read every
  visit, so an index would not speed them up, and every index slows the bedside system.
  It is also no longer needed.
- **Do not move to MongoDB.** Your questions combine visits, diagnoses, procedures and bills,
  which is exactly what the current database does well. The slowness came from
  recalculating everything on every request, not from the product.
- **Before each meeting, run the one-line status check.** It says whether last night's
  update worked. If the overnight data looks broken, the update now refuses to publish it
  and keeps the previous figures, marked "STALE".

## What we could not verify

- **Deaths:** 72% of patients marked as deceased have later visits, so deaths are not used
  to adjust the readmission rate.
- **Procedures** appear to be attached to visits almost at random: every specialty
  uses every procedure, and hip replacement is the most common procedure in Obstetrics. The diagnosis–procedure ranking should not be relied on until
  the source system's owners confirm how procedures are linked.
- **Duplicate patients:** about 240 patients appear to be recorded twice, which can hide
  readmissions.
- **The 311 bills with no visit:** test data, deleted visits or another system. Finance
  should decide.

**Decisions we need from you:** the official readmission definition, and who in finance and
clinical records follows up on the bills and procedure links.
