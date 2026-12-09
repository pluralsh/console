---
title: Egress rules
description: Which hosts devbox instances can reach, the built-in rules, your own allowlist, and allowing all public egress
---

## Overview

Devbox instances can't reach the internet freely. Every connection goes through the devbox's egress gateway, which allows only the hosts the runner's rules name, and adds credentials where they belong (git, Plural Console, cloud identities, subscriptions) without them ever entering the box. Agent Substrate enforces the rules.

A runner's egress is built from:

1. [Rules every devbox gets](#rules-every-devbox-gets), with no configuration.
2. [Presets](#presets) for package servers, container registries, cloud APIs and sign-in providers, some on by default.
3. Your own [allowlist](#your-own-allowlist).
4. Or, instead of all of that, [all public egress](#allowing-all-public-egress).

Changing these rules takes effect without rebuilding the runner's template. The browser in a devbox runs inside the box, so it follows the same rules.

## Rules every devbox gets

| Hosts | Why |
|---|---|
| Your SCM connections' hosts | Clone and push, with the connection's credentials added |
| Your Plural Console | The Plural AI proxy and the Plural MCP server, with the instance's token added |
| The devbox gateway's MCP server | Pull requests and CI from the agent |
| `api.anthropic.com`; `chatgpt.com` and `auth.openai.com` | For agents billed to a [subscription](/plural-features/workbenches/devboxes/subscriptions), with the credential added |
| `sts.amazonaws.com`; `sts.googleapis.com` and `iamcredentials.googleapis.com`; `login.microsoftonline.com` | For [cloud identities](/plural-features/workbenches/devboxes/integrations#cloud-identities) to exchange their tokens |

There's no model API rule: agents on the Plural AI proxy reach their models only through Console.

## Presets

### Package servers

`spec.packageServers` opens public package registries by ecosystem. All are on unless set to `false`, except `mise`:

| Key | What it opens |
|---|---|
| `go` | The module proxy and checksum database, the storage its downloads redirect to, and Go releases |
| `rust` | crates.io and rustup |
| `javascript` | The npm and yarn registries, JSR, and the Node.js, Bun and Deno downloads |
| `java` | Maven Central, Google's Maven repository, and the Gradle plugin portal and distributions |
| `elixir` | hex.pm and its package and build repositories |
| `python` | PyPI |
| `ruby` | rubygems.org and Ruby releases |
| `php` | Packagist and Composer |
| `dotnet` | NuGet and .NET releases |
| `terraform` | The Terraform Registry and HashiCorp releases. Partner and community providers and registry modules download from GitHub, which `mise` opens |
| `debian` | The Debian archive and security mirrors apt uses, on 443 and on 80 |
| `mise` (off by default) | What `mise use` needs for tools the image doesn't ship: mise's own registry, GitHub releases and the other common release hosts. Without a GitHub SCM connection, this opens github.com unauthenticated |

```yaml
spec:
  packageServers:
    php: false
    dotnet: false
    mise: true
```

### Container registries

`spec.ociRegistries` opens container registries' API and blob hosts, for pulling images inside the box (with Docker on `microvm` devboxes, say). Docker Hub and GitHub are on by default:

| Key | Default | What it opens |
|---|---|---|
| `dockerHub` | on | docker.io, its auth service and its blob CDN |
| `github` | on | ghcr.io and its blob host |
| `quay` | off | quay.io, its CDN and its blob bucket |
| `google` | off | Container Registry (gcr.io and its regional hosts) and Artifact Registry (`*.pkg.dev`) |
| `microsoft` | off | mcr.microsoft.com and its regional data endpoints |
| `kubernetes` | off | registry.k8s.io and the Artifact Registry mirrors it redirects to |
| `ecr.regions` | none | Private Amazon ECR registries, for any account, in the listed regions. Pulling still needs credentials |

```yaml
spec:
  ociRegistries:
    quay: true
    ecr:
      regions: [us-east-1, us-west-2]
```

### Cloud APIs

`spec.cloudProviders` opens each cloud's API endpoints. A provider is on automatically when one of the runner's [cloud identities](/plural-features/workbenches/devboxes/integrations#cloud-identities) targets it, unless set to `false`:

| Key | What it opens |
|---|---|
| `aws` | The service endpoints under `amazonaws.com` and `api.aws` |
| `gcp` | The Google APIs under `googleapis.com`, and Google's OAuth endpoint |
| `azure` | Resource Manager, Entra ID sign-in, Microsoft Graph, Key Vault and Storage |

### Sign-in providers

`spec.oauthProviders` opens identity providers' login flows, so apps under development can sign in through the box's browser. All are off by default: `google`, `github`, `microsoft`, `gitlab`, `apple`, `okta` and `auth0`.

```yaml
spec:
  oauthProviders:
    google: true
```

## Your own allowlist

`spec.httpAllowlist` adds hosts of your own, up to 256:

```yaml
spec:
  httpAllowlist:
    - host: api.acme.dev
    - host: "*.acme-internal.dev"
      passthrough: true
    - host: mirror.acme.dev
      cleartext: true
```

| Field | What it does |
|---|---|
| `host` | A hostname, or a `*.suffix` wildcard |
| `port` | Defaults to 443, or 80 for `cleartext` entries |
| `passthrough` | Tunnel TLS without interception: the site sees its real certificate, and no credentials are added |
| `cleartext` | Allow plain HTTP. `passthrough` only matches TLS, so plain HTTP needs this instead |

An allowlist entry takes precedence over a preset for the same host. Package servers and container registries are passed through without interception.

## Allowing all public egress

`spec.allowPublicEgress: true` lets instances, and the golden boot, reach any host on ports 443 and 80, instead of only the rules above:

```yaml
spec:
  allowPublicEgress: true
```

HTTPS to hosts no other rule names is tunneled without interception, so those sites see their real certificates. The hosts the gateway adds credentials for (SCM, Console, cloud identities, subscriptions) keep their own rules, so credentials are still only sent where they belong.

{% callout severity="warning" %}
This removes egress as a guardrail against exfiltration. An agent, a compromised dependency, or a prompt injection in a page the agent reads can send workspace code, environment secrets and anything else in the box to an arbitrary server. Wildcard rules match names, not addresses, so names that resolve inside the cluster or your private network (such as `<svc>.<ns>.svc.cluster.local`, or internal DNS zones) become reachable on these ports too, limited only by your NetworkPolicies. Only turn it on where devboxes run code and agents you trust with that reach: sandboxed clusters with no sensitive internal services, or demo and personal environments.
{% /callout %}

## The golden boot

The [golden boot](/plural-features/workbenches/devboxes/repositories) that builds a runner's starting snapshot has wider egress than its instances, for cloning and installing tools: on top of the SCM hosts, your allowlist and the presets, it can reach the Debian mirrors on port 80, the container registries and mise's hosts.
