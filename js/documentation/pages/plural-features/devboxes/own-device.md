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
| Disk | 30 GiB free at least. Images, snapshots and caches grow with use. |
| microVM sandbox | `/dev/kvm`. Without it, devboxes run in the gVisor sandbox. |
| Privileges | `sudo` for the few steps that need root. Run the CLI as your own user, not as root. |
| Console | A login to Console (`plural login`, or `PLURAL_CONSOLE_URL` and `PLURAL_CONSOLE_TOKEN`). Creating a project needs a Console admin, because only admins can allow agent workloads in a project. |

To install k3s without enabling its own service:

```sh
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=v1.37.2+k3s1 INSTALL_K3S_SKIP_ENABLE=true INSTALL_K3S_SKIP_START=true sh -
```

See the [k3s installation docs](https://docs.k3s.io/installation) for other ways to install it.

## Set up a device

Check the machine first. `check` changes nothing:

```sh
plural devbox check
```

Then set it up:

```sh
plural devbox up
```

`up` lists the steps it runs with `sudo` and asks before running them. `--print-root-steps` prints the exact commands instead, and `--yes` skips the question. It then waits for the runner to become ready (`--wait`, 20 minutes by default; `0` doesn't wait).

Once the runner is ready, the device's devbox appears in Console and you can start instances on it.

### What it creates

| Where | What |
|---|---|
| The machine | The `plural-devbox-k3s.service` systemd unit, its config in `/etc/plural-devbox` and its data in `/var/lib/plural-devbox`. It leaves an existing k3s install's own config and service alone, but two clusters can't run on one machine at once. |
| Your home | `~/.plural/devbox.yml`, which records the setup so later commands resume and clean up only what the CLI created, and `~/.plural/devbox-kubeconfig`, the kubeconfig every `plural devbox` command uses. Neither holds tokens. |
| Console | A project named `devbox-<hostname>-<id>` with agent workloads allowed, the cluster registration (tagged `plural.sh/devbox: byod`), the project's `devbox-substrate-<project>` global service with Agent Substrate, and a `devbox-runner-default` service for the runner. |
| The cluster | The deployment operator, Agent Substrate in `ate-system`, the runner in `plrl-devbox`, and the `kube-system/plural-devbox` ConfigMap, which records which Console and project the cluster is set up for. |

### Choosing the project and name

Each device gets a project of its own by default. To group devices, give them the same project:

```sh
plural devbox up --project platform-devboxes
```

An existing project is reused. Agent Substrate is a global service of the project, so every device in it shares one definition, while each device keeps its own runners. `--name` sets the cluster's handle in Console, which defaults to the default project name.

A device keeps its project and name: `up` refuses a different `--project` or `--name` later. Run `plural devbox down` first to move a device.

### Sandbox and sizing

With `--sandbox auto`, the default, devboxes run in microVMs when the node has `/dev/kvm`, and in gVisor otherwise. Set `--sandbox microvm` or `--sandbox gvisor` to choose. A runner's sandbox can't change later; add another runner instead.

The CLI sizes the runner to the machine. Each devbox gets 2 CPUs, 4 GiB of memory and 20 GiB of disk by default, 2 GiB of memory when 4 doesn't fit, and the runner runs as many devboxes at once as fit next to Agent Substrate. Override this with `--cpu`, `--memory`, `--disk` and `--max-instances`.

Other runner settings:

* `--agent`: the coding agents devboxes offer (`claude`, `codex`, `opencode`, `gemini`, `pi`); repeat the flag for more, and the first is the default
* `--image`: the environment image, `ghcr.io/pluralsh/devbox-fat` by default
* `--scm-connection`: a Console SCM connection devboxes may use for git credentials; repeatable

Devbox homes are stored as snapshots in RustFS on the node's disk, so they share that disk and go with it.

## Runners

A device can run several runners, for example one per team or image, on its single cluster:

```sh
plural devbox runner add frontend --agent codex --memory 2Gi
plural devbox runner list
plural devbox runner remove frontend
```

`runner add` sizes the new runner to what the other runners leave on the node, and fails, saying what's left, when it doesn't fit. Later changes to a runner's settings are made on its service in Console.

## Existing clusters

To use a cluster you already run instead of the CLI's k3s:

```sh
plural devbox up --existing-cluster --kubeconfig ~/.kube/config --context my-cluster
```

The cluster must run Kubernetes 1.37 or newer and have one node for devboxes. The CLI copies that context into `~/.plural/devbox-kubeconfig` and never uses your default kubeconfig. If the cluster's admission policy rejects the host probe, add `--skip-checks` and set `--sandbox` explicitly.

`down` never deletes an existing cluster.

## macOS

k3s doesn't run on macOS directly. Run it in a [Lima](https://lima-vm.io) VM with Kubernetes 1.37 or newer, then set the device up against the VM's kubeconfig:

```sh
limactl start template://k3s
plural devbox up --existing-cluster --kubeconfig ~/.lima/k3s/copied-from-guest/kubeconfig.yaml
```

## Status and removal

```sh
plural devbox status   # the setup, its runners and their state
plural devbox down     # remove the device from Console, keeping its cluster
plural devbox down --purge  # also stop and delete the k3s cluster and all devbox data
```

`down` deletes the device's runners, its cluster registration, the project's Agent Substrate when no other device uses it, and the project when the CLI created it and it's empty. Without `--purge`, the cluster keeps running, and `plural devbox up` registers it again.

## Troubleshooting

* **WSL.** Enable systemd (`[boot]` `systemd=true` in `/etc/wsl.conf`, then `wsl --shutdown`). Docker Desktop's WSL integration mounts `/Docker/host` with options the kubelet can't parse; `up` detects it and asks you to run `sudo umount /Docker/host`. WSL's disk is a virtual disk on a Windows drive, so the free space Linux reports is misleading, and WSL crashes when that drive fills up: keep 20 GB or more free on it.
* **A cluster that's already set up.** `up` refuses a cluster set up for another Console, project or name, because registering it again would replace that setup's deployment operator. Run `plural devbox down` where it was set up. If the cluster is this machine's own and only its name changed (for example, after losing `~/.plural/devbox.yml` and renaming the host), `up` suggests the `--name` to reuse.
* **Another Kubernetes on the machine.** A running k3s, RKE2 or kubelet uses the ports and network setup the device cluster needs. Stop it, or use it with `--existing-cluster`.
