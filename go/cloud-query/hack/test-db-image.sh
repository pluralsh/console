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

# Import every provider in one session, as cloud-query's admin connection does.
# Each FDW embeds a Go runtime. An FDW that is not linked with -Wl,-Bsymbolic
# shares runtime symbols with the one loaded before it and overwrites OpenSSL's
# thread-local state, after which the backend cannot generate random values.
provider_config() {
  case "$1" in
    aws) echo 'regions = ["us-east-1"]' ;;
    azure) printf '%s\n' 'subscription_id="00000000-0000-0000-0000-000000000000"' \
      'tenant_id="00000000-0000-0000-0000-000000000000"' \
      'client_id="00000000-0000-0000-0000-000000000000"' 'client_secret="smoke"' ;;
    gcp) echo 'project="smoke"' ;;
    vsphere) printf '%s\n' 'vsphere_server="127.0.0.1"' 'user="smoke"' 'password="smoke"' ;;
  esac
}
providers=(aws azure gcp vsphere)
sql='SET client_min_messages = warning;'
args=()
for provider in "${providers[@]}"; do
  args+=(-v "cfg_$provider=$(provider_config "$provider")")
  sql+="
CREATE SCHEMA smoke_$provider;
SET search_path = smoke_$provider, extensions;
CREATE SERVER smoke_$provider FOREIGN DATA WRAPPER steampipe_postgres_$provider OPTIONS (config :'cfg_$provider');
IMPORT FOREIGN SCHEMA smoke_$provider FROM SERVER smoke_$provider INTO smoke_$provider;
SELECT gen_random_uuid() IS NOT NULL AS random_ok \\gset
CREATE USER smoke_$provider WITH PASSWORD 'smoke';"
done
sql+="
SELECT string_agg(foreign_table_schema || '=' || tables, ' ' ORDER BY foreign_table_schema)
FROM (SELECT foreign_table_schema, count(*) AS tables FROM information_schema.foreign_tables GROUP BY 1) t;"
summary=$(psql_remote "${args[@]}" <<<"$sql")
for provider in "${providers[@]}"; do
  [[ " $summary " =~ " smoke_$provider="[1-9] ]]
done
aws_tables=$(psql_remote -c "SELECT count(*) FROM information_schema.foreign_tables WHERE foreign_table_schema = 'smoke_aws'")

# A second startup against this data directory must leave the live server running.
if docker exec "$name" /usr/local/bin/startup.sh postgres >/dev/null 2>&1; then exit 1; fi
[[ "$(psql_remote -c 'SELECT 1')" == 1 ]]
docker stop -t 30 "$name" >/dev/null
[[ "$(docker inspect -f '{{.State.ExitCode}}' "$name")" == 0 ]]
docker start "$name" >/dev/null
wait_ready
[[ "$(psql_remote -c "SELECT count(*) FROM information_schema.foreign_tables WHERE foreign_table_schema = 'smoke_aws'")" == "$aws_tables" ]]
echo "Verified extensions, TCP authentication, UTF-8, restart and four providers in one session: $summary"
