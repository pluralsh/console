#!/usr/bin/env bash
# Builds and tests the devbox images.
#
#   ./test.sh [step...]     steps: versions lint minimal gateway runtime fat fat-check example agy all
#                           (default: versions lint minimal gateway runtime fat-check)
#
# Environment:
#   DAEMON_SOURCE   build | stub   (default: build if cmd/devbox-daemon exists, else stub)
#   GATEWAY_SOURCE  build | stub   (default: build if cmd/devbox-gateway exists, else stub)
#   TAG             tag for the test images (default: test)
#   PLATFORM        e.g. linux/amd64 (default: the Docker host's platform)
#   BUILDER         buildx builder for the minimal and gateway builds (loaded with
#                   --load), so their cache can be dropped with the builder. fat and
#                   example build FROM a local image and always use the default builder.
#   KEEP_IMAGES=1   keep the built images instead of removing them at exit
#   MINIMAL_IMAGE, FAT_IMAGE, GATEWAY_IMAGE, RUNTIME_IMAGE
#                   test these published images (pulled if missing) instead of
#                   building them; CD sets them to the digests it pushed
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
go_dir="$(cd "${here}/../../.." && pwd)"
operator_dir="${go_dir}/deployment-operator"
rel="deployment-operator/dockerfiles/devbox"

TAG="${TAG:-test}"
KEEP_IMAGES="${KEEP_IMAGES:-0}"
CST_VERSION="${CST_VERSION:-1.22.1}"
HADOLINT_IMAGE="${HADOLINT_IMAGE:-hadolint/hadolint:v2.14.0}"

minimal_image="${MINIMAL_IMAGE:-devbox-minimal:${TAG}}"
fat_image="${FAT_IMAGE:-devbox-fat:${TAG}}"
gateway_image="${GATEWAY_IMAGE:-devbox-gateway:${TAG}}"
runtime_image="${RUNTIME_IMAGE:-devbox-runtime-core:${TAG}}"
example_image="devbox-example:${TAG}"
built=()

default_source() {
  if compgen -G "${operator_dir}/cmd/$1/*.go" >/dev/null; then echo build; else echo stub; fi
}
DAEMON_SOURCE="${DAEMON_SOURCE:-$(default_source devbox-daemon)}"
GATEWAY_SOURCE="${GATEWAY_SOURCE:-$(default_source devbox-gateway)}"

platform_args=()
[ -n "${PLATFORM:-}" ] && platform_args=(--platform "${PLATFORM}")

log() { printf '\n==> %s\n' "$*"; }

cleanup() {
  local rc=$?
  if [ "${KEEP_IMAGES}" != "1" ] && [ "${#built[@]}" -gt 0 ]; then
    log "Removing test images: ${built[*]}"
    docker image rm -f "${built[@]}" >/dev/null 2>&1 || true
  fi
  exit "${rc}"
}
trap cleanup EXIT

build() {
  local image="$1" dockerfile="$2"; shift 2
  log "Building ${image} (${dockerfile})"
  DOCKER_BUILDKIT=1 docker build ${platform_args[@]+"${platform_args[@]}"} \
    -f "${here}/${dockerfile}" -t "${image}" "$@" "${go_dir}"
  built+=("${image}")
}

# Self-contained images can use a dedicated builder.
build_isolated() {
  if [ -z "${BUILDER:-}" ]; then build "$@"; return; fi
  local image="$1" dockerfile="$2"; shift 2
  log "Building ${image} (${dockerfile}) with builder ${BUILDER}"
  docker buildx build --builder "${BUILDER}" --load ${platform_args[@]+"${platform_args[@]}"} \
    -f "${here}/${dockerfile}" -t "${image}" "$@" "${go_dir}"
  built+=("${image}")
}

# Use a published image instead of building one.
pull() {
  docker image inspect "$1" >/dev/null 2>&1 && return
  log "Pulling $1"
  docker pull ${platform_args[@]+"${platform_args[@]}"} -q "$1" >/dev/null
}

