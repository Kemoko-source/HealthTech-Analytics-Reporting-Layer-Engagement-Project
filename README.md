# HealthTech Analytics — Reporting Layer

A separate PostgreSQL reporting layer that answers leadership's four monthly questions
in milliseconds, without touching the clinical database. Start with the memo to Dr. Mensah:
[docs/client_memo.md](docs/client_memo.md).

## Prerequisites

- Docker Desktop (WSL2 on Windows), with `docker compose`
- Git Bash on Windows, for the `scripts/*.sh` files
- Python 3.9+ (standard library only), for `scripts/scale_up.py`

## Quick start (from a fresh clone)

```bash
cp .env.example .env            # then set POSTGRES_PASSWORD to a password of your own
./scripts/rebuild.sh            # load the sample, build the reporting layer, first refresh
./tests/refresh_tests.sh        # 24 checks; ends with "All tests passed."
```

`rebuild.sh` starts PostgreSQL, loads the provided extract, applies the `sql/` files in order
(`01_schema_and_roles.sql`, `02_tables.sql`, `03_answers.sql`, `04_refresh.sql`,
`05_data_status.sql`), runs the first refresh, and fails if anything in the `clinical` schema
changed. It takes about a minute on the sample. It erases provider history, so it refuses to
run if tracked provider moves exist, unless you start it with `FORCE=1 ./scripts/rebuild.sh`.

## Using the reports

```bash
docker compose exec -T db psql -f /workspace/reports/q0_data_status.sql      # check first: OK / STALE / ...
docker compose exec -T db psql -f /workspace/reports/q1_specialty_volume.sql
docker compose exec -T db psql -f /workspace/reports/q2_dx_proc_pairs.sql
docker compose exec -T db psql -f /workspace/reports/q3_readmissions.sql
docker compose exec -T db psql -f /workspace/reports/q4_revenue.sql
```

In Git Bash, run `export MSYS_NO_PATHCONV=1` first, or it rewrites `/workspace/...` into a
Windows path. The scripts already set this themselves.

Analysts should connect with a login that is a member of `reporting_reader`. It can read
the `reporting` schema only.

## Nightly refresh

```bash
./scripts/refresh.sh            # exits 1 unless the refresh succeeded
```

Schedule it at 02:00, e.g. with cron: `0 2 * * * /path/to/project/scripts/refresh.sh`.
The script moves to the project root itself, so cron can start it from any folder.
Every run is recorded in `reporting.refresh_log`, and rejected rows go to
`reporting.quarantine` with the reason. If the new load looks broken (visits or bills down
more than 5%, more than 2% of rows rejected), the refresh refuses to publish and keeps the
previous answers. See [docs/improvement.md](docs/improvement.md).

## Server

PostgreSQL 16.15 with 1 CPU, 1 GB of memory and `shared_buffers=128MB`; everything else
is default. These limits are deliberate. Changing any of them needs an ADR.

## Scaled data and measuring

```bash
python scripts/scale_up.py 4    # default scale, about 550k visits   -> scaled/x4/
python scripts/scale_up.py 12   # 3x the default scale              -> scaled/x12/
./scripts/rebuild.sh 4          # rebuild everything on scaled data
./scripts/measure.sh reports/q1_specialty_volume.sql     # 1 cold run + 5 warm runs
```

Scaling copies patients and their visits, diagnoses, procedures and bills with shifted IDs,
so every data problem in the sample is repeated at scale. Providers, departments and
specialties are not copied. `scaled/` is git-ignored. "Cold" means right after a database
restart; the Docker VM's file cache can survive the restart, so the cold time is a lower
bound. Results: [docs/timings.md](docs/timings.md).

## Layout

| Path | Contents |
|---|---|
| `M04_Resources/` | Provided schema, load script and CSVs. Never edited. |
| `scripts/` | Load, scale, rebuild, refresh and measure |
| `baseline/` | The four questions against the clinical schema as it is |
| `diagnosis/` | Read-only data checks (F-01 to F-26) |
| `sql/` | The reporting layer, applied in order: `01_schema_and_roles`, `02_tables`, `03_answers`, `04_refresh`, `05_data_status` |
| `reports/` | The questions against the reporting layer, plus the status check |
| `tests/` | Refresh tests: repeatable, reconciles with clinical, failure-safe, no overlap, quality gate, provider moves |
| `docs/` | Findings, ERDs, ADRs, timings, NoSQL memo, improvement, client memo |
| `evidence/` | Raw query plans, timings, row counts and rebuild output |

## Documents

| Document | What it answers |
|---|---|
| [docs/data_findings.md](docs/data_findings.md) | Baseline timings, ranked data problems, readmission holes, provider history |
| [docs/erd_source.md](docs/erd_source.md), [docs/erd_reporting.md](docs/erd_reporting.md) | The clinical schema as found, and the reporting design |
| [docs/adr/](docs/adr/) | Six design decisions, with the alternatives and their costs |
| [docs/timings.md](docs/timings.md) | Before and after, at default scale and 3× |
| [docs/nosql_memo.md](docs/nosql_memo.md) | Which workloads would suit MongoDB or a key-value store, and why the rest stays relational |
| [docs/improvement.md](docs/improvement.md) | The quality gate and status check |
| [docs/client_memo.md](docs/client_memo.md) | One-page memo to Dr. Mensah |

Open a psql shell with `docker compose exec db psql`.
