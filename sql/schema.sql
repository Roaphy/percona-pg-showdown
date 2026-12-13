-- Schema used for the dummy-data test: a simplified xtrachain app model.
-- Percona Distribution for PostgreSQL 18, database "xtra".
\set ON_ERROR_STOP on

DROP TABLE IF EXISTS job_events, backup_jobs, backups, chains, hosts, app_users CASCADE;

CREATE TABLE app_users (
    id          bigserial PRIMARY KEY,
    email       text NOT NULL UNIQUE,
    role        text NOT NULL DEFAULT 'viewer',   -- admin | operator | viewer
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE hosts (
    id          bigserial PRIMARY KEY,
    name        text NOT NULL UNIQUE,
    address     inet NOT NULL,
    engine      text NOT NULL,                    -- mysql | postgres
    version     text NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE chains (
    id           bigserial PRIMARY KEY,
    host_id      bigint NOT NULL REFERENCES hosts(id),
    kind         text NOT NULL,                   -- full | incremental
    base_lsn     bigint NOT NULL,
    started_at   timestamptz NOT NULL,
    finished_at  timestamptz,
    size_bytes   bigint NOT NULL,
    status       text NOT NULL                    -- ok | failed | running
);

CREATE TABLE backups (
    id           bigserial PRIMARY KEY,
    chain_id     bigint NOT NULL REFERENCES chains(id),
    lsn          bigint NOT NULL,
    taken_at     timestamptz NOT NULL,
    duration_ms  integer NOT NULL,
    size_bytes   bigint NOT NULL,
    compressed   text NOT NULL,                   -- none | zstd | lz4
    status       text NOT NULL
);

CREATE TABLE backup_jobs (
    id           bigserial PRIMARY KEY,
    backup_id    bigint NOT NULL REFERENCES backups(id),
    step         text NOT NULL,                   -- stream | prepare | verify | ship
    started_at   timestamptz NOT NULL,
    duration_ms  integer NOT NULL,
    exit_code    smallint NOT NULL
);

CREATE TABLE job_events (
    id           bigserial PRIMARY KEY,
    job_id       bigint NOT NULL REFERENCES backup_jobs(id),
    at           timestamptz NOT NULL,
    level        text NOT NULL,                   -- info | warn | error
    message      text NOT NULL
);

CREATE INDEX ON chains (host_id, started_at DESC);
CREATE INDEX ON chains (status, started_at DESC);
CREATE INDEX ON backups (chain_id, taken_at DESC);
CREATE INDEX ON backups (status) WHERE status <> 'ok';
CREATE INDEX ON backup_jobs (backup_id);
CREATE INDEX ON job_events (job_id, at);
CREATE INDEX ON job_events (level) WHERE level = 'error';
