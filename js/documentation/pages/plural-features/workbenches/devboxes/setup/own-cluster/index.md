---
title: Set up devboxes on your own cluster
description: What a cluster needs to run devboxes, and the GitOps configuration for each piece
---

## Overview

Running devboxes on a cluster you manage takes four pieces, each with its own page:

1. **A node pool for sandboxes.** Devbox instances run on dedicated nodes, labeled and tainted so nothing else lands there. On EKS and AKS, Karpenter provisions them: see [Karpenter on EKS](/plural-features/workbenches/devboxes/setup/own-cluster/karpenter-eks) and [AKS](/plural-features/workbenches/devboxes/setup/own-cluster/aks).
2. **Node setup.** A DaemonSet prepares each devbox node's data disks before sandboxes can run on it: see [Node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup).
3. **Agent Substrate**, the sandbox runtime, from the `agent-substrate` Helm chart: see [Agent Substrate](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate).
4. **A `DevboxRunner`**, which describes the devbox and points its workers at the pool: see [DevboxRunner](/plural-features/workbenches/devboxes/setup/own-cluster/devbox-runner).

The configuration on these pages is what the [devbox service catalog](/plural-features/workbenches/devboxes/setup/service-catalog) renders, explained piece by piece. If you'd rather not write it by hand, run the catalog and adjust its pull request.

## Cluster requirements

| Requirement | Why |
|---|---|
| Registered in Plural, running the deployment operator | The operator reconciles `DevboxRunner`s and registers them in Console. Its chart turns devbox support on by default (`devboxes.enabled`). |
| Agent workloads allowed | Console only accepts devboxes from clusters that allow agent workloads. The management cluster allows them by default; for any other cluster, a Console admin turns them on for the cluster or its project. Until then, the runner's registration fails with "this cluster has not been configured to support agent workloads". |
| Kubernetes 1.37 or newer | Agent Substrate uses the `ClusterTrustBundle` and `PodCertificateRequest` APIs, which 1.37 serves without feature gates. On 1.34 to 1.36, turn on the `ClusterTrustBundle`, `ClusterTrustBundleProjection` and `PodCertificateRequest` gates and the `certificates.k8s.io/v1beta1` API. |
| amd64 nodes with nested virtualization | For the `microvm` sandbox class, which runs each instance in its own VM. The `gvisor` class doesn't need nested virtualization. |
| A disk CSI driver with VolumeSnapshots | Each instance's home is a cloud disk of its own by default (`Block` homes). Without snapshots, set the runner's `spec.home.storage: Snapshot`. |
| An object store bucket | Agent Substrate keeps instance snapshots there: S3, GCS or Azure Blob, reached through a cloud identity for Substrate's service accounts. |

## Labels and taints

Every piece agrees on one label and two taints:

| | Key | Set by | Purpose |
|---|---|---|---|
| Label | `plural.sh/devbox-pool=<pool>` | The node pool | Selects the pool's nodes for Agent Substrate's node agent, the disk preparation DaemonSet and the runner's workers |
| Taint | `ate.dev/sandboxClass=<gvisor or microvm>:NoSchedule` | The node pool | Keeps other workloads off devbox nodes; Agent Substrate's worker pods tolerate it automatically |
| Startup taint | `plural.sh/devbox-disk=pending:NoSchedule` | The node pool | Keeps Agent Substrate's node agent from writing to the boot disk before the data disk is mounted; the disk preparation DaemonSet removes it. Substrate's workers tolerate it, so the autoscaler can still size the pool |

## Next step

Once the runner is up, it registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
