---
title: How devbox updates work
description: How Plural delivers new agents and daemon versions to devbox instances, and what an update means for your work
---

## Overview

Plural keeps the coding agents and the devbox daemon in your devboxes current without rebuilding your images. Each deployment operator release ships them, and existing instances move to the new versions in place, keeping your home directory and agent threads.

This page explains the pieces involved, how an update reaches an instance, and what you see in Plural while it happens.

## The pieces

A devbox instance runs two images side by side in one sandbox, sharing the instance's home volume (`/home/dev`):

{% hierarchy label="One instance · the runtime installs into the home, the environment runs from it" %}
{% hierarchy-node depth=0 name="Devbox runner" detail="your spec.image, spec.agents and the runtime Plural ships" /%}
{% hierarchy-node depth=1 name="Template revision" detail="built once per change · golden boot · snapshot" /%}
{% hierarchy-node depth=2 name="Instance" detail="started, suspended and moved by the devbox gateway" /%}
{% hierarchy-node depth=3 name="Environment image" detail="your OS, toolchains and CLIs · runs the daemon and agents" /%}
{% hierarchy-node depth=3 name="Runtime sidecar" detail="installs the daemon and the runner's agents" /%}
{% hierarchy-node depth=3 name="Home volume /home/dev" detail="your files, threads and the installed runtime" /%}
{% /hierarchy %}

| Piece | What it is | Who owns it |
|---|---|---|
| Environment image | The image you and the agents work in, set in the runner's `spec.image`. See [Environment images](/plural-features/workbenches/devboxes/environment-images). | Your platform team |
| Runtime image | The devbox daemon, the coding agents (Claude Code, Codex, OpenCode, Gemini CLI, pi), their ACP adapters, Playwright MCP and the Node.js they run on. | Plural, one per deployment operator release |
| Runtime sidecar | A small container from the runtime image in every instance. When the instance starts, it installs the daemon and only the agents the runner lists in `spec.agents` into the home volume, then the environment image runs them from there. | Plural |
| Template revision | A fixed description of how the runner's instances run: the environment image, the runtime image, the agents and the rest of the runner's spec. The operator builds a new revision whenever any of these changes. | The deployment operator |
| Golden boot | The first boot of a new revision, done once before anyone uses it. It installs the runtime, runs the runner's bootstrap work, and is saved as a snapshot that every new instance of that revision starts from. | The deployment operator |
| Devbox gateway | Starts, suspends and resumes instances for Plural, and moves an instance from one revision to another. It applies the runner's update policy on its own, in the cluster. | The deployment operator |
| Home storage | Where `/home/dev` lives (`spec.home.storage`). By default (`Block`) it's a cloud disk of its own per instance, which stays in its zone. With `Snapshot` it's part of each instance's snapshots. | Your platform team chooses |

## How an update reaches an instance

1. **A new revision is built.** A deployment operator release with a new daemon or agent version, or a change to the runner, makes the operator build a new revision. The golden boot and a check that every agent answers run in the background. Until the revision is ready, everything keeps using the current one.
2. **New instances start on it.** They start from the new revision's golden snapshot, with the agents already installed, in a few seconds.
3. **Existing instances move.** How depends on the runner's `spec.instanceUpdatePolicy`:
   * With the default, `onResume`, a suspended instance moves when it is next resumed. A running instance is never interrupted.
   * With `onIdle`, a running instance also moves once nobody is using it: nobody has it open and no agent is working. The gateway moves a couple at a time and checks again just before it restarts one.
   * With `manual`, instances stay on their revision until their owner updates them from Plural.
   * `forceAfter` (for example `24h`) applies in every mode: that long after a revision becomes current, the gateway restarts instances still behind it, even while they're in use. Until then, people using one see a countdown. A suspended instance is never woken for an update; it moves when it's next resumed.
4. **Only what changed is copied.** The sidecar compares what's in the home with the new runtime and copies only the components that differ. A daemon-only update copies about 20 MB; an agent update copies that agent.
5. **Failed starts roll back.** If the instance doesn't start on the new revision, the gateway moves it back to the revision it came from, and it resumes there.

## What you see in Plural

* **Update available.** An instance behind its devbox's current version shows an "Update available" chip. Its owner, or anyone who can manage it, can choose "Update instance" to move it now. A running instance restarts.
* **Resuming.** Opening a suspended instance resumes it. If it moves to a new revision on the way, the resume takes a little longer, and the resume button spins until the instance is running.
* **The devbox's policy.** In the devbox's settings (Settings, AI, Devboxes), the Updates section shows the update mode, the forced-update delay, the daemon and runtime versions, and how many instances are outdated. The policy is set on the `DevboxRunner`.
* **Forced updates.** For security fixes, set `spec.instanceUpdatePolicy.forceAfter` for the release that carries the fix. People using an affected instance see a countdown: "This instance restarts for a required update". At the deadline the instance restarts on the current version, or earlier if they choose "Update now".

## What an update keeps and resets

An update restarts the instance on the new revision. It is a fresh boot, not a resume from memory.

| Kept | Reset |
|---|---|
| Your home directory: files, repositories, credentials and settings | Every running process, terminal and agent turn |
| Agent threads and their history | Anything installed outside the home, for example with `apt-get` |
| The instance's identity and its place in Plural | The rest of the filesystem, back to the environment image |

To reinstall things after every restart, put the commands in `~/.config/devbox/boot.sh`. It runs when an existing instance boots fresh.

## How long it takes

Rough figures from a test cluster; your cluster's disks and object storage change them.

| What | About |
|---|---|
| Starting a new instance | a few seconds, plus creating its disk with a Block home |
| Resuming without an update | under a second |
| Resuming onto a daemon-only update | 5 seconds |
| Resuming onto an agent update or an added agent | 5 to 15 seconds |
| An update requested for a running instance | suspending it first, 5 to 25 seconds, then the resume above |
| Building a new revision (nobody waits for it) | 1 to 4 minutes, including the agent check |

## Limits

* **Changing the home.** An instance only moves to a revision with the same home volume. Changing `spec.home.storage`, `spec.home.size` or `spec.home.volumeMode`, or moving to a StorageClass with other parameters (`spec.home.storageClassName`), gives new revisions another volume, so existing instances stay where they are. The same goes for Block instances created before the deployment operator gave a runner's revisions one StorageClass, or with a block driver from before that (the agent-substrate chart's). Create a new instance to use the newer revision.
* **Removing an agent.** Threads keep the agent they were started with. After an agent is removed from `spec.agents`, instances created before stay on their revision when they resume or go idle. They only move when someone updates them on purpose: their owner with "Update instance", or a forced update at its deadline. Their threads on the removed agent then can't continue.
* **Antigravity.** Golden boot installs Antigravity CLI (`agy`) into the home, which a moved instance keeps. On a runner with `agy`, an instance doesn't move to a revision with another environment image or `agyAdapterPin`; create a new instance to use it.
* **Agent runs.** A devbox that serves a workbench agent run is never moved: an update restarts the box, which would end the run. It isn't counted as outdated, and no policy, forced or not, moves it.
* **Snapshots on Block homes.** Starting an instance from a snapshot isn't supported yet for homes on their own volume.
* **Environment images.** The runtime's agents need glibc 2.28 or newer. On an image without it, the runner's revision fails with a message that says so. See the [requirements](/plural-features/workbenches/devboxes/environment-images#requirements).

See the [Agent API reference](/api-reference/kubernetes/agent-api-reference#devboxrunner) for `spec.instanceUpdatePolicy`, `spec.home` and `spec.runtime`.
