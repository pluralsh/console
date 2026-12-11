#!/usr/bin/env bash
set -euo pipefail

# Allow running other commands (e.g. `psql --version`) without initialization.
if [ "${1:-postgres}" != "postgres" ]; then
    exec "$@"
fi
if [ "$#" -eq 0 ]; then
    set -- postgres
fi

# Set default values if not provided
POSTGRES_USER=${POSTGRES_USER:-postgres}
POSTGRES_DB=${POSTGRES_DB:-postgres}
POSTGRES_PASSWORD=${POSTGRES_PASSWORD:-}
: "${PGDATA:?PGDATA must be set}"

configure_pg_hba() {
    local pg_hba="${PGDATA}/pg_hba.conf"
    local network
    for network in '0.0.0.0/0' '::/0'; do
        if ! awk -v net="$network" '$1=="host" && $2=="all" && $3=="all" && $4==net && $5=="scram-sha-256" {found=1} END {exit !found}' "$pg_hba"; then
            echo "host all all $network scram-sha-256" >> "$pg_hba"
        fi
    done
}

psql_init() {
    psql -v ON_ERROR_STOP=1 --no-psqlrc --username "$POSTGRES_USER" "$@"
}

# Initialize database if not already done
if [ ! -s "${PGDATA}/PG_VERSION" ]; then
    echo "ENTRYPOINT: Initializing database..."
    initdb --username="$POSTGRES_USER"
fi
configure_pg_hba

# A private socket keeps both TCP clients and readiness probes out until setup finishes.
initialize_database() (
    export PGHOST PGPORT=5432
    PGHOST=$(mktemp -d)
    trap 'rmdir "$PGHOST"' EXIT
    pg_ctl -D "$PGDATA" -w start -o "-p 5432 -c listen_addresses='' -c unix_socket_directories='$PGHOST'"
    trap 'pg_ctl -D "$PGDATA" -m fast -w stop && rmdir "$PGHOST"' EXIT

    if [ -n "$POSTGRES_PASSWORD" ]; then
        psql_init \
          --set=postgres_user="$POSTGRES_USER" \
          --set=postgres_password="$POSTGRES_PASSWORD" \
          --dbname postgres <<-'EOSQL'
      SELECT format('ALTER USER %I WITH PASSWORD %L', :'postgres_user', :'postgres_password') \gexec
EOSQL
    fi

    psql_init --set=postgres_db="$POSTGRES_DB" --dbname postgres <<'EOSQL'
SELECT format('CREATE DATABASE %I', :'postgres_db')
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'postgres_db') \gexec
EOSQL

    # Each Steampipe FDW embeds a Go runtime. Loading three or more of these shared
    # libraries in one PostgreSQL backend can cause symbol collisions, so create
    # them through separate psql connections.
    for extension in \
        steampipe_postgres_aws \
        steampipe_postgres_azure \
        steampipe_postgres_gcp \
        steampipe_postgres_vsphere
    do
        psql_init --dbname "$POSTGRES_DB" -c "CREATE EXTENSION IF NOT EXISTS ${extension};"
    done

    psql_init --dbname "$POSTGRES_DB" <<-EOSQL
  CREATE SCHEMA IF NOT EXISTS extensions;
  CREATE EXTENSION IF NOT EXISTS ltree WITH SCHEMA extensions;
EOSQL
    pg_ctl -D "$PGDATA" -m fast -w stop
    trap - EXIT
    rmdir "$PGHOST"
)

initialize_database
exec "$@"
