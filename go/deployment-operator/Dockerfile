FROM golang:1.27.4-alpine3.23 AS builder

ARG HELM_VERSION=v3.22.2
ARG TARGETARCH

# Install git, make and bash (helm's Makefile runs under bash), needed to build helm from source
RUN apk add --no-cache bash git make

WORKDIR /workspace

# Copy required local modules referenced by go.mod replace directives
COPY /client /workspace/client
COPY /polly /workspace/polly

WORKDIR /workspace/deployment-operator

# Copy the Go Modules manifests
# Cache deps before building and copying source so that we don't need to re-download as much
# and so that source changes don't invalidate our downloaded layer.
COPY deployment-operator/go.* ./
RUN go mod download

# Copy the go source
COPY deployment-operator/cmd/agent cmd/agent
COPY deployment-operator/cmd/microvm-assets cmd/microvm-assets
COPY deployment-operator/pkg pkg/
COPY deployment-operator/api api/
COPY deployment-operator/internal internal/

# Build
RUN CGO_ENABLED=0 GOOS=linux GOARCH=${TARGETARCH} GO111MODULE=on GOEXPERIMENT=greenteagc go build -tags musl -a -o deployment-agent cmd/agent/*.go

# microvm sandbox asset stager, run as a Job by the agent-substrate chart
RUN CGO_ENABLED=0 GOOS=linux GOARCH=${TARGETARCH} GO111MODULE=on go build -trimpath -ldflags="-s -w" -o microvm-assets ./cmd/microvm-assets

# Build the helm binary for kustomize helm inflate to work.
# It is built from source, instead of downloading the release binary, so that its Go toolchain and the
# x/net and x/crypto modules can be patched ahead of upstream releases (CVE-2026-39821 and related).
# Drop the `go get` once a helm release ships x/net >= v0.63.0 and x/crypto >= v0.60.0.
RUN git clone --quiet --depth 1 --branch ${HELM_VERSION} https://github.com/helm/helm.git /workspace/helm-src && \
    cd /workspace/helm-src && \
    go get golang.org/x/net@v0.63.0 golang.org/x/crypto@v0.60.0 && \
    CGO_ENABLED=0 GOOS=linux GOARCH=${TARGETARCH} make build VERSION=${HELM_VERSION} VERSION_METADATA= && \
    mv bin/helm /usr/local/bin/helm && \
    chmod +x /usr/local/bin/helm

FROM alpine:3.22
WORKDIR /workspace

# Upgrade all packages to get the latest security fixes
# This addresses CVE for OpenSSL PKCS#12 type confusion vulnerability (libssl3 >= 3.3.6-r0)
RUN apk upgrade --no-cache && \
    apk add --no-cache libgcc && \
    mkdir /.kube && \
    chown 65532:65532 /.kube && \
    chmod 700 /.kube && \
    mkdir -p /tmp/gomonty && \
    chown 65532:65532 /tmp/gomonty

COPY --from=builder /workspace/deployment-operator/deployment-agent .
COPY --from=builder /workspace/deployment-operator/microvm-assets /usr/local/bin/microvm-assets
# Copy Helm binary from builder
COPY --from=builder /usr/local/bin/helm /usr/local/bin/helm

USER 65532:65532

ENV GOMONTY_FFI_CACHE_DIR=/tmp/gomonty

ENTRYPOINT ["/workspace/deployment-agent"]
HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD ["/workspace/deployment-agent", "--help"]
