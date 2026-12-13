#!/usr/bin/env bash
# Apply config/conf.d/99-tuning.conf to PostgreSQL 18 and restart.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PGDATA=/var/lib/pgsql/18/data
CONFDIR=/etc/postgresql-tuning

install -d -o postgres -g postgres -m 0755 "$CONFDIR"
install -o postgres -g postgres -m 0644 "$HERE/../config/conf.d/99-tuning.conf" "$CONFDIR/99-tuning.conf"

if ! grep -q "^include_dir = '/etc/postgresql-tuning'" "$PGDATA/postgresql.conf"; then
  printf "\n# tuning from percona-pg-showdown\ninclude_dir = '/etc/postgresql-tuning'\n" >> "$PGDATA/postgresql.conf"
fi

systemctl restart postgresql-18
runuser -u postgres -- psql -Atc "select name || ' = ' || setting || coalesce(' ' || unit, '') from pg_settings
  where name in ('server_version','shared_buffers','work_mem','effective_cache_size','maintenance_work_mem',
                 'max_connections','random_page_cost','effective_io_concurrency','maintenance_io_concurrency',
                 'io_method','io_workers','max_wal_size','checkpoint_timeout','autovacuum_naptime',
                 'autovacuum_vacuum_max_threshold','jit','wal_compression')
  order by name"
