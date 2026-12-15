ARG NODE_IMAGE_TAG=24
ARG NODE_IMAGE=node:${NODE_IMAGE_TAG}-slim
ARG AGENT_VERSION=1.19.6

ARG AGENT_HARNESS_BASE_IMAGE_TAG=latest
ARG AGENT_HARNESS_BASE_IMAGE_REPO=ghcr.io/pluralsh/agent-harness-base
ARG AGENT_HARNESS_BASE_IMAGE=$AGENT_HARNESS_BASE_IMAGE_REPO:$AGENT_HARNESS_BASE_IMAGE_TAG

# Stage 1: Install the pinned OpenCode CLI via the official installer
FROM $NODE_IMAGE AS node
ARG AGENT_VERSION

# Switch to root temporarily to install global packages
USER root

RUN apt update && apt install -y curl unzip

# Install OpenCode CLI
RUN curl -fsSL https://opencode.ai/install | bash -s -- --version "$AGENT_VERSION" --no-modify-path

# Verify installation
RUN test "$(/root/.opencode/bin/opencode --version)" = "$AGENT_VERSION"

# Stage 2: Copy OpenCode CLI into agent-harness base
FROM $AGENT_HARNESS_BASE_IMAGE AS final

# Copy the OpenCode CLI from the Node.js image
COPY --from=node /root/.opencode/bin/opencode /usr/bin/opencode

# Ensure proper ownership for nonroot user
USER root
RUN mkdir -p /.local /.config /.cache
RUN chown -R 65532:65532 /usr/bin/opencode /.local /.config /.cache

# Switch back to nonroot user
USER 65532:65532

# The entrypoint remains the agent-harness binary
# The agent-harness will call the opencode CLI as needed

HEALTHCHECK --interval=30s --timeout=5s --retries=3 CMD ["opencode", "--version"]
