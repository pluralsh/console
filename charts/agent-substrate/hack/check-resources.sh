#!/usr/bin/env bash
# Fails when a workload the chart renders has a container without CPU and memory requests.
#
#   check-resources.sh rendered.yaml [more.yaml ...]
#
# Covers every Deployment, DaemonSet, StatefulSet, Job and CronJob container (init containers too) and the CNPG
# Postgres Cluster, in the output of `helm template`. The control plane runs on shared nodes, and a container with no
# requests is scheduled as if it needed nothing and is the first thing evicted: starved of CPU, the API server and
# Postgres fail their health checks and instance starts stall. So a new container gets default requests in values.yaml
# (and a `resources` value in its template to carry them) before it ships; there's no allow-list.
set -euo pipefail

[ "$#" -gt 0 ] || { echo "usage: $0 rendered.yaml [more.yaml ...]" >&2; exit 2; }

# Each offender prints as "<Kind>/<name> <container>". The filter avoids `if`/`elif`, which older yq releases (the
# runner's, not ours to pin) can't parse, and `+` on arrays, which drops operands there: every source of containers (a
# pod template's, a CronJob's, the Cluster's single one) is its own stream, and `//` and `select` stand in for the
# conditionals.
FILTER='
  select(.kind == "Deployment" or .kind == "DaemonSet" or .kind == "StatefulSet" or .kind == "Job" or .kind == "CronJob" or .kind == "Cluster") |
  (.kind + "/" + .metadata.name) as $object |
  (
    (.spec.template.spec.initContainers // [])[],
    (.spec.template.spec.containers // [])[],
    (.spec.jobTemplate.spec.template.spec.initContainers // [])[],
    (.spec.jobTemplate.spec.template.spec.containers // [])[],
    (select(.kind == "Cluster") | {"name": "postgres", "resources": .spec.resources})
  ) |
  select((.resources.requests.cpu // "") == "" or (.resources.requests.memory // "") == "") |
  $object + " " + .name
'

status=0
for file in "$@"; do
  offenders="$(yq -N -r "$FILTER" "$file")"
  if [ -n "$offenders" ]; then
    while IFS= read -r line; do
      echo "FAIL: $(basename "$file"): $line has no CPU and memory requests"
    done <<<"$offenders"
    status=1
  fi
done

if [ "$status" != 0 ]; then
  echo "Give each container default requests in values.yaml, wired to its template as a \`resources\` value."
fi
exit "$status"
