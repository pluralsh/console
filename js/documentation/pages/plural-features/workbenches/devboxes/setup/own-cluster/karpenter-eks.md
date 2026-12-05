---
title: Devbox nodes with Karpenter on EKS
description: The Karpenter EC2NodeClass, NodePool and NodeOverlay for a devbox node pool on EKS, with nested virtualization
---

## Overview

On EKS, Karpenter provisions devbox nodes. It's the only way to run the `microvm` sandbox class there: EKS managed node groups drop the launch template's nested virtualization CPU option, so they can only run `gvisor`.

This page walks through the three Karpenter resources a devbox pool needs. Apply them to the cluster as a Plural service, beside the [node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup) DaemonSet.

## Prerequisites

* **Karpenter 1.13 or newer**, the first release whose `EC2NodeClass` can turn on nested virtualization (`cpuOptions.nestedVirtualization`), with the `nodeOverlay` feature gate on (`settings.featureGates.nodeOverlay: true` in the chart's values).
* **A node IAM role** for devbox nodes, with an EKS access entry, and Karpenter's controller allowed to pass it (`iam:PassRole`). The service catalog names it `<cluster>-devbox-<pool>`.
* **EKS authentication mode `API` or `API_AND_CONFIG_MAP`**, so the node role's access entry works. A cluster on `CONFIG_MAP` alone can't use access entries.
* **The `aws-ebs-csi-driver` add-on and the `snapshot-controller` add-on**, for devbox homes. Plural's `plural up` configuration sets the EBS CSI driver's `node.tolerateAllTaints = true`, because its node plugin mounts devbox homes on devbox nodes, which carry the sandbox and disk taints.
* **The `eks-pod-identity-agent` add-on**, if Agent Substrate reaches its snapshot bucket through EKS Pod Identity.

## Instance types

Pick one or more instance types that support nested virtualization: the 7th and 8th generation Intel families (`*7i`, `*8i`, `i7i`, `x8i`). Types with local NVMe (the `d` variants, such as `c8id.4xlarge` or `m8id.4xlarge`) give sandboxes fast local disks; others (such as `c8i.4xlarge`) need an EBS data disk on each node. `plural up` uses `m7i.2xlarge`.

The `gvisor` sandbox class snapshots instances for one CPU model, so give a gVisor pool a single instance type.

## EC2NodeClass

The node class sets the AMI, the node role, the network, and turns on nested virtualization:

```yaml
apiVersion: karpenter.k8s.aws/v1
kind: EC2NodeClass
metadata:
  name: devbox
spec:
  amiSelectorTerms:
    - alias: al2023@latest
  role: <cluster>-devbox-devbox        # the devbox node role
  subnetSelectorTerms:
    - id: subnet-0123456789abcdef0     # the cluster's private subnets
  securityGroupSelectorTerms:
    - id: sg-0123456789abcdef0         # the cluster's node security group
  cpuOptions:
    nestedVirtualization: enabled
  metadataOptions:
    httpEndpoint: enabled
    httpTokens: required
    httpPutResponseHopLimit: 1
  blockDeviceMappings:
    - deviceName: /dev/xvda
      ebs:
        volumeSize: 250Gi
        volumeType: gp3
        encrypted: true
        deleteOnTermination: true
    # only for instance types without local NVMe: a data disk for sandboxes
    - deviceName: /dev/xvdb
      ebs:
        volumeSize: 200Gi
        volumeType: gp3
        iops: 6000
        throughput: 500
        encrypted: true
        deleteOnTermination: true
  tags:
    plural.sh/devbox-pool: devbox
```

* `cpuOptions.nestedVirtualization: enabled` is what lets the `microvm` sandbox class run.
* `httpPutResponseHopLimit: 1` keeps pods, sandboxes included, from reaching the instance metadata service and the node role's credentials.
* The second disk is for instance types without local NVMe. With local NVMe, leave it out: the [node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup) DaemonSet finds and formats the local disks instead.

## NodePool

The node pool labels and taints devbox nodes, and keeps them from being consolidated while instances run on them:

```yaml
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
        group: karpenter.k8s.aws
        kind: EC2NodeClass
        name: devbox
      taints:
        - key: ate.dev/sandboxClass
          value: microvm               # or gvisor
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
          values: ["c8id.4xlarge", "m8id.4xlarge"]
      expireAfter: Never
      terminationGracePeriod: 1h
  disruption:
    consolidationPolicy: WhenEmpty
    consolidateAfter: 15m
    budgets:
      - nodes: "10%"
  limits:
    cpu: "1000"
```

* The label, taint and startup taint are the ones every devbox piece agrees on (see [Labels and taints](/plural-features/workbenches/devboxes/setup/own-cluster#labels-and-taints)).
* `expireAfter: Never` and `consolidationPolicy: WhenEmpty` keep Karpenter from replacing a node while instances run on it. The [DevboxRunner](/plural-features/workbenches/devboxes/setup/own-cluster/devbox-runner) also annotates its worker pods with `karpenter.sh/do-not-disrupt: "true"` (`spec.workerPool.podAnnotations`).
* `limits.cpu` caps the pool's size.

## NodeOverlay

Agent Substrate's node agent advertises an `ate.dev/kvm` resource on nodes that can run microVMs. Until the pool's first node is up, no node advertises it, and Karpenter wouldn't know this pool provides it. The overlay tells Karpenter that the pool's nodes will:

```yaml
apiVersion: karpenter.sh/v1alpha1
kind: NodeOverlay
metadata:
  name: devbox-kvm
spec:
  requirements:
    - key: karpenter.sh/nodepool
      operator: In
      values: ["devbox"]
  capacity:
    ate.dev/kvm: "4096"
```

This is why Karpenter needs the `nodeOverlay` feature gate.

## Next step

With the pool, [node setup](/plural-features/workbenches/devboxes/setup/own-cluster/node-setup), [Agent Substrate](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate) and a [DevboxRunner](/plural-features/workbenches/devboxes/setup/own-cluster/devbox-runner) in place, the runner registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