# container-structure-test from PATH, or a pinned, checksum-verified download.
cst() {
  if command -v container-structure-test >/dev/null 2>&1; then
    container-structure-test "$@"
    return
  fi
  local os arch dir bin base
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  case "$(uname -m)" in x86_64 | amd64) arch=amd64 ;; arm64 | aarch64) arch=arm64 ;; *) echo "unsupported arch" >&2; return 1 ;; esac
  dir="${TMPDIR:-/tmp}/devbox-test-bin"
  bin="${dir}/container-structure-test-${CST_VERSION}"
  if [ ! -x "${bin}" ]; then
    base="https://github.com/GoogleContainerTools/container-structure-test/releases/download/v${CST_VERSION}"
    mkdir -p "${dir}"
    curl -fsSLo "${bin}.tmp" "${base}/container-structure-test-${os}-${arch}"
    (cd "${dir}" && echo "$(curl -fsSL "${base}/checksums.txt" | awk -v f="container-structure-test-${os}-${arch}" '$2 == f {print $1}')  ${bin##*/}.tmp" | shasum -a 256 -c - >/dev/null)
    chmod +x "${bin}.tmp" && mv "${bin}.tmp" "${bin}"
  fi
  "${bin}" "$@"
}

structure_test() {
  local image="$1"; shift
  local configs=()
  for c in "$@"; do configs+=(--config "${here}/tests/${c}"); done
  log "container-structure-test ${image}: $*"
  cst test --image "${image}" "${configs[@]}"
}

# The daemon is PID 1, serves :80 and exits promptly on SIGTERM.
runtime_test() {
  local image="$1" name="devbox-runtime-test-$$" require_ready="${2:-0}"
  log "Runtime test ${image}"
  docker run -d --name "${name}" "${image}" >/dev/null
  # shellcheck disable=SC2064
  trap "docker rm -f ${name} >/dev/null 2>&1 || true; cleanup" EXIT
  local pid1 ready=""
  sleep 2
  pid1="$(docker exec "${name}" cat /proc/1/comm)"
  [ "${pid1}" = "devbox-daemon" ] || { echo "PID 1 is '${pid1}', want devbox-daemon"; docker logs "${name}"; return 1; }
  for _ in $(seq 1 15); do
    if docker exec "${name}" curl -fsS http://127.0.0.1:80/readyz >/dev/null 2>&1; then ready=1; break; fi
    sleep 1
  done
  if [ -z "${ready}" ]; then
    if [ "${DAEMON_SOURCE}" = "stub" ] || [ "${require_ready}" = "1" ]; then echo "/readyz never answered"; docker logs "${name}"; return 1; fi
    echo "warning: /readyz did not answer within 15s (the real daemon may need instance config)"
  fi
  local start end
  start="$(date +%s)"
  docker stop -t 10 "${name}" >/dev/null
  end="$(date +%s)"
  [ $((end - start)) -lt 10 ] || { echo "daemon ignored SIGTERM (took $((end - start))s)"; return 1; }
  docker rm "${name}" >/dev/null
  trap cleanup EXIT
  echo "PID 1 ok, /readyz $([ -n "${ready}" ] && echo ok || echo skipped), SIGTERM exit in $((end - start))s"
}

