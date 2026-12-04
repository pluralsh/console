#!/usr/bin/env bash
#
# Entrypoint for the cloud-query-db image.
#
# The database is initialized against a temporary server that only listens on
# a private Unix socket. Once roles, the database and all extensions exist, the
# temporary server is stopped and the real server is exec'd in the foreground.
# This means:
#   * clients (and pg_isready-based probes) can only connect after the
#     extensions are ready, and
#   * postgres runs as PID 1 and receives SIGTERM/SIGINT for clean shutdown.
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
    local has_ipv4_rule=false
    local has_ipv6_rule=false

    # Allow container-to-container TCP connections.
    while IFS= read -r line; do
        # shellcheck disable=SC2086
        set -- $line
        if [ "$#" -lt 5 ]; then
            continue
        fi
        if [ "$1" = "host" ] && [ "$2" = "all" ] && [ "$3" = "all" ] && [ "$4" = "0.0.0.0/0" ] && [ "$5" = "scram-sha-256" ]; then
            has_ipv4_rule=true
        fi
        if [ "$1" = "host" ] && [ "$2" = "all" ] && [ "$3" = "all" ] && [ "$4" = "::/0" ] && [ "$5" = "scram-sha-256" ]; then
            has_ipv6_rule=true
        fi
    done < "$pg_hba"

    if [ "$has_ipv4_rule" = false ]; then
        echo "host all all 0.0.0.0/0 scram-sha-256" >> "$pg_hba"
    fi
    if [ "$has_ipv6_rule" = false ]; then
        echo "host all all ::/0 scram-sha-256" >> "$pg_hba"
    fi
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

# Start a temporary server reachable only through a private socket directory.
INIT_SOCKET_DIR="$(mktemp -d)"
export PGHOST="$INIT_SOCKET_DIR"
unset PGPORT PGDATABASE

stop_init_server() {
    pg_ctl -D "$PGDATA" -m fast -w stop >/dev/null 2>&1 || true
    rm -rf "$INIT_SOCKET_DIR"
}
trap 'echo "ENTRYPOINT: initialization failed" >&2; stop_init_server' ERR

echo "ENTRYPOINT: Starting temporary server for initialization..."
pg_ctl -D "$PGDATA" -w -t "${POSTGRES_INIT_TIMEOUT:-120}" start \
    -o "-c listen_addresses='' -c unix_socket_directories='$INIT_SOCKET_DIR'"

if [ -n "$POSTGRES_PASSWORD" ]; then
    psql_init \
      --set=postgres_user="$POSTGRES_USER" \
      --set=postgres_password="$POSTGRES_PASSWORD" \
      --dbname postgres <<-'EOSQL'
      SELECT format('ALTER USER %I WITH PASSWORD %L', :'postgres_user', :'postgres_password') \gexec
EOSQL
fi

# Create database if it doesn't exist (connect to postgres to avoid PGDATABASE override)
DB_EXISTS=$(
    psql_init --set=postgres_db="$POSTGRES_DB" --dbname postgres -tA <<-'EOSQL'
      SELECT 1 FROM pg_database WHERE datname = :'postgres_db';
EOSQL
)
if [ "$DB_EXISTS" != "1" ]; then
    createdb --username "$POSTGRES_USER" "$POSTGRES_DB"
    echo "Database '$POSTGRES_DB' created successfully."
else
    echo "Database '$POSTGRES_DB' already exists."
fi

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
echo "Extensions created successfully."

trap - ERR
echo "ENTRYPOINT: Stopping temporary server..."
pg_ctl -D "$PGDATA" -m fast -w stop
rm -rf "$INIT_SOCKET_DIR"
unset PGHOST

echo "ENTRYPOINT: Initialization complete, starting PostgreSQL."
exec "$@"
