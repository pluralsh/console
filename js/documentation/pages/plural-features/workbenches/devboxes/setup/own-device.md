---
title: Run devboxes on your own device
description: Turn a Linux machine, a Jetson or a Mac mini into a devbox runner with plural devbox up
---

## Overview

`plural devbox up` turns a single machine into a devbox device: a one-node cluster that runs devbox instances for your Plural Console. It suits a spare workstation, a Jetson, a home lab server or a Mac mini, where a cloud cluster would be more than you need.

Devices join a project set up through the service catalog, so what runs on them lives in Git. Once that project exists, one command on each device:

1. starts a single-node k3s cluster from the k3s binary already on the machine (or uses an existing cluster with `--existing-cluster`)
2. checks the node can run devboxes, and whether it can run microVMs
3. sizes the device's default runner to the machine
4. registers the cluster in the project, with those sizes, and installs the deployment operator

Console then deploys the project's Agent Substrate, with RustFS as its object store, and the default `DevboxRunner`.

The CLI never downloads or installs k3s or any other binary. When something is missing, it says what to install and how. Running `up` again resumes an interrupted setup.

## Requirements

| What | Needed |
|---|---|
| Operating system | Linux with systemd as PID 1 and cgroup v2. On a Jetson, JetPack 6 or newer. On macOS, see [macOS](#macos). |
| k3s | The k3s binary, 1.37 or newer. 1.37 serves the pod certificate APIs Agent Substrate uses without feature gates. Install only the binary; the CLI runs it as its own service. |
| Memory | 6 GiB at least, 12 GiB or more recommended. The CLI keeps 3 GiB for k3s, Agent Substrate, Postgres, RustFS and the deployment operator, and each devbox takes 2 to 4 GiB. |
| Disk | 35 GiB free under `/var/lib/ate` at least, for one gVisor devbox at the default sizes. One microVM devbox needs 85 GiB (see [Sandbox and sizing](#sandbox-and-sizing)), and images, snapshots and caches grow with use. |
| microVM sandbox | `/dev/kvm`. Without it, devboxes run in the gVisor sandbox. |
| Privileges | `sudo` for the few steps that need root. Run the CLI as your own user, not as root. |
| Console | A login to Console (`plural login`, or `PLURAL_CONSOLE_URL` and `PLURAL_CONSOLE_TOKEN`), and a project set up for devices (see [Set up the project](#set-up-the-project)). |

To install k3s without enabling its own service:

```sh
curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION=v1.37.2+k3s1 INSTALL_K3S_SKIP_ENABLE=true INSTALL_K3S_SKIP_START=true sh -
```

See the [k3s installation docs](https://docs.k3s.io/installation) for other ways to install it.

## Set up the project

In Console's service catalog, open the `devbox` catalog's `devbox-device` entry and fill in the project's name and the default coding agent (devboxes offer all of `claude`, `codex`, `opencode`, `gemini` and `pi`). Chart versions come from the catalog. Devboxes use Console's default SCM connection for git credentials and pull requests. Under the advanced settings you can set a custom devbox image, and the SCM connections to use instead, one per git host or identity. All of these can be changed later in the files. It opens a PR on your management repository with:

| File | What |
|---|---|
| `bootstrap/apps/devbox-device/<project>/project.yaml` | The project, with agent workloads allowed, which devbox runners are. |
| `bootstrap/apps/devbox-device/<project>/substrate.yaml` | The `devbox-substrate-<project>` global service, which deploys Agent Substrate to every device in the project. |
| `bootstrap/apps/devbox-device/<project>/runner.yaml` | The `devbox-runner-<project>` global service, which deploys each device's default runner. |
| `helm/devbox-device/<project>/` | Their Helm values. `runner-device.yaml.liquid` takes each device's sizes from its cluster metadata, which `up` writes. |

Merge it, and once the controller has created the project, devices can join it. Later changes, such as chart upgrades, other agents or images, or Agent Substrate's values, are PRs to these files, and reach every device in the project.

Agent Substrate runs with cluster-admin on every device in the project, and the runner's values decide what devboxes run: anyone who can change these files, or write to the project in Console, can run anything on the project's devices, as root. Keep write access to them to people you'd give that to.

## Set up a device

```sh
plural devbox up --project <project>
```

Without `--project`, `up` lists the projects set up for devices that you can read and asks which one to join. Without a terminal to ask in, as in scripts, `--project` is required. `up` checks the machine before starting anything, and the node before registering it, through a short-lived probe pod. Every failed check says how to fix it. It lists the steps it runs with `sudo` and asks before running them. `--print-root-steps` prints the exact commands instead, and `--yes` skips the question. It then waits for the runner to become ready (`--wait`, 20 minutes by default, and `0` doesn't wait).

Once the runner is ready, the device's devbox appears in Console and you can start instances on it.

### What it creates

| Where | What |
|---|---|
| The machine | The `plural-devbox-k3s.service` systemd unit, its config in `/etc/plural-devbox` and its data in `/var/lib/plural-devbox`. It leaves an existing k3s install's own config and service alone, but two clusters can't run on one machine at once. |
| Your home | `~/.plural/devbox.yml`, which records the setup so later commands resume and clean up only what the CLI created, and `~/.plural/devbox-kubeconfig`, the kubeconfig every `plural devbox` command uses. The state file holds no tokens, but the kubeconfig is the cluster's admin credential, and since k3s runs as root, it gives root on the machine: keep it to yourself. |
| Console | The cluster registration, tagged `plural.sh/devbox: byod` and `plural.sh/devbox-runner: default` so the project's global services deploy to it, with the default runner's sizes in its metadata (`devbox.runner`). |
| The cluster | The deployment operator. Console then deploys Agent Substrate in `ate-system` and the default runner in `plrl-devbox`. |

### Choosing the name

`--name` sets the cluster's handle in Console, `devbox-<hostname>-<id>` by default. A device keeps its project and name: `up` refuses a different `--project` or `--name` later. Run `plural devbox down` first to move a device.

### Sandbox and sizing

With `--sandbox auto`, the default, devboxes run in microVMs when the node has `/dev/kvm`, and in gVisor otherwise. Set `--sandbox microvm` or `--sandbox gvisor` to choose. A runner's sandbox can't change later; add another runner instead.

The CLI sizes the default runner to the machine and writes the sizes into the cluster's metadata, where the project's runner global service reads them. Re-running `up` keeps the sizes and `--max-instances` it recorded, and changes the ones you pass flags for. Each devbox gets 2 CPUs (fewer on small devices), 4 GiB of memory (2 GiB when 4 doesn't fit) and 20 GiB of disk by default (Docker's images and containers inside the devbox get the same size again), and the runner runs as many devboxes at once as fit next to Agent Substrate. Override this with `--cpu`, `--memory`, `--disk` and `--max-instances`.

Disk counts too. The host probe measures the free space where Agent Substrate keeps its data (`/var/lib/ate`), and the runner gets that space less what the device's other runners have budgeted. The operator keeps 20% of it for images and staging, and budgets each devbox its home, a memory-sized snapshot for itself and one for a suspended devbox, and in a microVM, Docker's disk image once while it runs and once more while it's suspended. A runner keeps its budget when you re-run `up`. Set `--disk-budget` to choose it yourself. It's required without the host probe (`--skip-checks`).

The default runner's agents, image and SCM connections come from the project's catalog files. For other runners, `runner add` takes:

* `--agent`: the coding agents devboxes offer (`claude`, `codex`, `opencode`, `gemini`, `pi`); repeat the flag for more, and the first is the default
* `--image`: the environment image, `ghcr.io/pluralsh/devbox-fat` by default
* `--scm-connection`: a Console SCM connection devboxes may use for git credentials; repeatable
* `--runner-chart-version` and `--charts-url`: the devbox-runner chart's version and repository

`up` ignores these flags with a warning: the catalog's files set them for the default runner.

Devbox homes are stored as snapshots in RustFS on the node's disk, so they share that disk and go with it.

## Runners

A device can run several runners, for example one per team or image, on its single cluster. The default runner takes every devbox slot and all the free disk the node has unless `up` caps them, so leave room for the others:

```sh
plural devbox up --project <project> --max-instances 1 --disk-budget 100Gi
plural devbox runner add frontend --agent codex --memory 2Gi
plural devbox status
plural devbox runner remove frontend
```

`runner add` sizes the new runner to what the other runners leave on the node, and fails, saying what's left, when it doesn't fit. Later changes to an added runner's settings are made on its service in Console. The name `default` is the catalog's runner, which `runner remove` leaves to `down`.

### Shared settings

Devices in one project can share their runner settings, so each one doesn't repeat them:

```sh
plural devbox defaults set --agent codex --agent claude --image ghcr.io/acme/devbox:1 --memory 8Gi
plural devbox defaults get
```

`up` and `runner add` on any device of the project then use them where no flag is given, and flags still win. They cover each devbox's CPU, memory and disk, and for runners `runner add` creates, the agents, the image and the SCM connections. How many devboxes run at once, the disk budget and the sandbox depend on the device and stay per device. `set` keeps the settings it isn't given, unless you add `--clear`. Runners that exist already keep their settings.

The settings live in a service context of the project, `devbox-runner-defaults-<project ID>`. Reading them needs read access to the project: without it, `up` and `runner add` warn and go on without them. Saving them needs write access. They're deleted with the project.

## Existing clusters

To use a cluster you already run instead of the CLI's k3s:

```sh
plural devbox up --existing-cluster --kubeconfig ~/.kube/config --context my-cluster
```

The cluster must run Kubernetes 1.37 or newer, have one node for devboxes, and not run a Plural deployment operator for another registration already: `up` refuses it, since registering it would replace that operator. The CLI copies that context into `~/.plural/devbox-kubeconfig` and never uses your default kubeconfig. If the cluster's admission policy rejects the host probe, add `--skip-checks` and set `--sandbox` and `--disk-budget` explicitly.

The CLI never deletes an existing cluster. See [Status and removal](#status-and-removal) for what `down` and `down --purge` leave behind.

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
plural devbox down --purge  # delete the CLI's k3s cluster or uninstall its operator on an existing cluster
```

`stop` and `start` manage the k3s cluster `up` started; with `--existing-cluster`, stop and start that cluster the way you run it. `stop` doesn't suspend running devboxes, so suspend the ones you're using in Console first. A stopped cluster stays off after a reboot until `start`, and Console shows the device as disconnected meanwhile. `down` without `--purge` needs the cluster running, since Console removes its services through it.

Suspend or delete the device's devboxes in Console before `down`: removing a runner waits up to 30 minutes for its running devboxes to suspend. Devboxes that Console has already ended don't hold it up.

`down` removes the device's runners (the default one by taking the `plural.sh/devbox-runner` tag off the cluster, so Console drains it) and the cluster's registration. Unless `--purge` is about to delete the CLI's own k3s cluster, `down` first waits for the runners to go and deletes Agent Substrate's SandboxConfigs while its controller still runs, since that controller clears their finalizer. When the machine can't reach the cluster, `down` stops there rather than have Console delete that controller first. Fix access and run it again, or, for a cluster that's gone for good, detach it in Console and then run `down`. Console then has the cluster's agent delete its services, and `down` waits for that. If either step takes longer than 5 minutes, run `down` again to finish.

The project and its global services stay for the project's other devices. To remove them, delete the project's files from your management repository.

### What stays after `down`

Without `--purge`, the CLI keeps the cluster, `~/.plural/devbox.yml` and `~/.plural/devbox-kubeconfig`. Run `plural devbox up` to register the device again.

The deployment operator stays installed and may keep calling Console. Once Console removes the registration, the operator can log `pingCluster` errors. You may also see the following resources.

* The `ate-system` namespace with completed hook pods
* Empty namespaces such as `plrl-devbox`, `plrl-telemetry-agent`, `rbac` and `podcertificate-controller-system`
* Custom resource definitions (CRDs) for `ate.dev` and `plural.sh`

### What `down --purge` removes

You can run `plural devbox down --purge` after `down`. It removes the local state file and the CLI's copy of the kubeconfig once cleanup finishes.

* **CLI-managed k3s.** Purge deletes the cluster and its data, including Agent Substrate's data in `/var/lib/ate`. If another k3s, RKE2 or kubelet is installed, or another Kubernetes API server is listening on the machine, the CLI leaves `/var/lib/ate`, the pod mounts and the network rules in place. It prints commands to remove the data and mounts if the other cluster doesn't need them.
* **Existing cluster.** Purge keeps the cluster and uninstalls the deployment operator only if the CLI recorded installing it for this device. Namespaces, hook pods and CRDs can remain. Check which workloads use them before removing anything manually.

A machine runs one devbox cluster, which belongs to the user who set it up: another user's `up` and `down --purge` refuse it.

## Troubleshooting

* **WSL.** Enable systemd (`[boot]` `systemd=true` in `/etc/wsl.conf`, then `wsl --shutdown`). Docker Desktop's WSL integration mounts `/Docker/host` with options the kubelet can't parse; `up` detects it and asks you to run `sudo umount /Docker/host`. WSL's disk is a virtual disk on a Windows drive, so the free space Linux reports is misleading, and WSL crashes when that drive fills up: keep 20 GB or more free on the drive itself.
* **`UnexpectedAdmissionError` on the worker pod.** When the device starts, the first microVM worker pod can fail admission because the KVM device plugin hasn't registered yet. Its Deployment replaces it, so you can ignore that one failed pod.
* **Network exposure.** The cluster's API server (6443) and kubelet (10250) listen on every interface, and both require authentication. On a shared network, firewall them from other machines.
* **Another Kubernetes on the machine.** A running k3s, RKE2 or kubelet uses the ports and network setup the device cluster needs. Stop it, or use it with `--existing-cluster`.

## Next step

Once `up` finishes, the device's runner registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