# The runtime's agent pins (runtime-core.Dockerfile) must match the agent-run images.
step_versions() {
  log "Checking the runtime's agent versions against dockerfiles/agent-harness"
  local ah="${operator_dir}/dockerfiles/agent-harness" fail=0
  arg() { sed -n "s/^ARG $2=\(.*\)$/\1/p" "$1" | head -1; }
  check() {
    local name="$1" want="$2" got
    got="$(arg "${here}/runtime-core.Dockerfile" "${name}")"
    if [ "${got}" = "${want}" ]; then echo "  ${name}=${got}"; else echo "  ${name}=${got}, agent-run images use ${want}"; fail=1; fi
  }
  check CLAUDE_VERSION "$(arg "${ah}/claude.Dockerfile" AGENT_VERSION)"
  check CLAUDE_ACP_VERSION "$(arg "${ah}/claude.Dockerfile" ACP_VERSION)"
  check CODEX_VERSION "$(arg "${ah}/codex.Dockerfile" AGENT_VERSION)"
  check CODEX_ACP_VERSION "$(arg "${ah}/codex.Dockerfile" ACP_VERSION)"
  check OPENCODE_VERSION "$(arg "${ah}/opencode.Dockerfile" AGENT_VERSION)"
  check GEMINI_VERSION "$(arg "${ah}/gemini.Dockerfile" AGENT_VERSION)"
  check PI_VERSION "$(arg "${ah}/pi.Dockerfile" AGENT_VERSION)"
  check PI_ACP_VERSION "$(arg "${ah}/pi.Dockerfile" ACP_VERSION)"
  check PI_MCP_ADAPTER_VERSION "$(arg "${ah}/pi.Dockerfile" MCP_ADAPTER_VERSION)"
  check NODE_VERSION "$(sed -n 's/^ *NODE_VERSION: *//p' "${go_dir}/../.github/workflows/deployment-operator-cd-agent-harness.yaml" | head -1)"
  # devbox-minimal keeps its own agents for one more release; they must match the runtime's.
  local name
  for name in CLAUDE_VERSION CLAUDE_ACP_VERSION CODEX_VERSION CODEX_ACP_VERSION OPENCODE_VERSION GEMINI_VERSION \
    PI_VERSION PI_ACP_VERSION PI_MCP_ADAPTER_VERSION PLAYWRIGHT_MCP_VERSION; do
    if [ "$(arg "${here}/minimal.Dockerfile" "${name}")" != "$(arg "${here}/runtime-core.Dockerfile" "${name}")" ]; then
      echo "  ${name} differs between minimal.Dockerfile and runtime-core.Dockerfile"; fail=1
    fi
  done
  return "${fail}"
}

step_lint() {
  log "hadolint"
  local f rc=0
  for f in minimal.Dockerfile fat.Dockerfile gateway.Dockerfile runtime-core.Dockerfile voxl.Dockerfile examples/Dockerfile; do
    echo "  ${f}"
    docker run --rm -i -v "${here}/.hadolint.yaml:/.hadolint.yaml:ro" "${HADOLINT_IMAGE}" \
      hadolint --config /.hadolint.yaml - < "${here}/${f}" || rc=1
  done
  return "${rc}"
}

step_minimal() {
  if [ -n "${MINIMAL_IMAGE:-}" ]; then
    pull "${minimal_image}"
  else
    build_isolated "${minimal_image}" minimal.Dockerfile \
      --build-arg DAEMON_SOURCE="${DAEMON_SOURCE}" --build-arg VERSION="0.0.0-${TAG}"
  fi
  structure_test "${minimal_image}" common.yaml minimal.yaml
  runtime_test "${minimal_image}"
}

step_gateway() {
  if [ -n "${GATEWAY_IMAGE:-}" ]; then
    pull "${gateway_image}"
  else
    build_isolated "${gateway_image}" gateway.Dockerfile \
      --build-arg GATEWAY_SOURCE="${GATEWAY_SOURCE}" --build-arg VERSION="0.0.0-${TAG}"
  fi
  structure_test "${gateway_image}" gateway.yaml
}

