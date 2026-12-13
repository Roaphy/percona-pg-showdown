#!/usr/bin/env bash
# Install Percona Distribution for PostgreSQL 18 on RHEL 9 / Rocky Linux 9.
# Steps follow https://docs.percona.com/postgresql/18/yum.html
set -euo pipefail

# 1. Dependencies (curl is used by Percona telemetry)
dnf -y install curl

# 2. Repository. "enable ppg-18" instead of "setup ppg18" keeps the MySQL
#    Percona repos that already exist on this host enabled.
if ! rpm -q percona-release >/dev/null 2>&1; then
  dnf -y install https://repo.percona.com/yum/percona-release-latest.noarch.rpm
fi
percona-release enable ppg-18

# 3. Server + contrib
#    --disablerepo: the MySQL 8.4 repo on this host returns 499 from the mirror
#    and would abort the whole transaction. It is not needed for PostgreSQL.
dnf -y --disablerepo=pdps-84-lts-release-x86_64 \
  install percona-postgresql18-server percona-postgresql18-contrib

# 4. initdb (the package does not do it for you) and start
if [ ! -f /var/lib/pgsql/18/data/PG_VERSION ]; then
  /usr/pgsql-18/bin/postgresql-18-setup initdb
fi
systemctl enable --now postgresql-18

psql --version
systemctl is-active postgresql-18
