---
title: Devboxes
description: Sandboxed development environments where a workbench's coding agents work alongside your team
---

## Overview

A devbox is a sandboxed development environment, with your repositories checked out, where coding agents and people work side by side. Each devbox instance runs in its own sandbox on Agent Substrate and suspends to a snapshot when idle, so instances are cheap to keep around and fast to resume.

Devboxes belong to workbenches. Once a devbox is attached to a workbench, the workbench's members can start instances on it, and the coding agents in those instances can call the workbench's tools through the Plural MCP server.

## How devboxes fit together

Three pieces make a devbox:

1. **Agent Substrate**, installed on a cluster with the `agent-substrate` Helm chart. It runs the sandboxes, on nodes set aside for them.
2. **A `DevboxRunner`**, a resource on a cluster running the deployment operator. It describes one kind of devbox: the environment image, the coding agents it offers, its sizing and idle limits, which repositories, hosts and cloud identities its instances may use, and who in Plural can start them.
3. **A workbench** the runner's devbox is attached to. The runner registers itself in Plural Console as a devbox, named after the runner, and appears under **Settings → AI → Devboxes**.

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

The deployment operator delivers the devbox daemon and the agents with each release, independently of the environment image. Existing instances move to new versions in place, keeping their home directory and agent threads: by default when they next resume, or when an update is triggered from Plural. See [How devbox updates work](/plural-features/workbenches/devboxes/updates).

See [Environment images](/plural-features/workbenches/devboxes/environment-images) for building your own image, and the [Agent API reference](/api-reference/kubernetes/agent-api-reference#devboxrunner) for every `DevboxRunner` field.

## Setting up devboxes

If you set up Plural with `plural up` on AWS, GCP or Azure, devboxes are already there: the management cluster has a devbox node pool, Agent Substrate and a runner named `devbox`. See [Devbox setup](/plural-features/workbenches/devboxes/setup) for what it installs, and for the other ways to set devboxes up:

* [With the service catalog](/plural-features/workbenches/devboxes/setup/service-catalog), which opens a pull request with node pools, Agent Substrate and a runner for a cluster you choose.
* [On your own cluster](/plural-features/workbenches/devboxes/setup/own-cluster), configuring each piece yourself.
* [On your own device](/plural-features/workbenches/devboxes/setup/own-device), turning a single machine into a devbox runner.

## Configuring a runner

| Topic | What it covers |
|---|---|
| [Bring your own subscriptions](/plural-features/workbenches/devboxes/subscriptions) | Running Claude Code and Codex on members' own Claude or ChatGPT plans instead of the Plural AI proxy |
| [Autonomy levels](/plural-features/workbenches/devboxes/autonomy) | How much agents may do without asking, and the default and maximum a runner allows |
| [Repositories and setup scripts](/plural-features/workbenches/devboxes/repositories) | Cloning repositories, installing tools and running a setup script into every instance's starting snapshot |
| [Egress rules](/plural-features/workbenches/devboxes/egress) | Which hosts instances can reach: the built-in rules, your own allowlist, and allowing all public egress |
| [Integrations](/plural-features/workbenches/devboxes/integrations) | The browser, the Plural MCP server and cloud identities |

## Attaching a devbox to a workbench

A runner's devbox does nothing until it's attached to a workbench:

1. Check the runner registered: open **Settings → AI → Devboxes** and find the devbox named after the runner (`spec.name`, which defaults to its `metadata.name`).
2. Create a workbench, or edit one, and go to the **Coding agent** step.
3. Open the **Devboxes** tab, click **Attach devbox** and pick the devbox.
4. Save the workbench.

Coding agents in the workbench can then start instances on the devbox. Attaching needs create access on the devbox, which the runner's `spec.bindings.create` grants to users and groups (without bindings, Console's global create policy applies, which admins always pass), and write access to the workbench. Detaching leaves running instances running.

```yaml
spec:
  bindings:
    create:
      - userEmail: dev@acme.com
      - groupName: platform
```

The `attachDevbox(workbenchId, devboxId)` and `detachDevbox` GraphQL mutations do the same from the API. The Workbench resource has no devbox field.
