---
title: Devboxes
description: Sandboxed development environments where coding agents work alongside your team
---

## Overview

A devbox is a sandboxed development environment, with your repositories checked out, where coding agents and people work side by side. Each devbox instance runs in its own sandbox on Agent Substrate and suspends to a snapshot when idle, so instances are cheap to keep around and fast to resume.

Platform teams describe a kind of devbox with a `DevboxRunner` resource on a cluster running the deployment operator. A runner sets:

* the **environment image** instances run, and the coding agents they offer (Claude Code, Codex, OpenCode, Gemini CLI, pi)
* per-instance resources and idle limits
* which repositories, package registries, hosts and cloud identities instances may use
* who in Plural can start instances from it

```yaml
apiVersion: deployments.plural.sh/v1alpha1
kind: DevboxRunner
metadata:
  name: platform
spec:
  image: ghcr.io/pluralsh/devbox-fat:<operator version>
  agents:
    - type: claude
      default: true
    - type: codex
```

The environment image carries the devbox daemon and the coding agents. It defaults to `ghcr.io/pluralsh/devbox-fat` at the operator's version, with `ghcr.io/pluralsh/devbox-minimal` as the lean alternative. A custom image must meet the image contract (the `sh.plural.devbox/contract=v1` label, the `devbox-daemon` entrypoint and UID 1000), so it's normally built from one of these. A runner re-resolves a tag every hour; a digest stays pinned (`spec.imageUpdatePolicy`).

See the [Agent API reference](/api-reference/kubernetes/agent-api-reference#devboxrunner) for every `DevboxRunner` field, and [Run devboxes on your own device](/plural-features/devboxes/own-device) to turn a single machine into a devbox runner.

## Cluster setup

Devboxes run on Agent Substrate, which the `agent-substrate` Helm chart installs. Some runner fields use Substrate preview features. The chart turns on the gates devboxes need, but `Block` homes, the default, also need `block.enabled=true` on the chart (with a CSI driver that supports VolumeSnapshots); without it, set `spec.home.storage: Snapshot`:

| Runner fields | Preview gate | Turned on |
|---|---|---|
| `spec.bootstrapScript`, `spec.mise`, `spec.repositories` | `GoldenEgressPolicy`: the golden boot reaches the network to clone repositories and install tools | Always |
| `spec.home.storage: Block` (the default) | `ExternalVolumes`: the home is a volume of its own | With `block.enabled` (or `juicefs.enabled`, `zerofs.enabled`) |

To add gates of your own, list them in the chart's `previewGates`. Gate names must match exactly: Substrate doesn't start with a gate it doesn't know. With `GoldenEgressPolicy` off (an older chart, say), a runner that sets any of its fields gets no new revision: its `TemplateReady` condition reports `actor_template.golden_egress_policy: Forbidden`, and instances keep using the previous revision.
