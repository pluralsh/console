---
title: Devbox nodes on AKS
description: A devbox node pool on AKS with node auto-provisioning (managed Karpenter), or with fixed AKS node pools
---

## Overview

On AKS, devbox nodes come from **node auto-provisioning** (NAP), AKS's managed Karpenter, which creates nodes as Agent Substrate's workers need them. Fixed AKS node pools are the alternative, scaled by the cluster autoscaler.

Azure has no nested virtualization switch: the VM size brings it, and Trusted Launch takes it away. With a nested virtualization size and Trusted Launch off, a pool can run the `microvm` sandbox class as well as `gvisor`.

## Prerequisites

* **Node auto-provisioning on the cluster**, for the NAP setup. It needs Azure CNI without Calico, and a managed cluster identity. Plural's `plural up` configuration registers the `AllowClusterAutoscalerAndNAP` feature and sets the cluster's node provisioning profile to `mode = "Auto"`.
* **The Azure Disk CSI driver and the snapshot controller**, for devbox homes (`storage_profile_disk_driver_enabled` and `storage_profile_snapshot_controller_enabled` on an `azurerm_kubernetes_cluster`).
* **A storage account with a container for snapshots**, and federated identities for Agent Substrate's service accounts. See [Agent Substrate](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate#object-store).

## VM sizes

Pick VM sizes that support nested virtualization: the Dv5, Ev5 or Lsv3 series. Lsv3 sizes (such as `Standard_L16s_v3`) bring local NVMe disks for sandboxes; others (such as `Standard_D16s_v5`) use a managed data disk. `plural up` uses `Standard_D8s_v5`.

## Node auto-provisioning

NAP takes Karpenter's `NodePool` with Azure's `AKSNodeClass`:

```yaml
apiVersion: karpenter.azure.com/v1beta1
kind: AKSNodeClass
metadata:
  name: devbox
spec:
  imageFamily: Ubuntu
  osDiskSizeGB: 250
  osDiskType: Managed
  # Trusted Launch takes nested virtualization away
  security:
    trustedLaunch:
      secureBoot: false
      vtpm: false
  tags:
    plural-devbox-pool: devbox
---
apiVersion: karpenter.sh/v1
kind: NodePool
metadata:
  name: devbox
spec:
  template:
    metadata:
      labels:
        plural.sh/devbox-pool: devbox
    spec:
      nodeClassRef:
        group: karpenter.azure.com
        kind: AKSNodeClass
        name: devbox
      taints:
        - key: ate.dev/sandboxClass
          value: gvisor                # or microvm
          effect: NoSchedule
      startupTaints:
        - key: plural.sh/devbox-disk
          value: pending
          effect: NoSchedule
      requirements:
        - key: kubernetes.io/arch
          operator: In
          values: ["amd64"]
        - key: karpenter.sh/capacity-type
          operator: In
          values: ["on-demand"]
        - key: node.kubernetes.io/instance-type
          operator: In
          values: ["Standard_L16s_v3"]
      # sandboxes are stateful between snapshots: never expire nodes, and give
      # Agent Substrate time to suspend instances when a node is drained
      expireAfter: Never
      terminationGracePeriod: 1h
  disruption:
    consolidationPolicy: WhenEmpty
    consolidateAfter: 15m
    budgets:
      - nodes: "10%"
  limits:
    cpu: "160"
```

* `security.trustedLaunch` must stay off, or the nodes lose nested virtualization.
* The label, taint and startup taint are the ones every devbox piece agrees on (see [Labels and taints](/plural-features/workbenches/devboxes/setup/own-cluster#labels-and-taints)).
* `expireAfter: Never` and `consolidationPolicy: WhenEmpty` keep NAP from replacing a node while instances run on it. `limits.cpu` caps the pool's size.

### With the Cilium dataplane

On a cluster with the Cilium dataplane, add the label NAP uses to account for the Cilium agent, and a startup taint that holds pods back until the agent is ready:

```yaml
spec:
  template:
    metadata:
      labels:
        plural.sh/devbox-pool: devbox
        kubernetes.azure.com/ebpf-dataplane: cilium
    spec:
      startupTaints:
        - key: plural.sh/devbox-disk
          value: pending
          effect: NoSchedule
        - key: node.cilium.io/agent-not-ready
          value: "true"
          effect: NoExecute
```

## Fixed node pools

Without NAP, give devboxes AKS node pools of their own, scaled by the cluster autoscaler. In Terraform, one pool per availability zone, since the cluster autoscaler isn't zone-aware and a worker pinned to its homes' zone could otherwise wait on a node in another:

```hcl
resource "azurerm_kubernetes_cluster_node_pool" "devbox" {
  for_each = toset(["1", "2", "3"])

  name                  = "devbox${each.key}"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = "Standard_D16s_v5"
  os_sku                = "Ubuntu"
  zones                 = [each.key]

  # zones start empty; the runner's minReplicas and maxReplicas bound the
  # workers across zones, so a per-zone minimum would keep idle nodes everywhere
  auto_scaling_enabled = true
  min_count            = 0
  max_count            = 10
  node_count           = 0

  node_labels = {
    "plural.sh/devbox-pool" = "devbox"
  }
  node_taints = [
    "ate.dev/sandboxClass=gvisor:NoSchedule",
    "plural.sh/devbox-disk=pending:NoSchedule",
  ]
}
```

The pools carry the sandbox and disk taints from the start. The [node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup) DaemonSet removes the disk taint from each node once its disks are ready.

## Next step

With the pool, [node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup), [Agent Substrate](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate) and a [DevboxRunner](/plural-features/workbenches/devboxes/setup/own-cluster/devbox-runner) in place, the runner registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
