#!/usr/bin/env bash
# Static checks for the chart: helm lint, helm template validated by kubeconform against the DevboxRunner CRD
# the deployment operator ships, and the helm-unittest suite.
#
# Needs helm (with the helm-unittest plugin), kubeconform and yq (mikefarah v4). KUBE_VERSION picks the
# Kubernetes version to render and validate against.
set -euo pipefail

CHART_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CRD="$CHART_DIR/../../go/deployment-operator/config/crd/bases/deployments.plural.sh_devboxrunners.yaml"
KUBE_VERSION="${KUBE_VERSION:-1.37.0}"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

cd "$CHART_DIR"

# JSON schema for DevboxRunner, from the operator's CRD.
for version in $(yq '.spec.versions[].name' "$CRD"); do
  yq -o json ".spec.versions[] | select(.name == \"$version\") | .schema.openAPIV3Schema" "$CRD" \
    >"$OUT/devboxrunner_${version}.json"
done

status=0
echo "== lint"
helm lint . --quiet --kube-version "$KUBE_VERSION" || status=1

echo "== template + kubeconform"
# The defaults, and a microvm runner with more of the spec set.
helm template default . --kube-version "$KUBE_VERSION" >"$OUT/default.yaml" || status=1
helm template microvm . --kube-version "$KUBE_VERSION" \
  --set spec.workerPool.sandboxClass=microvm --set spec.workerPool.maxInstances=2 \
  --set 'spec.scmConnections={github}' >"$OUT/microvm.yaml" || status=1
kubeconform -strict -summary -kubernetes-version "$KUBE_VERSION" \
  -schema-location "$OUT/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
  "$OUT/default.yaml" "$OUT/microvm.yaml" || status=1

echo "== unittest"
helm unittest . || status=1

exit "$status"
