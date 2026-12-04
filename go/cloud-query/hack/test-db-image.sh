#!/usr/bin/env bash
# Exercise the published DB sidecar from a separate container on its network.
set -euo pipefail

image=${1:?usage: test-db-image.sh <image>}
name="cloud-query-db-test-$$"

cleanup() {
  local status=$?
  if (( status != 0 )); then docker logs "$name" >&2 || true; fi
  docker rm -f "$name" >/dev/null
  docker network rm "$name" >/dev/null
}
docker network create "$name" >/dev/null
trap cleanup EXIT
docker run -d --name "$name" --network "$name" -e PGPORT=5543 -e POSTGRES_USER=cloudquery \
  -e POSTGRES_DB=inventory -e POSTGRES_PASSWORD=test -e AWS_EC2_METADATA_DISABLED=true "$image" >/dev/null

wait_ready() {
  for ((i=0; i<120; i++)); do
    if docker exec "$name" pg_isready -q -U cloudquery -d inventory; then return; fi
    sleep 1
  done
  return 1
}

psql_remote() {
  docker run --rm -i --network "$name" -e PGPASSWORD="${password:-test}" --entrypoint psql "$image" \
    -h "$name" -p 5543 -U cloudquery -d inventory -XqtA -v ON_ERROR_STOP=1 "$@"
}

wait_ready
extensions=$(psql_remote -c "SELECT string_agg(extname, ',' ORDER BY extname) FROM pg_extension")
[[ "$extensions" == ltree,plpgsql,steampipe_postgres_aws,steampipe_postgres_azure,steampipe_postgres_gcp,steampipe_postgres_vsphere ]]
[[ "$(psql_remote -c 'SHOW server_encoding')" == UTF8 ]]
if password=wrong psql_remote -c 'SELECT 1' >/dev/null 2>&1; then
  echo "Accepted an incorrect password" >&2
  exit 1
fi

tables=$(psql_remote <<'EOSQL'
CREATE SCHEMA smoke;
SET search_path = smoke, extensions;
CREATE SERVER smoke FOREIGN DATA WRAPPER steampipe_postgres_aws OPTIONS (config 'regions = ["us-east-1"]');
IMPORT FOREIGN SCHEMA smoke FROM SERVER smoke INTO smoke;
SELECT count(*) FROM information_schema.foreign_tables WHERE foreign_table_schema = 'smoke';
EOSQL
)
[[ "$tables" -gt 0 ]]

# A second startup against this data directory must leave the live server running.
if docker exec "$name" /usr/local/bin/startup.sh postgres >/dev/null 2>&1; then exit 1; fi
[[ "$(psql_remote -c 'SELECT 1')" == 1 ]]
docker stop -t 30 "$name" >/dev/null
[[ "$(docker inspect -f '{{.State.ExitCode}}' "$name")" == 0 ]]
docker start "$name" >/dev/null
wait_ready
[[ "$(psql_remote -c "SELECT count(*) FROM information_schema.foreign_tables WHERE foreign_table_schema = 'smoke'")" == "$tables" ]]
echo "Verified extensions, TCP authentication, UTF-8, restart and $tables AWS tables"
