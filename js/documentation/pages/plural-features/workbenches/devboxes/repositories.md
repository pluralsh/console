---
title: Repositories and setup scripts
description: Pre-clone repositories, install tools and run a setup script into every devbox instance's starting snapshot
---

## Overview

Every devbox instance starts from a snapshot the runner builds once: the **golden boot**. During it, the runner clones its repositories, installs tools and runs a setup script, so new instances start with all of that already done instead of repeating it.

The golden boot runs once for each revision of the runner's template, in this order:

1. clone `spec.repositories` (and `spec.allowedRepositories`),
2. install the tools in `spec.mise`,
3. run `spec.bootstrapScript`.

Its result is baked into the snapshot. When an instance first boots, it runs `git fetch` in each pre-cloned repository to catch up.

## Git credentials

Instances clone and push through Plural Console's SCM connections, which supply git credentials without them ever entering the box. List the connections the runner may use:

```yaml
spec:
  scmConnections:
    - github
```

Each must already exist in Console (see [Set up an SCM connection](/getting-started/how-to-use/scm-connection)), or the runner can't register. With none listed, Console's default SCM connection is used.

## Pre-cloned repositories

```yaml
spec:
  repositories:
    - url: https://github.com/acme/api
      branch: main
      description: The public API service
    - url: https://github.com/acme/web
```

| Field | What it does |
|---|---|
| `url` | The repository's https URL. Required. |
| `branch` | The branch to check out. Defaults to the repository's default branch. |
| `description` | Shown to agents, in the instance's `~/Project.md`, to explain what the repository is for. |

Up to 32 repositories. Each is cloned to `~/<repo>` in the instance's home, or `~/<owner>-<repo>` when two share a name.

## Allowed repositories

`spec.allowedRepositories` limits which repositories instances may use. Entries can be `host/owner/repo`, an https URL, or `git@host:owner/repo`:

```yaml
spec:
  allowedRepositories:
    - github.com/acme/api
    - https://github.com/acme/web.git
```

* Console rejects instances that ask for a repository not on the list. An empty list allows any repository the SCM connections can reach.
* Every allowed repository that `repositories` doesn't already list is pre-cloned too, from its default branch.
* When both are set, every entry in `repositories` must be on the allowed list.

## Tools

`spec.mise` installs tools with [mise](https://mise.jdx.dev). Its `config` is a `mise.toml`, written to `~/.config/mise/config.toml` before `mise install` runs:

```yaml
spec:
  mise:
    config: |
      [tools]
      node = "22"
      python = "3.13"
      go = "1.26"
```

mise downloads tools from its own registry and GitHub, which aren't reachable from instances by default. The golden boot can reach them; to let instances install tools too, turn on the `mise` package servers (see [Egress rules](/plural-features/workbenches/devboxes/egress#package-servers)).

## Setup script

`spec.bootstrapScript` runs once, at the end of the golden boot, from the home directory. It runs with `bash -e`, unless it starts with a `#!` line of its own:

```yaml
spec:
  bootstrapScript: |
    cd ~/api && npm ci
    cd ~/web && npm ci
  bootstrapTimeout: 45m
```

`spec.bootstrapTimeout` bounds the whole golden boot (30 minutes by default, at most an hour), and also how long a waking instance has to report ready.

## Environment variables

`spec.env` sets environment variables in every instance, from a value or a secret:

```yaml
spec:
  env:
    - name: NPM_CONFIG_REGISTRY
      value: https://npm.acme.dev
    - name: ACME_API_TOKEN
      valueFrom:
        secretKeyRef:
          name: acme-api
          key: token
```

Plain values are part of the template, so changing one builds a new revision and a new golden boot. Secret values are never baked into a snapshot. Names can't start with `DEVBOX_`.

## What the golden boot can reach

The golden boot has its own egress, wider than an instance's for cloning and installing: the hosts of your SCM connections (with their credentials), your [allowlist](/plural-features/workbenches/devboxes/egress), the package servers and container registries the runner allows, the Debian mirrors, and mise's registry and GitHub. With `allowPublicEgress` on, it can reach any public host.

## When the golden boot fails

The golden boot's output is saved to `~/.plural/golden.log`. If it fails, the revision fails, and the previous revision keeps serving instances:

* The runner's `TemplateReady` condition turns `False` with reason `Failed`, saying "revision N failed: …; revision M keeps serving".
* Console shows the condition on the devbox's page under **Settings → AI → Devboxes**.

Fix the cause in the runner (a failing command, a repository the SCM connection can't reach, a host the golden boot can't reach) and apply it; the next revision boots again.

These fields need Agent Substrate's `GoldenEgressPolicy` preview gate, which the `agent-substrate` chart turns on. See [Preview gates](/plural-features/workbenches/devboxes/setup/own-cluster/agent-substrate#preview-gates).
