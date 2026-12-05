---
title: Run devboxes on your own device
description: Turn a Linux machine, a Jetson or a Mac mini into a devbox runner with plural devbox up
---

## Overview

`plural devbox up` turns a single machine into a devbox device: a one-node cluster that runs devbox instances for your Plural Console. It suits a spare workstation, a Jetson, a home lab server or a Mac mini, where a cloud cluster would be more than you need.

One command:

1. starts a single-node k3s cluster from the k3s binary already on the machine (or uses an existing cluster with `--existing-cluster`)
2. checks the node can run devboxes, and whether it can run microVMs
3. registers the cluster in Console, in a project of its own, and installs the deployment operator
4. deploys Agent Substrate, with RustFS as its object store, and a first `DevboxRunner` sized to the machine

The CLI never downloads or installs k3s or any other binary. When something is missing, it says what to install and how. Running `up` again resumes an interrupted setup.

## Requirements

| What | Needed |
|---|---|
| Operating system | Linux with systemd as PID 1 and cgroup v2. On a Jetson, JetPack 6 or newer. On macOS, see [macOS](#macos). |
| k3s | The k3s binary, 1.37 or newer. 1.37 serves the pod certificate APIs Agent Substrate uses without feature gates. Install only the binary; the CLI runs it as its own service. |
| Memory | 6 GiB at least, 12 GiB or more recommended. Agent Substrate takes about 2 GiB, and each devbox 2 to 4 GiB. |
| Disk | 30 GiB free at least. Images, snapshots and caches grow with use, and each devbox can take about twice its disk size (its home, plus Docker's images and containers inside it), plus its snapshots. |
| microVM sandbox | `/dev/kvm`. Without it, devboxes run in the gVisor sandbox. |
| Privileges | `sudo` for the few steps that need root. Run the CLI as your own user, not as root. |
| Console | A login to Console (`plural login`, or `PLURAL_CONSOLE_URL` and `PLURAL_CONSOLE_TOKEN`). Creating a project needs a Console admin, because only admins can allow agent workloads in a project. |

To install k3s without enabling its own service:

```sh
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=v1.37.2+k3s1 INSTALL_K3S_SKIP_ENABLE=true INSTALL_K3S_SKIP_START=true sh -
```

See the [k3s installation docs](https://docs.k3s.io/installation) for other ways to install it.

## Set up a device

```sh
plural devbox up
```

`up` checks the machine before starting anything, and the node before registering it, through a short-lived probe pod. Every failed check says how to fix it. It lists the steps it runs with `sudo` and asks before running them. `--print-root-steps` prints the exact commands instead, and `--yes` skips the question. It then waits for the runner to become ready (`--wait`, 20 minutes by default; `0` doesn't wait).

Once the runner is ready, the device's devbox appears in Console and you can start instances on it.

### What it creates

| Where | What |
|---|---|
| The machine | The `plural-devbox-k3s.service` systemd unit, its config in `/etc/plural-devbox` and its data in `/var/lib/plural-devbox`. It leaves an existing k3s install's own config and service alone, but two clusters can't run on one machine at once. |
| Your home | `~/.plural/devbox.yml`, which records the setup so later commands resume and clean up only what the CLI created, and `~/.plural/devbox-kubeconfig`, the kubeconfig every `plural devbox` command uses. The state file holds no tokens, but the kubeconfig is the cluster's admin credential, and since k3s runs as root, it gives root on the machine: keep it to yourself. |
| Console | A project named `devbox-<hostname>-<id>` with agent workloads allowed, the cluster registration (tagged `plural.sh/devbox: byod`), the project's `devbox-substrate-<project>` global service with Agent Substrate, and a `devbox-runner-default` service for the runner. |
| The cluster | The deployment operator, Agent Substrate in `ate-system`, and the runner in `plrl-devbox`. |

### Choosing the project and name

Each device gets a project of its own by default. To group devices, give them the same project:

```sh
plural devbox up --project platform-devboxes
```

An existing project is reused if it allows agent workloads; only a Console admin can turn that on. Agent Substrate is a global service of the project, so every device in it shares one definition, while each device keeps its own runners. Anyone who can write to the project can change that service, and the deployment operator runs it with cluster-admin, so they can run anything on every device in the project, as root: share a project only with people you'd give that to. `--name` sets the cluster's handle in Console, which defaults to the default project name.

A device keeps its project and name: `up` refuses a different `--project` or `--name` later. Run `plural devbox down` first to move a device.

### Sandbox and sizing

With `--sandbox auto`, the default, devboxes run in microVMs when the node has `/dev/kvm`, and in gVisor otherwise. Set `--sandbox microvm` or `--sandbox gvisor` to choose. A runner's sandbox can't change later; add another runner instead.

The CLI sizes the runner to the machine. Each devbox gets 2 CPUs (fewer on small devices), 4 GiB of memory (2 GiB when 4 doesn't fit) and 20 GiB of disk by default (Docker's images and containers inside the devbox get the same size again), and the runner runs as many devboxes at once as fit next to Agent Substrate. Override this with `--cpu`, `--memory`, `--disk` and `--max-instances`.

Other runner settings:

* `--agent`: the coding agents devboxes offer (`claude`, `codex`, `opencode`, `gemini`, `pi`); repeat the flag for more, and the first is the default
* `--image`: the environment image, `ghcr.io/pluralsh/devbox-fat` by default
* `--scm-connection`: a Console SCM connection devboxes may use for git credentials; repeatable

Devbox homes are stored as snapshots in RustFS on the node's disk, so they share that disk and go with it.

## Runners

A device can run several runners, for example one per team or image, on its single cluster. The first runner takes every devbox slot the node has unless the first `up` caps it, so leave room for the others:

```sh
plural devbox up --max-instances 1
plural devbox runner add frontend --agent codex --memory 2Gi
plural devbox status
plural devbox runner remove frontend
```

`runner add` sizes the new runner to what the other runners leave on the node, and fails, saying what's left, when it doesn't fit. Later changes to a runner's settings are made on its service in Console.

## Existing clusters

To use a cluster you already run instead of the CLI's k3s:

```sh
plural devbox up --existing-cluster --kubeconfig ~/.kube/config --context my-cluster
```

The cluster must run Kubernetes 1.37 or newer, have one node for devboxes, and not run a Plural deployment operator for another registration already: `up` refuses it, since registering it would replace that operator. The CLI copies that context into `~/.plural/devbox-kubeconfig` and never uses your default kubeconfig. If the cluster's admission policy rejects the host probe, add `--skip-checks` and set `--sandbox` explicitly.

`down` never deletes an existing cluster; `down --purge` removes the deployment operator `up` installed on it.

## macOS

k3s doesn't run on macOS directly. Run it in a [Lima](https://lima-vm.io) VM with Kubernetes 1.37 or newer, then set the device up against the VM's kubeconfig:

```sh
limactl start template://k3s
plural devbox up --existing-cluster --kubeconfig ~/.lima/k3s/copied-from-guest/kubeconfig.yaml
```

## Status and removal

```sh
plural devbox status   # the setup, its runners and their state
plural devbox stop     # stop the k3s cluster to free its CPU and memory, keeping its data
plural devbox start    # start it again; Console reconnects and the runners come back
plural devbox down     # remove the device from Console, keeping its cluster
plural devbox down --purge  # also stop and delete the k3s cluster and all devbox data
```

`stop` and `start` manage the k3s cluster `up` started; with `--existing-cluster`, stop and start that cluster the way you run it. `stop` doesn't suspend running devboxes, so suspend the ones you're using in Console first. A stopped cluster stays off after a reboot until `start`, and Console shows the device as disconnected meanwhile. `down` without `--purge` needs the cluster running, since Console removes its services through it.

Suspend or delete the device's devboxes in Console before `down`: removing a runner waits up to 30 minutes for its running devboxes to suspend.

`down` deletes the device's runners, the project's Agent Substrate when this device created it and no other device uses it, the cluster's registration, and the project when the CLI created it. Without `--purge`, Console has the cluster's agent delete its services first, and `down` waits for that; if it takes longer, run `down` again to finish. The cluster keeps running, and `plural devbox up` registers it again.

For the k3s cluster `up` started, `down --purge` also deletes Agent Substrate's data in `/var/lib/ate`. When another k3s, RKE2 or kubelet is installed, or another Kubernetes API server is listening on the machine, it leaves that data, the pod mounts and the network rules to the other cluster, and prints the commands that remove the data and mounts if that cluster doesn't need them.

A project's Agent Substrate service, and with it the project, stays while any device uses it, including when the device that created it leaves first. Delete them in Console once the project's last device is gone.

A machine runs one devbox cluster, which belongs to the user who set it up: another user's `up` and `down --purge` refuse it.

## Troubleshooting

* **WSL.** Enable systemd (`[boot]` `systemd=true` in `/etc/wsl.conf`, then `wsl --shutdown`). Docker Desktop's WSL integration mounts `/Docker/host` with options the kubelet can't parse; `up` detects it and asks you to run `sudo umount /Docker/host`. WSL's disk is a virtual disk on a Windows drive, so the free space Linux reports is misleading, and WSL crashes when that drive fills up: keep 20 GB or more free on the drive itself.
* **Network exposure.** The cluster's API server (6443) and kubelet (10250) listen on every interface, and both require authentication. On a shared network, firewall them from other machines.
* **Another Kubernetes on the machine.** A running k3s, RKE2 or kubelet uses the ports and network setup the device cluster needs. Stop it, or use it with `--existing-cluster`.

## Next step

Once `up` finishes, the device's runner registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
