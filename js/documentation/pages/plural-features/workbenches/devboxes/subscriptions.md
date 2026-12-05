---
title: Bring your own subscriptions
description: Let members run Claude Code and Codex in devboxes on their own Claude or ChatGPT plans instead of the Plural AI proxy
---

## Overview

By default, coding agents in devboxes reach their models through the Plural AI proxy, under your workbench's budget, audit and model policy. A workbench can also let its members bill Claude Code and Codex to their own plans:

| Agent | Plans |
|---|---|
| Claude Code | Claude Pro, Max, Team or Enterprise |
| Codex | ChatGPT Plus, Pro, Business or Enterprise |

OpenCode, Gemini CLI and pi always use the AI proxy.

Subscription traffic goes straight to Anthropic or OpenAI, bypassing the AI proxy's audit, budgets and model policy, which is why each workbench opts in. There's nothing to set on the `DevboxRunner`.

## Allow subscriptions on a workbench

Edit the workbench, open the **Coding agent** step, then the **Devboxes** tab, and under **Billing** turn on **Allow personal AI subscriptions**. In the Workbench API it's `configuration.devbox.allowSubscriptionCredentials`, off by default.

## Link a subscription

Each member links their own plan, under their profile's **AI subscriptions** page. One subscription per provider; linking again replaces it. The secret is write-only and encrypted at rest. Console checks it when it's linked, with one live call to the provider.

### Claude

On a machine with a browser, run this, approve the sign-in, and paste the token it prints (it starts with `sk-ant-oat`, and isn't saved anywhere):

```sh
claude setup-token
```

The token lasts a year, and Anthropic can't revoke it.

### ChatGPT for Codex

For Plus, Pro or Business, upload a Codex `auth.json`. Don't upload the one your laptop uses: refresh tokens rotate, so a shared login signs one side out. Make a dedicated login instead:

```sh
export CODEX_HOME="$(mktemp -d)"
printf 'cli_auth_credentials_store = "file"\n' > "$CODEX_HOME/config.toml"
codex login   # or: codex login --device-auth
# upload $CODEX_HOME/auth.json, then: rm -rf "$CODEX_HOME"
```

For Enterprise, paste an access token and set when it expires.

### Default for new instances

Each linked subscription has a **Default for new instances** switch. When it's on, new instances bill that agent to the plan by default, wherever the workbench allows subscriptions.

## Choose billing for an instance

When you start an instance, the new instance form shows a switch for each agent you've linked a plan for, such as **Run Claude Code on my Claude plan**. It only appears when the workbench allows subscriptions.

To switch a running instance, its owner uses the instance header: **Run Claude Code on my Claude plan**, or back to **Run Claude Code on the Plural AI proxy**. Switching restarts the instance's agent and resumes its open threads.

Unless the owner allows collaborators, only the owner can prompt an agent billed to their plan.

## How it works

Your Claude token never enters the devbox. The devbox's egress gateway allows `api.anthropic.com` and adds the token to the agent's requests on the way out; inside the box, the agent only sees a placeholder.

Codex needs its `auth.json` in the box, so it lives on a memory-backed filesystem there, and the gateway allows `chatgpt.com` and `auth.openai.com`. When Codex refreshes its tokens, one instance at a time does it, and Console passes the new tokens to the owner's other instances.

Subscription-billed agents skip the workbench budget. Agents on the AI proxy check it on every prompt and stop with "workbench budget is exhausted" once it's spent.

## When a subscription stops working

| What happens | What you see | What to do |
|---|---|---|
| A credential nears its expiry | Notifications 30 and 7 days before; the **AI subscriptions** page shows the days left | Relink it |
| A credential expires | **Expired; relink it** on the AI subscriptions page | Relink it |
| The provider rejects it three times in a row | It's disabled, with a high-priority notification; **Rejected by the provider; relink it** | Relink it |
| The plan's usage limit is reached | The thread stops with an error offering **Switch to Plural AI proxy** | Switch the instance to the proxy, or wait for the limit to reset |
| The provider rejects the agent's sign-in | The thread stops with an error offering **Switch to Plural AI proxy** and **Relink** | Relink, or switch to the proxy |

Autonomy interacts with billing too: on a subscription, `auto` autonomy uses the agent's own reviewer. See [Autonomy levels](/plural-features/workbenches/devboxes/autonomy).
