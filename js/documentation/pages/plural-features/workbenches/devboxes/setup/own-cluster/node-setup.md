---
title: Devbox node setup
description: The disk preparation DaemonSet that readies each devbox node's data disk and block slots before sandboxes run on it
---

## Overview

Sandboxes keep their data under `/var/lib/ate` on each devbox node, which should be a fast data disk rather than the boot disk: the nodes' local NVMe, or an extra cloud disk attached to each node. A DaemonSet, `devbox-disk-prep`, prepares that disk on every devbox node. When a node first boots, it:

1. finds the unpartitioned, unformatted disks whose model matches the cloud's local NVMe (or on AWS with network disks, the extra EBS volume),
2. builds an mdadm RAID0 when there are several, formats it XFS (label `ate-data`, mounted with `prjquota` so per-instance project quotas are possible) and mounts it at `/var/lib/ate`,
3. creates the node's device-mapper block slots, which instances' home disks are mapped onto (`--block-slots=auto`: as many as the node's CSI driver can attach, up to 128),
4. removes the node's `plural.sh/devbox-disk` taint and labels it `plural.sh/devbox-disk-ready=true`.

After a reboot it only reassembles and remounts the disk, and recreates the block slots. Disks are claimed on a node's first boot only, so CSI volumes attached later (devbox homes, for example) are never touched.

Agent Substrate's node agent doesn't tolerate the `plural.sh/devbox-disk` taint, so it never writes to the boot disk before the data disk is mounted. Substrate's workers do tolerate it, so the autoscaler can size the pool from its template. A pod that started before the mount would keep writing to the boot disk directory the mount hides, so after each mount the DaemonSet deletes the node's pods that mount `/var/lib/ate` from the host and started before it, and their controllers recreate them on the data disk.

## The DaemonSet

Deploy it to the devbox nodes as part of the pool's service, in its own namespace:

```yaml
apiVersion: v1
kind: ServiceAccount
metadata:
  name: devbox-disk-prep-devbox
  namespace: devbox-nodes
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: devbox-disk-prep-devbox
rules:
  # lifts the node's disk taint and labels it ready
  - apiGroups: [""]
    resources: ["nodes"]
    verbs: ["get", "update"]
  # restarts pods on the node that started before /var/lib/ate was mounted
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["list", "delete"]
  # sizes the block slots from the node's CSI attach limit
  - apiGroups: ["storage.k8s.io"]
    resources: ["csinodes"]
    verbs: ["get"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: devbox-disk-prep-devbox
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: devbox-disk-prep-devbox
subjects:
  - kind: ServiceAccount
    name: devbox-disk-prep-devbox
    namespace: devbox-nodes
---
apiVersion: apps/v1
kind: DaemonSet
metadata:
  name: devbox-disk-prep-devbox
  namespace: devbox-nodes
spec:
  selector:
    matchLabels:
      app.kubernetes.io/name: devbox-disk-prep
      app.kubernetes.io/instance: devbox
  updateStrategy:
    type: RollingUpdate
    rollingUpdate:
      maxUnavailable: 25%
  template:
    metadata:
      labels:
        app.kubernetes.io/name: devbox-disk-prep
        app.kubernetes.io/instance: devbox
    spec:
      serviceAccountName: devbox-disk-prep-devbox
      priorityClassName: system-node-critical
      nodeSelector:
        plural.sh/devbox-pool: devbox
      tolerations:
        - operator: Exists
      containers:
        - name: disk-prep
          image: ghcr.io/pluralsh/agent-harness-base:<operator version>
          command: ["/devbox-disk-prep", "--block-slots=auto"]
          env:
            - name: NODE_NAME
              valueFrom:
                fieldRef:
                  fieldPath: spec.nodeName
            - name: DISK_MODEL
              value: "Instance Storage"
          securityContext:
            privileged: true
            runAsUser: 0
            runAsGroup: 0
          readinessProbe:
            exec:
              command: ["test", "-f", "/tmp/ready"]
            periodSeconds: 10
          resources:
            requests:
              cpu: 10m
              memory: 32Mi
            limits:
              memory: 128Mi
          volumeMounts:
            - name: host
              mountPath: /host
              mountPropagation: Bidirectional
            - name: dev
              mountPath: /dev
      volumes:
        - name: host
          hostPath:
            path: /
        - name: dev
          hostPath:
            path: /dev
```

* `devbox-disk-prep` ships in the `agent-harness-base` image; use the tag of your deployment operator's release.
* It tolerates every taint, so it runs on devbox nodes before their disk taint is lifted, and it's privileged with the host's root and `/dev` mounted, to find, format and mount disks. `mountPropagation: Bidirectional` makes its mount visible to the host.
* `--block-slots=auto` waits up to two minutes for the node's CSI driver to report its attach limit, reading the node's `CSINode`. Without that permission, or without a report, it creates 16 slots, and instances past that can't attach their homes. A number (`--block-slots=32`) sets the count instead.
* Give each pool its own DaemonSet, named after the pool and selecting its `plural.sh/devbox-pool` label.

## DISK_MODEL

`DISK_MODEL` matches the disks to claim by their model:

| Disks | `DISK_MODEL` |
|---|---|
| AWS local NVMe (instance types with a `d`, such as `c8id`) | `Instance Storage` |
| AWS network disk (the extra EBS volume in the `EC2NodeClass`) | `Elastic Block Store` |
| GCP local SSD | `^nvme_card$` |
| Azure local NVMe (Lsv3) | `NVMe Direct Disk` |

## Next step

With the [node pool](/plural-features/workbenches/devboxes/setup/own-cluster), node setup, [Agent Substrate](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate) and a [DevboxRunner](/plural-features/workbenches/devboxes/setup/own-cluster/devbox-runner) in place, the runner registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
