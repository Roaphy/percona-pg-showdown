-- Dummy data: 500 hosts, 20k chains, 2M backups, 6M jobs, 12M events.
-- About 2.5 GB on disk including indexes. Runs in about 10 minutes on 4 vCPU.
-- Usage: psql -d xtra -f dummy-data.sql
\set ON_ERROR_STOP on
\timing on

INSERT INTO app_users (email, role)
SELECT 'user' || i || '@example.com',
       (ARRAY['admin','operator','viewer'])[1 + (i % 3)]
FROM generate_series(1, 500) AS i;

INSERT INTO hosts (name, address, engine, version, created_at)
SELECT 'db-' || i,
       ('10.20.' || (i / 250 + 1) || '.' || (i % 250 + 1))::inet,
       CASE WHEN i % 4 = 0 THEN 'postgres' ELSE 'mysql' END,
       CASE WHEN i % 4 = 0 THEN '18.7.1' ELSE '8.4.13' END,
       now() - (i || ' days')::interval
FROM generate_series(1, 500) AS i;

-- One chain every 259 s: the 20k chains cover the last 60 days for each host.
INSERT INTO chains (host_id, kind, base_lsn, started_at, finished_at, size_bytes, status)
SELECT (1 + (g % 500))::bigint,
       CASE WHEN g % 60 = 0 THEN 'full' ELSE 'incremental' END,
       g * 8192 + 100000,
       ts,
       ts + ((10 + (g % 90)) || ' seconds')::interval,
       (200000 + (g * 7919) % 1800000)::bigint,
       CASE WHEN g % 97 = 0 THEN 'failed' WHEN g % 89 = 0 THEN 'running' ELSE 'ok' END
FROM (
  SELECT g, now() - (g * 259 * interval '1 second') AS ts
  FROM generate_series(1, 20000) AS g
) s;

-- 100 backups per chain.
INSERT INTO backups (chain_id, lsn, taken_at, duration_ms, size_bytes, compressed, status)
SELECT c.id,
       c.base_lsn + b,
       c.started_at + (b * interval '37 seconds'),
       (50 + (b * 13) % 4000)::int,
       (100000 + (b * 104729) % 900000)::bigint,
       (ARRAY['none','zstd','lz4'])[1 + (b % 3)],
       CASE WHEN b % 211 = 0 THEN 'failed' ELSE 'ok' END
FROM chains c, generate_series(1, 100) AS b;

-- Three jobs for each backup.
INSERT INTO backup_jobs (backup_id, step, started_at, duration_ms, exit_code)
SELECT b.id,
       (ARRAY['stream','prepare','verify'])[j],
       b.taken_at + (j * interval '20 seconds'),
       (20 + (b.id % 900))::int,
       CASE WHEN j = 3 AND b.id % 211 = 0 THEN 1 ELSE 0 END
FROM backups b, generate_series(1, 3) AS j;

-- Two events for each job.
INSERT INTO job_events (job_id, at, level, message)
SELECT j.id,
       j.started_at + interval '1 second',
       CASE WHEN e = 2 AND (j.id % 173 = 0) THEN 'error'
            WHEN e = 2 THEN 'info' ELSE 'info' END,
       'step ' || j.step || ' event ' || e
FROM backup_jobs j, generate_series(1, 2) AS e;

VACUUM (ANALYZE) app_users, hosts, chains, backups, backup_jobs, job_events;

SELECT relname                                   AS table,
       pg_size_pretty(pg_total_relation_size(oid)) AS total_size
FROM pg_class c
WHERE relname IN ('app_users','hosts','chains','backups','backup_jobs','job_events')
ORDER BY pg_total_relation_size(oid) DESC;

SELECT count(*) AS backups FROM backups;
SELECT count(*) AS events FROM job_events;
SELECT pg_size_pretty(pg_database_size(current_database())) AS database_size;
