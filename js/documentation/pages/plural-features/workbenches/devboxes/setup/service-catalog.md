---
title: Set up devboxes with the service catalog
description: Render devbox node pools, Agent Substrate and a DevboxRunner for any cluster as a pull request, from the devbox catalog
---

## Overview

The **devbox** catalog in Plural's service catalog sets up devboxes on a cluster you choose, as a pull request against your infrastructure repository. It comes from Plural's [scaffolds](https://github.com/pluralsh/scaffolds) and has one PR automation, **devbox**, which sets up everything: a devbox node pool, the node setup that prepares its disks, Agent Substrate and a `DevboxRunner`.

It works on AWS, Azure and GCP. Devboxes run in the `microvm` sandbox, each instance in its own VM, with its home on a cloud disk of its own (see [Block homes](/plural-features/workbenches/devboxes/setup/own-cluster/devbox-runner#home-storage)). Open **Self service → Catalogs**, pick **devbox**, and run the automation.

## Before you start

* The target cluster must be registered in Plural, run the deployment operator, and allow agent workloads. The management cluster allows them by default; for any other cluster, a Console admin turns on agent workloads for the cluster or its project.
* Kubernetes 1.37 or newer. Agent Substrate uses the `ClusterTrustBundle` and `PodCertificateRequest` APIs, which EKS, GKE and AKS serve from 1.37.
* The cloud's disk CSI driver and the VolumeSnapshot API, for devbox homes. On EKS the rendered stack adds the `snapshot-controller` add-on, and warns if the `aws-ebs-csi-driver` add-on is missing or doesn't set `node.tolerateAllTaints`, which its node plugin needs to mount homes on the tainted devbox nodes. EKS Pod Identity needs the `eks-pod-identity-agent` add-on.
* Any SCM connection the runner should use for git credentials, created in Console first (see [Set up an SCM connection](/getting-started/how-to-use/scm-connection)). The runner fails to register if a connection it names doesn't exist.

## Inputs

### The node pool

| Input | Default | What it does |
|---|---|---|
| `cluster` | | The cluster to set up devboxes on |
| `cloud` | | `aws`, `azure` or `gcp` |
| `pool` | `devbox` | The pool's name, used in node labels and resource names |
| `instanceTypes` | | The node types. They must support nested virtualization: on AWS the 7th and 8th generation Intel families (`*7i`, `*8i`, `i7i`, `x8i`, for example `c8id.4xlarge`); on Azure Dv5, Ev5 or Lsv3 (for example `Standard_L16s_v3`); on GCP Intel types (n2, c3, c4, n4) |
| `diskMode` | | `local` uses the nodes' local NVMe disks for sandbox data; `network` attaches a cloud disk to each node |
| `minNodes`, `maxNodes` | `1`, `10` | The pool's size, where the provisioner takes it |
| `maxCpu` | `1000` | The CPU limit for a Karpenter or node auto-provisioning pool |
| `bootDiskSize` | `250` | Boot disk size in GB |
| `dataDiskSize` | `200` | AWS, `diskMode: network`: the data disk in GB |
| `localSsdCount` | `2` | GCP, `diskMode: local`: the number of local SSDs |
| `region` | | AWS: the cluster's region |
| `installKarpenter`, `karpenterVersion` | `true`, `1.13.0` | AWS: install Karpenter with the pool. Turn it off when the cluster already runs Karpenter (see [Karpenter on EKS](/plural-features/workbenches/devboxes/setup/own-cluster/karpenter-eks)) |
| `azureProvisioner`, `enableNap` | `nap`, `true` | Azure: node auto-provisioning (NAP), or `node-pools` for fixed AKS node pools |
| `resourceGroup` | | Azure: the cluster's resource group |

### Agent Substrate

| Input | Default | What it does |
|---|---|---|
| `substrate` | `true` | Install Agent Substrate. Turn it off for a second pool on a cluster that already runs it |
| `substrateVersion` | `0.1.1` | The `agent-substrate` chart version |
| `existingCnpg` | | Reuse a CloudNativePG operator the cluster already runs |
| `azureBlobPluginTag` | | Azure: the `objectstore-azure-blob` image tag for Substrate's snapshot storage, which the chart requires pinned |

### The runner

| Input | Default | What it does |
|---|---|---|
| `runnerName` | `devbox` | The runner's name, which is also the devbox's name in Console |
| `agent`, `agents` | | The default coding agent and the others offered: `claude`, `codex`, `opencode`, `gemini`, `pi` |
| `scmConnections` | | Console SCM connections instances use for git credentials |
| `allowedRepositories` | | Repositories instances may clone (see [Repositories and setup scripts](/plural-features/workbenches/devboxes/repositories)) |
| `autonomy`, `maxAutonomy` | | The default and maximum autonomy (see [Autonomy levels](/plural-features/workbenches/devboxes/autonomy)) |
| `browser` | | Turn on the browser (see [Integrations](/plural-features/workbenches/devboxes/integrations)) |
| `image` | | A custom environment image |
| `awsRoleArn`, `gcpWorkloadIdentityProvider` and `gcpServiceAccount`, `azureTenantId` and `azureClientId` | | A cloud identity instances can use (see [Integrations](/plural-features/workbenches/devboxes/integrations#cloud-identities)) |
| `instanceCpu`, `instanceMemory`, `instanceDisk` | `2`, `4Gi`, `20Gi` | Each instance's size |
| `workerCpu`, `workerMemory`, `diskSize` | | Each Substrate worker's size, normally most of a node |
| `spareInstances` | `1` | Instances kept ready to start |

## What it renders

The pull request adds, for each cluster and pool:

* `bootstrap/apps/devbox-nodes/<cluster>/<pool>.yaml`: an `InfrastructureStack` for the pool's Terraform (it needs approval before it applies), and `ServiceDeployment`s for Karpenter and Agent Substrate when the automation installs them, and for the pool's Kubernetes resources.
* `terraform/apps/devbox-nodes/<cluster>/<pool>`: the node pool and its IAM, and Agent Substrate's snapshot bucket and identities when it installs Substrate. On AWS that's the Karpenter node role; on Azure, NAP or AKS node pools; on GCP, a GKE node pool with nested virtualization.
* `services/devbox-nodes/<cluster>/<pool>`: the Karpenter `NodePool` and node class (AWS, Azure NAP), the disk preparation DaemonSet, and the `DevboxRunner`.
* `helm/karpenter/<cluster>` and `helm/agent-substrate/<cluster>`: the charts' values, when installed.
* `documentation/devbox-nodes/<cluster>/<pool>/README.md`: what was rendered and how to operate it.

Merge it, approve the stack's Terraform run, and the services deploy once the pool exists. The pages under [Your own cluster](/plural-features/workbenches/devboxes/setup/own-cluster) explain each rendered piece, if you want to adjust them.

## A second pool

To add a pool beside an existing one (a bigger node type for heavier work, say), run the automation again with a new `pool` name, and with `substrate` and `installKarpenter` turned off so it reuses what's installed. The pool gets its own runner, which appears as a separate devbox in Console.

## Next step

Once the runner is up, it registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
