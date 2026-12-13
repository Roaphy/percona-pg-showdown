-- Test queries. They look like the reads the xtrachain UI runs.
-- Run with: psql -d xtra -f sql/test-queries.sql
\timing on
\set ON_ERROR_STOP on

-- 1. Newest backups for one host (UI list page).
EXPLAIN (ANALYZE, BUFFERS)
SELECT b.id, b.taken_at, b.size_bytes, b.status
FROM backups b
JOIN chains c ON c.id = b.chain_id
WHERE c.host_id = 42 AND b.taken_at > now() - interval '30 days'
ORDER BY b.taken_at DESC
LIMIT 20;

-- 2. Failed chains in the last week (dashboard tile).
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*), host_id
FROM chains
WHERE status = 'failed' AND started_at > now() - interval '7 days'
GROUP BY host_id
ORDER BY 1 DESC
LIMIT 10;

-- 3. Restore-point search: nearest backup to a moment in time.
EXPLAIN (ANALYZE, BUFFERS)
SELECT b.id, b.lsn, b.taken_at
FROM backups b
JOIN chains c ON c.id = b.chain_id
WHERE c.id = 7777 AND b.taken_at <= now() - interval '3 days'
ORDER BY b.taken_at DESC
LIMIT 1;

-- 4. Error events for a job (job log panel).
EXPLAIN (ANALYZE, BUFFERS)
SELECT e.at, e.message
FROM job_events e
JOIN backup_jobs j ON j.id = e.job_id
WHERE j.backup_id = 123456 AND e.level = 'error'
ORDER BY e.at;

-- 5. Write path: the scheduler adds a job and two events.
BEGIN;
INSERT INTO backup_jobs (backup_id, step, started_at, duration_ms, exit_code)
VALUES (123456, 'ship', now(), 10, 0) RETURNING id;
INSERT INTO job_events (job_id, at, level, message)
VALUES (currval('backup_jobs_id_seq'), now(), 'info', 'shipped');
COMMIT;

-- 6. Size report by engine over 30 days (the UI runs one query per engine).
EXPLAIN (ANALYZE, BUFFERS)
SELECT h.engine, pg_size_pretty(sum(b.size_bytes)) AS total, count(*) AS backups
FROM backups b
JOIN chains c ON c.id = b.chain_id
JOIN hosts h  ON h.id = c.host_id
WHERE b.taken_at > now() - interval '30 days'
GROUP BY h.engine;
