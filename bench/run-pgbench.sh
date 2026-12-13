#!/usr/bin/env bash
# pgbench on the tuned cluster: one scale, two runs (read-only, read-write).
# Usage: SCALE=20 CLIENTS=8 TIME=45 ./bench/run-pgbench.sh
set -euo pipefail
PGBIN=/usr/pgsql-18/bin
SCALE=${SCALE:-50}
CLIENTS=${CLIENTS:-8}
THREADS=${THREADS:-2}
TIME=${TIME:-60}
OUT=${OUT:-/tmp/pgbench-results}
mkdir -p "$OUT"

runuser -u postgres -- dropdb --if-exists pgbench
runuser -u postgres -- createdb pgbench
runuser -u postgres -- "$PGBIN/pgbench" -i -s "$SCALE" pgbench
runuser -u postgres -- psql -d pgbench -qAtc 'vacuum analyze'

{
  echo "scale=$SCALE clients=$CLIENTS threads=$THREADS time=${TIME}s"
  echo "== read only =="
  runuser -u postgres -- "$PGBIN/pgbench" -c "$CLIENTS" -j "$THREADS" -T "$TIME" -S pgbench
  echo "== read/write (default TPC-B-like) =="
  runuser -u postgres -- "$PGBIN/pgbench" -c "$CLIENTS" -j "$THREADS" -T "$TIME" pgbench
} 2>&1 | tee "$OUT/summary.txt"
