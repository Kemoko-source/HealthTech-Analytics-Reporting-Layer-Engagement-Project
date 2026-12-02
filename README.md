# HealthTech Analytics — Reporting Layer

A separate PostgreSQL reporting layer that answers leadership's four monthly questions
quickly, without touching the clinical database. Plan: [PLAN.md](PLAN.md).

## Prerequisites

- Docker Desktop (WSL2 on Windows), with `docker compose`
- Git Bash on Windows, for the `scripts/*.sh` files
- Python 3.9+ (standard library only), for `scripts/scale_up.py`

## Setup

```bash
cp .env.example .env            # then set POSTGRES_PASSWORD
./scripts/load.sh               # starts PostgreSQL 16 and loads the sample extract
```

`load.sql` ends by printing the row count of each of the eight tables.

## Server

PostgreSQL 16.15 with 1 CPU, 1 GB of memory and `shared_buffers=128MB`; everything else
is default. These limits are deliberate. Changing any of them needs an ADR.

## Scaled data

```bash
python scripts/scale_up.py 4    # default factor, about 550k encounters -> scaled/x4/
python scripts/scale_up.py 12   # 3x the default factor             -> scaled/x12/
./scripts/load.sh 4             # reload the clinical schema with the scaled data
```

Scaling copies patients and their visits, diagnoses, procedures and bills with shifted IDs,
so every data problem in the sample is repeated at scale. Providers, departments and
specialties are not copied. `scaled/` is git-ignored.

## Measuring a query

```bash
./scripts/measure.sh baseline/q1_specialty_volume.sql      # 1 cold run + 5 warm runs
```

The script prints the cold time, the warm median and every warm run. Record each result in
`docs/timings.md`. "Cold" means right after a database restart; the Docker VM's file cache
can survive the restart, so the cold time is a lower bound.

## Layout

| Path | Contents |
|---|---|
| `M04_Resources/` | Provided schema, load script and CSVs. Never edited. |
| `scripts/` | Load, scale and measure |
| `baseline/` | The four questions against the clinical schema as it is |
| `diagnosis/` | Read-only data checks |
| `sql/` | The reporting layer, applied in order |
| `docs/` | Findings, ADRs, timings, memos |
| `evidence/` | Raw query plans and timing output |

Open a psql shell with `docker compose exec db psql`.