# The sidecar next to an environment image, as the operator runs them: the installer puts the daemon and the
# runner's agents into a shared home volume and publishes the marker, a second run keeps them, and they then run
# from the home volume as UID 1000 in an environment image that has nothing of its own. The probe matrix
# (runtime/probe-matrix.sh) checks every agent's ACP handshake across environment images.
step_runtime() {
  if [ -n "${RUNTIME_IMAGE:-}" ]; then
    pull "${runtime_image}"
  else
    build_isolated "${runtime_image}" runtime-core.Dockerfile --build-arg VERSION="0.0.0-${TAG}"
  fi
  structure_test "${runtime_image}" runtime-core.yaml

  local volume="devbox-runtime-test-$$" digest="sha256:test" agents="claude,codex" id dir out size
  # runtimemanifest.InstallID: the digest and a hash of the agent selection.
  id="${digest}+$(printf 'agents=%s\nbrowser=false\n' "$(echo "${agents}" | tr , '\n' | LC_ALL=C sort -u | paste -sd, -)" | sha256sum | cut -c1-12)"
  dir="/home/dev/.plural-runtime/$(echo "${id}" | tr ':+' '--')"
  log "Install test ${runtime_image}"
  docker volume create "${volume}" >/dev/null
  # shellcheck disable=SC2064
  trap "docker volume rm -f ${volume} >/dev/null 2>&1 || true; cleanup" EXIT
  run_installer() {
    docker run --rm ${platform_args[@]+"${platform_args[@]}"} -v "${volume}:/mnt/home" "${runtime_image}" \
      --digest "${digest}" --agents "${agents}" --stay=false 2>&1
  }
  out="$(run_installer)"
  echo "${out}" | grep -q '"msg":"runtime installed"' || { echo "first run did not install: ${out}"; return 1; }
  out="$(run_installer)"
  echo "${out}" | grep -q '"msg":"runtime kept"' || { echo "second run did not keep the runtime: ${out}"; return 1; }
  out="$(docker run --rm ${platform_args[@]+"${platform_args[@]}"} --user 1000:1000 -v "${volume}:/home/dev" \
    -e ID="${id}" -e DIR="${dir}" "${RUNTIME_ENV_IMAGE:-debian:trixie-20261104-slim}" sh -c \
    '[ "$(cat /home/dev/.plural-runtime/ready)" = "${ID}" ] && "${DIR}/bin/devbox-daemon" -version &&
     "${DIR}/bin/claude" --version && "${DIR}/bin/codex" --version && "${DIR}/bin/codex-acp" --version')"
  [ -n "${out}" ] || { echo "the runtime did not run from the home volume as UID 1000"; return 1; }
  echo "installed, kept, and runs from the home volume as UID 1000:"
  echo "${out}" | sed 's/^/  /'

  # Everything a runner selects is copied into each of its instances' home volume and snapshots: budget what a
  # runner with every agent and Playwright MCP (--browser; Chromium is the environment image's) installs (the
  # installer's count, whatever Docker's image store reports).
  docker volume rm -f "${volume}" >/dev/null && docker volume create "${volume}" >/dev/null
  size="$(docker run --rm ${platform_args[@]+"${platform_args[@]}"} -v "${volume}:/mnt/home" "${runtime_image}" \
    --digest "${digest}" --agents claude,codex,gemini,opencode,pi --browser --stay=false 2>&1 |
    sed -n 's/.*"bytes":\([0-9]*\).*/\1/p')"
  [ -n "${size}" ] || { echo "the full install did not report its size"; return 1; }
  [ "${size}" -lt $((1536 * 1024 * 1024)) ] || { echo "every agent installs ${size} bytes, over the 1.5GiB budget"; return 1; }
  echo "every agent and Playwright MCP install $((size / 1024 / 1024)) MiB"
  # pi runs from its own bundle, and pi-mcp-adapter without the packages pi provides: the extensions the daemon loads
  # (the subagent one and the adapter) must still load.
  out="$(docker run --rm ${platform_args[@]+"${platform_args[@]}"} --user 1000:1000 -e HOME=/tmp -v "${volume}:/home/dev" \
    "${RUNTIME_ENV_IMAGE:-debian:trixie-20261104-slim}" sh -c \
    'c=/home/dev/.plural-runtime/components
     sub=$(find "$c" -path "*/examples/extensions/subagent/index.ts" | head -1)
     mcp=$(find "$c" -path "*/node_modules/pi-mcp-adapter/index.ts" | head -1)
     [ -n "${sub}" ] && [ -n "${mcp}" ] && /home/dev/.plural-runtime/sha256-*/bin/pi -ne -e "${sub}" -e "${mcp}" --mode rpc </dev/null 2>&1' || true)"
  if ! echo "${out}" | grep -q "pi-mcp-adapter" || echo "${out}" | grep -q "Failed to load extension\|No such file"; then
    echo "pi can't load its subagent extension and pi-mcp-adapter: ${out}"; return 1
  fi
  echo "pi loads its subagent extension and pi-mcp-adapter"
  docker volume rm -f "${volume}" >/dev/null
  trap cleanup EXIT
}

