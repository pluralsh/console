# syntax=docker/dockerfile:1.10
#
# ghcr.io/pluralsh/devbox-block: the CSI driver behind block storage devbox
# homes (cmd/devbox-block): its controller, its node plugin and the anchor pods
# that keep disks attached, plus blkid, mkfs.ext4 and resize2fs for block-mode
# homes, which the node plugin checks, formats and grows itself. Build context:
# ./go (pulling from dhi.io needs `docker login dhi.io`)
#
#   docker build -f deployment-operator/dockerfiles/devbox/block.Dockerfile go
#
# It runs as root: the node plugin mounts and sets the owner of each freshly
# formatted home. The controller and anchor pods override the user.

ARG GO_IMAGE=dhi.io/golang:1.27.3-alpine3.23-dev
# A -dev variant: the runtime needs apk for e2fsprogs.
ARG RUNTIME_IMAGE=dhi.io/alpine-base:3.23-dev

FROM --platform=${BUILDPLATFORM} ${GO_IMAGE} AS driver-build

ARG TARGETARCH
ARG TARGETOS
ARG VERSION=dev

WORKDIR /workspace
COPY client /workspace/client
COPY polly /workspace/polly

WORKDIR /workspace/deployment-operator
COPY deployment-operator/go.* ./
RUN go mod download

COPY deployment-operator/cmd/ ./cmd
COPY deployment-operator/pkg ./pkg
COPY deployment-operator/internal ./internal
COPY deployment-operator/api ./api

RUN --mount=type=cache,target=/root/.cache/go-build,id=devbox-block-${TARGETARCH} \
    GOCACHE=/root/.cache/go-build CGO_ENABLED=0 GOOS=${TARGETOS} GOARCH=${TARGETARCH} \
    go build -trimpath -ldflags="-s -w -X main.version=${VERSION}" \
      -o /out/devbox-block ./cmd/devbox-block

# hadolint ignore=DL3006
FROM ${RUNTIME_IMAGE}

ARG VERSION=dev

# hadolint ignore=DL3018
RUN apk add --no-cache blkid e2fsprogs e2fsprogs-extra

COPY --from=driver-build /out/devbox-block /devbox-block

LABEL sh.plural.devbox/component="block" \
      sh.plural.devbox/version="${VERSION}"

USER 0:0

ENTRYPOINT ["/devbox-block"]
