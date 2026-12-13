# percona-pg-showdown

[![PostgreSQL](https://img.shields.io/badge/PostgreSQL-18.7-336791?logo=postgresql&logoColor=white)](https://www.postgresql.org/docs/18/)
[![Percona](https://img.shields.io/badge/Percona%20Distribution-PG%2018-0067B1)](https://docs.percona.com/postgresql/18/)
[![Platform](https://img.shields.io/badge/platform-Rocky%20Linux%209-FCC624?logo=linux&logoColor=black)](#the-machine)
[![pgbench](https://img.shields.io/badge/pgbench-23%2C383%20tps-success)](#pgbench)
[![License](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

Percona Distribution for PostgreSQL 18 on a Rocky Linux 9 VM: install, tuning
for the xtrachain workload, a dummy-data test, and the numbers it produced.

Everything here was run on the VM `xbm-db-stress` on 2026-12-13.

## At a glance

| What | Result |
| --- | --- |
| Engine | Percona Server for PostgreSQL 18.7.1 (`psql 18.7`) |
| Box | 4 vCPU, 8 GB RAM, one virtual disk |
| Test data | 2M backups, 6M jobs, 12M events — 2526 MB |
| Load time | about 10 minutes, `VACUUM ANALYZE` included |
| Read only | **23,383 tps** (pgbench, 8 clients) |
| Read/write | 1,820 tps, 4.40 ms average |
| UI read (query 1) | 850 ms cold, **5.7 ms warm** |
| 30-day report (query 6) | 1.24 s |

## Contents

- [The machine](#the-machine)
- [Install](#install)
- [Tuning](#tuning)
- [Dummy data](#dummy-data)
- [Test results](#test-results)
- [pgbench](#pgbench)
- [Troubleshooting](#troubleshooting)
- [What to change for production](#what-to-change-for-production)
- [Files](#files)
- [Sources](#sources)
- [License](#license)

## The machine

| Item | Value |
| --- | --- |
| VM | `xbm-db-stress` (VMware Workstation, NAT) |
| OS | Rocky Linux 9.9 (Blue Onyx) |
| CPU | 4 vCPU |
| RAM | 8 GB (4 GB swap) |
| Disk | 55 GB single virtual disk, `/` |
| SELinux | permissive |
| Installed | `psql (PostgreSQL) 18.7 - Percona Server for PostgreSQL 18.7.1` |
| Data dir | `/var/lib/pgsql/18/data` |
| Service | `postgresql-18` |

The host already ran Percona Server for MySQL 8.4 and XtraBackup 8.0. The
PostgreSQL install does not touch them.

## Install

Follows <https://docs.percona.com/postgresql/18/yum.html>:

```bash
dnf -y install curl
dnf -y install https://repo.percona.com/yum/percona-release-latest.noarch.rpm
percona-release enable ppg-18
dnf -y install percona-postgresql18-server percona-postgresql18-contrib
/usr/pgsql-18/bin/postgresql-18-setup initdb
systemctl enable --now postgresql-18
```

`install/install-percona-pg18.sh` does the same with two changes that this host
needed:

1. `percona-release enable ppg-18` instead of `setup ppg18`. `setup` disables
   every other Percona repo, and this host still needs the MySQL 8.4 repo.
2. `--disablerepo=pdps-84-lts-release-x86_64 --disablerepo=prel-release-noarch
   --disablerepo=telemetry-release-x86_64`. The mirror returned HTTP 499 and
   reset the connection on those repos, and one bad repo aborts the whole dnf
   transaction. The repo files were also switched from `http://` to
   `https://repo.percona.com`, and `/etc/dnf/dnf.conf` got `timeout=300`,
   `minrate=0`, `retries=10`. Without that, dnf gave up on the 2 MB server
   package at about 13 kB/s.

The package does not run `initdb`. `postgresql-18-setup initdb` does it.

## Tuning

`install/tune.sh` copies `config/conf.d/99-tuning.conf` to
`/etc/postgresql-tuning/` and adds `include_dir = '/etc/postgresql-tuning'` to
`postgresql.conf`, so the stock file stays untouched.

The values are sized for **this app**: xtrachain is a small OLTP workload — a
web UI that reads and writes single rows (backup list, job log, restore point),
a scheduler that inserts a few rows every 15 minutes, and bursty backup jobs.
There is no analytics warehouse and no long report. That is why `work_mem` stays
small, `jit` is off, and the parallel settings stay at 2.

Rows marked **(default)** keep the upstream PostgreSQL 18 value. They are listed
because a reader should see them, and because a few of them are the reason the
numbers look the way they do (`synchronous_commit`, the parallel settings).
Every other row is a change from the default.

| Parameter | Value | Default | Why |
| --- | --- | --- | --- |
| `shared_buffers` | 2GB | 128MB | 25% of 8 GB. The rest is left to the OS page cache. |
| `effective_cache_size` | 6GB | 4GB | 75% of RAM, planner hint only, uses no memory. |
| `work_mem` | 16MB | 4MB | 100 sessions × 16 MB = 1.6 GB worst case, fits. |
| `maintenance_work_mem` | 512MB | 64MB | 10% of RAM for VACUUM and index builds. |
| `wal_buffers` | 16MB **(default)** | 16MB via the automatic `-1` | 3% of `shared_buffers` is 16 MB here, so the automatic value is the same. |
| `max_connections` | 100 **(default)** | 100 | One UI plus jobs; 40 real clients is plenty. |
| `io_method` | `worker` **(default)** | `worker` | PG18 async I/O default; `io_uring` needs a liburing build. Restart only. |
| `io_workers` | 4 | 3 | One I/O worker per vCPU. |
| `effective_io_concurrency` | 200 | 16 | Virtual SSD: many outstanding reads are cheap (range 1–1000). |
| `maintenance_io_concurrency` | 100 | 16 | Same idea for VACUUM and index builds. |
| `random_page_cost` | 1.1 | 4.0 | SSD: a random read costs about the same as a sequential one. |
| `default_statistics_target` | 100 **(default)** | 100 | Fine for these indexes and for an even data spread. |
| `min_wal_size` / `max_wal_size` | 1GB / 4GB | 80MB / 1GB | A backup burst does not force a checkpoint every few seconds. |
| `checkpoint_timeout` | 15min | 5min | Fewer, larger checkpoints. |
| `checkpoint_completion_target` | 0.9 **(default)** | 0.9 | Spread the write-back over most of the interval. |
| `wal_compression` | on | off | Less WAL for the same change. |
| `wal_level` | replica **(default)** | replica | Needed for a standby or a consistent base backup. |
| `synchronous_commit` | on **(default)** | on | Kept: a COMMIT ack means the record is on disk. |
| `max_worker_processes` / `max_parallel_workers` | 4 / 4 | 8 / 8 | One per vCPU. |
| `max_parallel_workers_per_gather` | 2 **(default)** | 2 | Leave cores for the UI sessions. |
| `max_parallel_maintenance_workers` | 2 **(default)** | 2 | VACUUM and index builds share the cores. |
| `autovacuum_worker_slots` | 8 | 16 | PG18: slots reserved at startup. Restart only. |
| `autovacuum_max_workers` | 3 **(default)** | 3 | Must not exceed the slots above. |
| `autovacuum_naptime` | 30s | 1min | Faster reaction on a busy table. |
| `autovacuum_vacuum_scale_factor` | 0.05 | 0.2 | The 20% default never fires on a 12M-row table. |
| `autovacuum_vacuum_max_threshold` | 10000000 | 100000000 | PG18 hard cap, so a huge table still gets vacuumed. |
| `autovacuum_vacuum_cost_limit` | 1000 | -1 (= 200) | Let a vacuum worker do more before it sleeps. |
| `autovacuum_vacuum_cost_delay` | 2ms **(default)** | 2ms | Kept; the cost limit above is the lever. |
| `track_io_timing` | on | off | Needed for `pg_stat_io` and honest cost estimates. |
| `shared_preload_libraries` | `pg_stat_statements` | empty | Per-query totals for the app. |
| `pg_stat_statements.max` | 10000 | 5000 | Room for every statement the scheduler runs. |
| `pg_stat_statements.track` | `all` | `top` | Also count statements inside functions. |
| `log_min_duration_statement` | 1000ms | -1 (off) | Catch the slow queries without logging everything. |
| `log_checkpoints` | on | off | See checkpoint frequency against the WAL settings. |
| `log_lock_waits` | on | off | The UI's lock stalls must leave a trace. |
| `log_temp_files` | 0 | -1 (off) | Log every spill, so a small `work_mem` is visible. |
| `log_autovacuum_min_duration` | 0 | 10min | Log every autovacuum run for this test. |
| `log_line_prefix` | `'%m [%p] %q%u@%d '` | `'%m [%p] '` | Adds user and database to each line. |
| `TimeZone` / `log_timezone` | UTC **(default)** | initdb timezone | UTC on this host, so no change. |
| `jit` | off | on | Queries take milliseconds; JIT only adds compile time. |

Check the result:

```bash
runuser -u postgres -- psql -Atc "select name, setting, unit from pg_settings
where name in ('shared_buffers','io_method','io_workers','effective_io_concurrency')"
```

## Dummy data

`sql/schema.sql` is a cut-down xtrachain model: `app_users`, `hosts`, `chains`,
`backups`, `backup_jobs`, `job_events`, with the indexes the UI needs.

`sql/dummy-data.sql` fills it with `generate_series`:

| Table | Rows | Time |
| --- | --- | --- |
| `app_users` | 500 | 21 ms |
| `hosts` | 500 | 12 ms |
| `chains` | 20,000 | 1.2 s |
| `backups` | 2,000,000 | 56 s |
| `backup_jobs` | 6,000,000 | 2 min 25 s |
| `job_events` | 12,000,000 | 6 min 39 s |
| `VACUUM (ANALYZE)` | — | 25 s |

Database size after the load: **2526 MB**. The chains cover the last 60 days,
one every 259 seconds, and each chain has 100 backups.

```bash
runuser -u postgres -- createdb xtra
runuser -u postgres -- psql -d xtra -f sql/schema.sql
runuser -u postgres -- psql -d xtra -f sql/dummy-data.sql
```

## Test results

`sql/test-queries.sql` runs six queries that look like the UI's reads, each with
`EXPLAIN (ANALYZE, BUFFERS)`.

| Query | Time |
| --- | --- |
| 1. Newest backups for one host (30 days, 20 rows) | 850 ms cold, **5.7 ms warm** |
| 2. Failed chains in the last week | 5.9 ms |
| 3. Restore point: nearest backup to a moment | 2.6 ms |
| 4. Error events for one job | 3.0 ms |
| 5. Write path: insert a job and an event | ok |
| 6. Size by engine over 30 days | 1242 ms |

Query 1 is the only one that pays for cold I/O: 2084 of its 2172 buffers were
read from disk the first time, and 822 ms of the 850 ms was I/O wait. The second
run hits the buffer pool and takes 5.7 ms. A repeat cold run took 742 ms.

Query 6 is a 30-day aggregate over 2M backups. The planner uses a parallel
sequential scan (3 workers) and hash joins, which is the right plan for a report
that touches a third of the table.

## pgbench

`bench/run-pgbench.sh`, scale 20 (about 300 MB), 8 clients, 2 threads, 45 s:

| Run | TPS | Average latency |
| --- | --- | --- |
| Read only (`-S`) | 23,383 | 0.342 ms |
| Read/write (TPC-B-like) | 1,820 | 4.396 ms |

The read/write run is limited by `synchronous_commit = on` and by the single
virtual disk: every commit is an fsync. That is the correct setting for this
app. If a bulk load needs more speed, raise it for that session only:

```sql
SET synchronous_commit = off;   -- this session only, not the server
```

## Troubleshooting

**dnf stops with HTTP 499, or crawls at 13 kB/s.** The mirror drops plain HTTP
and throttles long downloads. Switch the repo files to `https://repo.percona.com`
and add `timeout=300`, `minrate=0`, `retries=10` to `/etc/dnf/dnf.conf`. One
broken repo aborts the whole transaction, so disable the repos you do not need
with `--disablerepo=`.

**`systemctl start postgresql-18` fails, or the cluster is missing.** The
Percona package installs the binaries but does not run `initdb`. Run
`/usr/pgsql-18/bin/postgresql-18-setup initdb` first.

**The MySQL repo disappeared.** `percona-release setup ppg18` disables every
other Percona repo. Use `percona-release enable ppg-18` instead.

**`io_method = io_uring` is rejected.** That build has no liburing support.
Keep `worker`.

**Query 1 is slow the first time.** That is cold I/O on a 2M-row table: 822 ms
of the 850 ms is disk wait. The warm run is 5.7 ms. Add RAM or a faster disk
before you add an index.

## What to change for production

- **RAM**: `shared_buffers` = 25% and `effective_cache_size` = 75% of the real
  RAM. Both are set for 8 GB here.
- **Connections**: if the app opens more than about 40 connections, put
  pgbouncer (`percona-pgbouncer`) in front instead of raising
  `max_connections`. Each backend costs memory.
- **Backups**: xtrachain backs up MySQL only. For PostgreSQL use pgBackRest
  (`percona-pgbackrest`), which is part of the same distribution.
- **WAL on its own disk**: on a real server, put `pg_wal` on a separate volume
  from the data files.
- **Huge pages**: with `shared_buffers` at 2 GB or more, set
  `huge_pages = try` and reserve pages in the OS.
- **Watch**: `pg_stat_statements` for the top queries, `pg_stat_io` (new in 18)
  for read and write volume, and `pg_stat_activity` for lock waits. The tuning
  file already logs statements over 1 s and every lock wait.

## Files

```
install/install-percona-pg18.sh   install from the Percona repo
install/tune.sh                   apply the tuning file and restart
config/conf.d/99-tuning.conf      the settings
sql/schema.sql                    tables and indexes
sql/dummy-data.sql                the generator
sql/test-queries.sql              the six test queries
bench/run-pgbench.sh              pgbench runs
results/                          raw output from this VM
```

## Sources

- Install: <https://docs.percona.com/postgresql/18/yum.html>
- Repositories: <https://docs.percona.com/postgresql/18/repo-overview.html>
- Resource settings, `io_method`, `io_workers`:
  <https://www.postgresql.org/docs/18/runtime-config-resource.html>
- Autovacuum, `autovacuum_vacuum_max_threshold`, `autovacuum_worker_slots`:
  <https://www.postgresql.org/docs/18/runtime-config-vacuum.html>
- Release 18 async I/O: <https://www.postgresql.org/docs/18/release-18.html>

## License

MIT — see [LICENSE](LICENSE).

The numbers come from one lab VM with dummy data. Use them as a guide for the
shape of the workload, not as a guarantee for your hardware.

---

Part of a three-engine test on the same VM:
[PostgreSQL](https://github.com/Roaphy/percona-pg-showdown) ·
[MySQL](https://github.com/Roaphy/percona-mysql-showdown) ·
[MongoDB](https://github.com/Roaphy/percona-mongo-showdown)