ensure_minimal() {
  if [ -n "${MINIMAL_IMAGE:-}" ]; then pull "${minimal_image}"; return; fi
  docker image inspect "${minimal_image}" >/dev/null 2>&1 || step_minimal
}

step_fat() {
  if [ -n "${FAT_IMAGE:-}" ]; then
    pull "${fat_image}"
  else
    ensure_minimal
    build "${fat_image}" fat.Dockerfile --build-arg BASE_IMAGE="${minimal_image}"
  fi
  structure_test "${fat_image}" common.yaml fat.yaml
  runtime_test "${fat_image}"
}

# Static checks only (Dockerfile syntax, build-check rules); no layers are built.
# --check resolves every base image, so BASE_IMAGE defaults to a public stand-in.
step_fat_check() {
  log "docker buildx build --check fat.Dockerfile"
  docker buildx build ${BUILDER:+--builder "${BUILDER}"} --check \
    --build-arg BASE_IMAGE="${FAT_CHECK_BASE_IMAGE:-debian:trixie-20261104-slim}" \
    -f "${here}/fat.Dockerfile" "${go_dir}"
  log "docker buildx bake --print (docker-bake.hcl)"
  (cd "${go_dir}" && docker buildx bake -f "${rel}/docker-bake.hcl" --print >/dev/null)
}

step_example() {
  ensure_minimal
  log "Building the example custom image"
  DOCKER_BUILDKIT=1 docker build ${platform_args[@]+"${platform_args[@]}"} \
    --build-arg BASE_IMAGE="${minimal_image}" -t "${example_image}" "${here}/examples"
  built+=("${example_image}")
  structure_test "${example_image}" common.yaml
}

# Opt-in network test. Only the golden boot may download the vendor archive.
step_agy() {
  local name="devbox-golden-test-$$" ready=""
  ensure_minimal
  runtime_test "${minimal_image}" 1
  log "Testing Antigravity golden boot on ${minimal_image}"
  docker run -d --name "${name}" \
    -e 'DEVBOX_RUNNER_CONFIG={"agents":[{"type":"agy","default":true}],"bootstrapScript":"command -v agy-devbox-login && agy --version > cli-version"}' \
    "${minimal_image}" >/dev/null
  # shellcheck disable=SC2064
  trap "docker rm -f ${name} >/dev/null 2>&1 || true; cleanup" EXIT
  for _ in $(seq 1 240); do
    if docker exec "${name}" curl -fsS http://127.0.0.1:80/readyz >/dev/null 2>&1; then ready=1; break; fi
    sleep 1
  done
  if [ -z "${ready}" ]; then docker logs "${name}"; return 1; fi
  docker network disconnect bridge "${name}"
  docker exec "${name}" /bin/sh -ec '
    test "$(id -u):$(id -g)" = 1000:1000
    test "$(command -v agy)" = "$HOME/.local/bin/agy"
    test "$(cat "$HOME/cli-version")" = "$(agy --version)"
    test -x "$HOME/.local/bin/agy-devbox-login"
  '
  docker exec "${name}" devbox-daemon probe --agents agy --default-agent agy
  docker rm -f "${name}" >/dev/null
  trap cleanup EXIT
}

steps=("$@")
[ "${#steps[@]}" -eq 0 ] && steps=(versions lint minimal gateway runtime fat-check)
[ "${steps[*]}" = "all" ] && steps=(versions lint minimal gateway runtime fat example agy)

echo "daemon source: ${DAEMON_SOURCE}, gateway source: ${GATEWAY_SOURCE}"
for s in "${steps[@]}"; do
  "step_${s//-/_}"
done
log "All requested steps passed: ${steps[*]}"
