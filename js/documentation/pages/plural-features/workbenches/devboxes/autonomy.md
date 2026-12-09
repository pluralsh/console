---
title: Autonomy levels
description: How much coding agents in devboxes may do without asking, and the default and maximum a DevboxRunner allows
---

## Overview

Coding agents ask before actions that need permission: running a command, editing a file, fetching a page. A devbox thread's autonomy level decides who answers.

| Level | What happens |
|---|---|
| `manual` | The agent asks you before every action that needs permission. |
| `auto` | A reviewer approves safe actions and asks you about the rest. |
| `full` | Everything is approved without asking. |

Each thread has a level, which you pick from the **Autonomy** control in the composer and in the new session form. Requests a level answers for you are marked in the transcript as approved "by auto autonomy" or "by full autonomy".

## Default and maximum

The runner sets the level new threads start at, and the highest anyone may pick:

```yaml
spec:
  autonomy:
    default: manual
    max: full
```

| Field | Values | Default |
|---|---|---|
| `spec.autonomy.default` | `manual`, `auto`, `full` | `auto` |
| `spec.autonomy.max` | `manual`, `auto`, `full` | `auto` |

* Full autonomy needs an explicit `max: full`: with neither field set, threads start at `auto`, and `full` isn't offered.
* `default` can't be above `max`. The runner is rejected if it is.
* Console rejects a thread at a level above the runner's max, and the devbox enforces it too: if a thread is somehow above the max, it's lowered.
* In the composer, levels above the max are shown but unavailable, with the reason "Above this box's max".

## Who reviews at auto

At `auto`, the reviewer depends on how the agent is billed:

* **On a subscription** ([Bring your own subscriptions](/plural-features/workbenches/devboxes/subscriptions)), the agent's own reviewer decides: Claude Code's auto mode, or Codex's guardian.
* **On the Plural AI proxy**, the devbox answers permission requests itself, with a model Console serves for these decisions. That needs AI turned on in Console's settings, with a provider that serves decisions: OpenAI, an OpenAI-compatible endpoint, Anthropic, Azure, Bedrock, Vertex or xAI.

Without either, `auto` isn't available: the composer marks it unavailable with "Needs subscription billing, or AI enabled in settings", and Console refuses to start a thread at `auto`. Some agents and models have no reviewer for `auto` yet; the composer says so.

## Agents and levels

Each level maps to the agent's own permission mode:

| Agent | `manual` | `auto` | `full` |
|---|---|---|---|
| Claude Code | `default` | `auto` | `bypassPermissions` |
| Codex | `read-only` | `agent` | `agent-full-access` |
| Gemini CLI | `default` | the devbox's reviewer | `yolo` |

When autonomy is offered, the agent's own mode picker is hidden, so the level is the one place to set it.

**pi never asks for permission**, so it only runs at `full`. A runner offering pi needs `max: full`; otherwise starting a pi thread fails with "pi never asks for permission, so it needs autonomy max: full on the runner".
