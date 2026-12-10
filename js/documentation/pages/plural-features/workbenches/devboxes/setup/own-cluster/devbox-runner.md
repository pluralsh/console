---
title: Configure a DevboxRunner
description: A DevboxRunner for your own cluster, and how its worker pool lands on the devbox node pool
---

## Overview

A `DevboxRunner` describes one kind of devbox: what its instances run and offer, how big they are, and where on the cluster they run. The deployment operator turns it into an Agent Substrate template and a worker pool, and registers it in Plural Console as a devbox. Deploy it with the rest of the pool's service, after [Agent Substrate](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate).

## A runner for your pool

```yaml
apiVersion: deployments.plural.sh/v1alpha1
kind: DevboxRunner
metadata:
  name: platform
spec:
  agents:
    - type: claude
      default: true
    - type: codex
    - type: opencode
    - type: gemini
    - type: pi
  scmConnections:
    - github
  allowedRepositories:
    - https://github.com/acme/api.git
    - https://github.com/acme/web.git
  autonomy:
    default: manual
    max: full
  browser:
    enabled: true
  # each instance's /home/dev is a cloud disk of its own, in one zone,
  # attached to its VM as a block device
  home:
    storage: Block
    volumeMode: Block
  resources:
    cpu: "2"
    memory: 4Gi
    disk: 20Gi
  workerPool:
    autoscaling:
      minReplicas: 1
      maxReplicas: 10
      spareInstances: 2
    diskSize: 880Gi
    nodeSelector:
      plural.sh/devbox-pool: devbox
    tolerations:
      # lets the autoscaler size the pool from its template; Agent Substrate's
      # node agent still waits for the disk
      - key: plural.sh/devbox-disk
        operator: Exists
        effect: NoSchedule
    podAnnotations:
      karpenter.sh/do-not-disrupt: "true"
    resources:
      requests:
        cpu: "14"
        memory: 56Gi
      limits:
        cpu: "14"
        memory: 56Gi
```

The top half describes the devbox itself, and has pages of its own:

* `agents` lists the coding agents instances offer (Claude Code, Codex, OpenCode, Gemini CLI and pi), one of them the default.
* `scmConnections` and `allowedRepositories`: see [Repositories and setup scripts](/plural-features/workbenches/devboxes/repositories).
* `autonomy`: see [Autonomy levels](/plural-features/workbenches/devboxes/autonomy).
* `browser`: see [Integrations](/plural-features/workbenches/devboxes/integrations).
* `resources` sizes each instance, and `home` its home directory: see [Home storage](#home-storage).

## Home storage

Each instance's home directory, `/home/dev`, is a cloud disk of its own (`home.storage: Block`), created from the cluster's disk CSI driver and sized by `resources.disk`. The disk reaches the instance's VM as a raw block device through a device-mapper slot on the node (`home.volumeMode: Block`), with no filesystem layer on the host in between. Both are the defaults on a `microvm` runner, so the example above only spells them out.

Block devices need the node's device-mapper slots, which the disk preparation DaemonSet creates with `--block-slots=auto` (see [Node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup)), and Agent Substrate's block driver (see [Agent Substrate](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate#block-homes)). A disk lives in one zone, so the operator keeps each instance in its disk's zone.

## The worker pool

Agent Substrate runs instances on workers, and `spec.workerPool` places and sizes them. Each worker is meant to have a node to itself, so the pool's resources and disk describe one node. A worker hosts as many instances as fit its CPU, memory and disk, taking the runner's `resources` as each instance's minimum, and every instance then gets an even share of the worker's CPU and memory.

| Field | What it does |
|---|---|
| `sandboxClass` | `microvm`, the default, runs each instance in its own VM on nodes with nested virtualization. It can't be changed once set. |
| `nodeSelector`, `tolerations` | Put workers on the devbox pool. Select the pool's `plural.sh/devbox-pool` label, and tolerate the `plural.sh/devbox-disk` startup taint. The `ate.dev/sandboxClass` taint is tolerated for you. |
| `podAnnotations` | `karpenter.sh/do-not-disrupt: "true"` keeps Karpenter from moving workers, and the instances on them, off a node. |
| `resources` | A worker's CPU and memory, close to the node's allocatable: 14 CPUs and 56 GiB on a 16 CPU, 64 GiB node, for example. |
| `diskSize` | The size of the disk backing `/var/lib/ate` on each worker's node (the data disk from [node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup)). A share of it, `diskReservePercent`, is kept for the image cache and snapshot staging; the rest is budgeted to instances. Unset, disk is left out of instance sizing. |
| `replicas` or `autoscaling` | A fixed number of workers, or `autoscaling` with `minReplicas`, `maxReplicas` (required), and `spareInstances`: free instance slots the operator keeps, removing only workers that host no instance. |
| `maxInstances` | A cap on the devbox's running instances, enforced by Console. |
| `zones` | Runs one worker pool per zone, each pinned to its zone's nodes, at most six. Replica counts are totals across the zones. The operator keeps each instance in its home disk's zone. |
| `additionalPools` | Existing Substrate worker pools this devbox's instances may also run on. They should run the `microvm` sandbox class, and their free capacity counts toward `spareInstances`. |

See the [Agent API reference](/api-reference/kubernetes/agent-api-reference#devboxrunner) for every field.

## Registering in Console

The operator registers the runner in Plural Console as a devbox named after the runner (`spec.name`, defaulting to `metadata.name`). For that, the cluster must allow agent workloads (the management cluster does by default), and every SCM connection the runner names must already exist in Console. The runner's status and conditions show what's missing; Console shows the same under **Settings → AI → Devboxes**.

## Next step

With the [node pool](/plural-features/workbenches/devboxes/setup/own-cluster), [node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup), [Agent Substrate](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate) and the runner in place, the runner registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
