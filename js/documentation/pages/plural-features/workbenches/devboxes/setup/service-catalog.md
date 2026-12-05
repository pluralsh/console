---
title: Set up devboxes with the service catalog
description: Render devbox node pools, Agent Substrate and a DevboxRunner for any cluster as a pull request, from the devbox catalog
---

## Overview

The **devbox** catalog in Plural's service catalog sets up devboxes on a cluster you choose, as a pull request against your infrastructure repository. It comes from Plural's [scaffolds](https://github.com/pluralsh/scaffolds) and offers two PR automations:

| PR automation | What it sets up |
|---|---|
| **devbox** | Everything: a devbox node pool, Agent Substrate and a `DevboxRunner`. Start here. |
| **devbox-nodes** | A devbox node pool only, for a cluster that already runs Agent Substrate and where you write the runner yourself, or for a second pool beside an existing one |

Both work on AWS, Azure and GCP. Open **Self service → Catalogs**, pick **devbox**, and choose the automation.

## Before you start

* The target cluster must be registered in Plural, run the deployment operator, and allow agent workloads. The management cluster allows them by default; for any other cluster, a Console admin turns on agent workloads for the cluster or its project.
* Kubernetes 1.37 or newer, which serves the `ClusterTrustBundle` and `PodCertificateRequest` APIs Agent Substrate uses. Kubernetes 1.34 to 1.36 works only with the `ClusterTrustBundle`, `ClusterTrustBundleProjection` and `PodCertificateRequest` feature gates and the `certificates.k8s.io/v1beta1` API turned on.
* The cloud's disk CSI driver and the VolumeSnapshot API, for devbox homes. On EKS the rendered stack adds the `snapshot-controller` add-on and warns if `aws-ebs-csi-driver` is missing; EKS Pod Identity needs the `eks-pod-identity-agent` add-on.
* Any SCM connection the runner should use for git credentials, created in Console first (see [Set up an SCM connection](/getting-started/how-to-use/scm-connection)). The runner fails to register if a connection it names doesn't exist.

## Inputs

### The node pool

| Input | Default | What it does |
|---|---|---|
| `cluster` | | The cluster to set up devboxes on |
| `cloud` | | `aws`, `azure` or `gcp` |
| `pool` | `devbox` | The pool's name, used in node labels and resource names |
| `sandboxClass` | | `gvisor` or `microvm`. `microvm` runs each instance in its own VM, needs nested virtualization, and is the only class where Docker works inside an instance |
| `instanceTypes` | | The node types. They must support nested virtualization: on AWS the 7th and 8th generation Intel families (`*7i`, `*8i`, `i7i`, `x8i`, for example `c8id.4xlarge`); on Azure Dv5, Ev5 or Lsv3 (for example `Standard_L16s_v3`); on GCP Intel types (n2, c3, c4, n4) |
| `diskMode` | | `local` uses the nodes' local NVMe disks for sandbox data; `network` attaches a cloud disk to each node |
| `minNodes`, `maxNodes` | `1`, `10` | The pool's size, where the provisioner takes it |
| `maxCpu` | `1000` | The CPU limit for a Karpenter or node auto-provisioning pool |
| `bootDiskSize` | `250` | Boot disk size in GB |
| `dataDiskSize` | `200` | AWS, `diskMode: network`: the data disk in GB |
| `localSsdCount` | `2` | GCP, `diskMode: local`: the number of local SSDs |
| `region` | | AWS: the cluster's region |
| `awsProvisioner` | `karpenter` | AWS: `karpenter` or `managed-node-group`. Managed node groups drop the nested virtualization CPU option, so `microvm` needs Karpenter |
| `installKarpenter`, `karpenterVersion` | `true`, `1.13.0` | AWS: install Karpenter with the pool. Turn it off when the cluster already runs Karpenter (see [Karpenter on EKS](/plural-features/workbenches/devboxes/setup/own-cluster/karpenter-eks)) |
| `azureProvisioner`, `enableNap` | `nap`, `true` | Azure: node auto-provisioning (NAP), or `node-pools` for fixed AKS node pools |
| `resourceGroup` | | Azure: the cluster's resource group |

### Agent Substrate (devbox automation only)

| Input | Default | What it does |
|---|---|---|
| `substrate` | `true` | Install Agent Substrate. Turn it off for a second pool on a cluster that already runs it |
| `substrateVersion` | `0.1.1` | The `agent-substrate` chart version |
| `existingCnpg` | | Reuse a CloudNativePG operator the cluster already runs |

### The runner (devbox automation only)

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
* `terraform/apps/devbox-nodes/<cluster>/<pool>`: the node pool and its IAM. On AWS that's the Karpenter node role, or managed node groups; on Azure, NAP or AKS node pools; on GCP, a GKE node pool.
* `services/devbox-nodes/<cluster>/<pool>`: the Karpenter `NodePool` and node class (AWS, Azure NAP), the disk preparation DaemonSet, and with the **devbox** automation, the `DevboxRunner`.
* `helm/karpenter/<cluster>` and `helm/agent-substrate/<cluster>`: the charts' values, when installed.
* `documentation/devbox-nodes/<cluster>/<pool>/README.md`: what was rendered and how to operate it.

Merge it, approve the stack's Terraform run, and the services deploy once the pool exists. The pages under [Your own cluster](/plural-features/workbenches/devboxes/setup/own-cluster) explain each rendered piece, if you want to adjust them.

## A second pool

To add a pool beside an existing one (a bigger node type for heavier work, or a different sandbox class), run the automation again with a new `pool` name, and with `substrate` and `installKarpenter` turned off so it reuses what's installed. The **devbox** automation gives the pool its own runner, which appears as a separate devbox in Console.

## Next step

Once the runner is up, it registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
