"""Grow the clinical extract by a whole-number factor, keeping its structure and its problems.

Each copy k (1..factor-1) repeats patients, encounters, diagnoses, procedures and billing
with every ID shifted by k * 10,000,000. References shift by the same amount, so orphans
stay orphans, duplicates stay duplicates, and each copy's readmission patterns stay intact.
Blank IDs stay blank. Specialties, departments and providers are not copied: the network
grows in patients and visits, not in staff.

Usage:  python scripts/scale_up.py [factor]      (default 4, roughly 550k encounters)
Output: scaled/x<factor>/data/*.csv, loadable with the unmodified load.sql.
"""
import csv
import shutil
import sys
from pathlib import Path

# The README promises Python 3.9+ with the standard library only; enforce it here.
if sys.version_info < (3, 9):
    sys.exit("scale_up.py needs Python 3.9 or newer.")

# --- Settings -----------------------------------------------------------------
SOURCE = Path(__file__).resolve().parent.parent / "M04_Resources" / "data"
ID_SHIFT = 10_000_000   # larger than any table's ID range, so copies never collide
DEFAULT_FACTOR = 4      # 138k sample encounters x 4 = the brief's "about half a million"

# Which columns get shifted in each copied file: the table's own ID plus the IDs
# it points to in other copied tables. Provider and department IDs are left alone.
SHIFTED_COLUMNS = {
    "patients.csv": ["patient_id"],
    "encounters.csv": ["encounter_id", "patient_id"],
    "diagnoses.csv": ["diagnosis_id", "encounter_id"],
    "procedures.csv": ["procedure_id", "encounter_id"],
    "billing.csv": ["billing_id", "encounter_id"],
}
# Reference tables: copied once, unchanged.
UNCHANGED = ["specialties.csv", "departments.csv", "providers.csv"]


# --- Helpers ------------------------------------------------------------------
def shift(value: str, offset: int) -> str:
    """Add offset to an ID; keep blanks blank (a missing reference stays missing)."""
    return value if value.strip() == "" else str(int(value) + offset)


def scale_file(name: str, columns: list[str], factor: int, out_dir: Path) -> int:
    """Write `factor` copies of one CSV, shifting the given ID columns. Returns rows written."""
    with open(SOURCE / name, newline="", encoding="utf-8") as f:
        reader = csv.DictReader(f)
        header = reader.fieldnames
        rows = list(reader)

    with open(out_dir / name, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=header, lineterminator="\n")
        writer.writeheader()
        for copy in range(factor):          # copy 0 is the original, unshifted
            offset = copy * ID_SHIFT
            for row in rows:
                writer.writerow({**row, **{c: shift(row[c], offset) for c in columns}})
    return len(rows) * factor


# --- Main ---------------------------------------------------------------------
def main() -> None:
    factor = int(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_FACTOR
    if factor < 1:
        sys.exit("factor must be a whole number of at least 1")

    # Output mirrors the bundle layout (…/data/*.csv) so load.sql works unchanged.
    out_dir = SOURCE.parent.parent / "scaled" / f"x{factor}" / "data"
    out_dir.mkdir(parents=True, exist_ok=True)

    for name in UNCHANGED:
        shutil.copyfile(SOURCE / name, out_dir / name)
    for name, columns in SHIFTED_COLUMNS.items():
        print(f"{name:<16} {scale_file(name, columns, factor, out_dir):>10,} rows")
    print(f"written to {out_dir}")


if __name__ == "__main__":
    main()
