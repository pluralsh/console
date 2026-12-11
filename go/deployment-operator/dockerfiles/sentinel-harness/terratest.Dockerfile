ARG SENTINEL_HARNESS_BASE_IMAGE_TAG=latest
ARG SENTINEL_HARNESS_BASE_IMAGE_REPO=ghcr.io/pluralsh/sentinel-harness-base
ARG SENTINEL_HARNESS_BASE_IMAGE=$SENTINEL_HARNESS_BASE_IMAGE_REPO:$SENTINEL_HARNESS_BASE_IMAGE_TAG

FROM ${SENTINEL_HARNESS_BASE_IMAGE} AS final

# Define build arguments for multi-arch support
ARG TARGETOS
ARG TARGETARCH

ENV CGO_ENABLED=0 \
    GOOS=${TARGETOS} \
    GOARCH=${TARGETARCH} \
    GOCACHE=/sentinel/.cache

# Copy required local modules referenced by go.mod replace directives.
# terratest/go.mod uses ../../client and ../../polly relative to /sentinel/terratest.
COPY /client /client
COPY /polly /polly

WORKDIR /sentinel/terratest

# Copy test files
COPY deployment-operator/terratest ./

# Each dependency's own go.mod in the extracted module cache only declares that dependency's minimum requirements
# (e.g. k8s.io/client-go asking for golang.org/x/net v0.49.0); the build reads the selected versions from
# cache/download instead. Scanners that read every go.mod report those minimums as installed packages, so drop the
# extracted copies (CVE-2026-39821 false positives). -modcacherw lets this user remove them.
RUN GOFLAGS=-modcacherw go mod download && \
    find "$(go env GOMODCACHE)" -path "$(go env GOMODCACHE)/cache" -prune -o -name go.mod -type f -exec rm -f {} +

ENTRYPOINT ["sentinel-harness", "--test-dir=/sentinel", "--output-dir=/plural"]
