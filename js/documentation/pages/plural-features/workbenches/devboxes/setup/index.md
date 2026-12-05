---
title: Devbox setup
description: Devboxes come preconfigured with plural up; otherwise set them up from the service catalog, on your own cluster or on a single machine
---

## Preconfigured with plural up

If you set up Plural with `plural up` on AWS, GCP or Azure, devboxes are already configured on your management cluster. `plural up` copies Plural's bootstrap templates into your repository, and those install:

| Piece | Where it's defined | What it is |
|---|---|---|
| Devbox node pool, snapshot bucket and cloud identities | `terraform/mgmt/cluster/devbox.tf` | A node pool for sandboxes (Karpenter on AWS, node auto-provisioning on Azure, a GKE node pool on GCP), an object store bucket for snapshots, and identities for Agent Substrate |
| Karpenter (AWS only) | `bootstrap/devbox/karpenter.yaml` | Karpenter 1.13, the first release whose `EC2NodeClass` can turn on nested virtualization |
| Agent Substrate | `bootstrap/devbox/agent-substrate.yaml` | The sandbox runtime, released as `ate` in the `ate-system` namespace |
| Node setup and a runner | `bootstrap/devbox/devbox-nodes.yaml`, `services/devbox` | The devbox `NodePool` (AWS and Azure), a disk preparation DaemonSet, and a `DevboxRunner` named `devbox` |

The `devbox` runner offers Claude Code, Codex, OpenCode, Gemini CLI and pi, starts threads at `manual` autonomy with `full` allowed, turns on the browser, and gives each instance 2 CPUs, 4 GiB of memory and a 20 GiB home. Instances run in the `microvm` sandbox, each with its home on a cloud disk of its own. It clones repositories through the SCM connection named `plural`, which you create in Plural Console (see [Set up an SCM connection](/getting-started/how-to-use/scm-connection)).

`plural up` doesn't attach the devbox to a workbench, and sets no `spec.bindings` on the runner, so Console's global create policy decides who can attach it and start instances (admins always can). See [Next step](#next-step) below.

To leave devboxes out of a `plural up` install, set `devbox_enabled = false` on the `mgmt` module in your Terraform and delete `bootstrap/devbox`.

## Other ways to set up devboxes

| Guide | Use it when |
|---|---|
| [Service catalog](/plural-features/workbenches/devboxes/setup/service-catalog) | You want devboxes on another cluster, or another pool on the management cluster, rendered for you as a pull request |
| [Your own cluster](/plural-features/workbenches/devboxes/setup/own-cluster) | You'd rather write the node pools, Agent Substrate and runner configuration yourself, or need to fit them into an existing cluster |
| [Your own device](/plural-features/workbenches/devboxes/setup/own-device) | You want devboxes on a single machine: a spare workstation, a Jetson, a home lab server or a Mac mini |

## Next step

Once the runner is up, it registers in Plural Console as a devbox under **Settings → AI → Devboxes**. Attach it to a workbench so its members and coding agents can start instances: edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, click **Attach devbox** and save. See [Attaching a devbox to a workbench](/plural-features/workbenches/devboxes#attaching-a-devbox-to-a-workbench) for the access it needs.
