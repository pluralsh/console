---
title: Split Agent/Admin APIs
description: Keep the console's admin API and UI on a private network, and expose only the narrow API agents need
---

## Overview

By default, your console serves everything from one public hostname: the UI, the full GraphQL API admins use, and the endpoints deployment agents call. You can split these onto separate hostnames instead:

- an **admin host** (`ingress.console_dns`) for the UI, the full API and login, reachable only from your private network
- an **agent host** (`externalIngress.hostname`) serving only the `/ext` paths agents and other machines call, reachable from wherever your clusters run
- the **KAS host** (`kas.ingress.kas_dns`), which agents keep their tunnels open to, kept public as well

The agent host exposes only what's under `/ext`:

- the agent API (`/ext/gql`): reading the services deployable to a cluster, pinging with the cluster's version, and reporting the components a service created
- service and stack tarballs, and Terraform state for stacks
- KAS agent tunnels (`/ext/kas`) and devbox gateway tunnels (`/ext/devbox`)
- the AI proxy (`/ext/ai`) and observability ingest and query (`/ext/v1/ingest`, `/ext/v1/query`), when they're enabled
- the workbench MCP that workbench coding agents and devboxes call, scoped to the resource calling it: `/ext/mcp/workbench/agent-runs/<run-id>` for an agent run and `/ext/mcp/workbench/devboxes/<instance-id>` for a devbox. Each serves only that resource's workbench, only to that run's user or that instance's own token, and only while the run or instance is live. The agent host doesn't serve a workbench to user tokens by its id. That form, `/mcp/workbench/<workbench-id>`, stays on the admin host, for MCP clients you connect yourself.
- incoming webhooks, such as those from your source control provider

## Why split them

- **Smaller attack surface.** The UI, the admin API and login aren't reachable from the internet at all. What stays public is authenticated with per-cluster deploy tokens, and limited to what an agent needs.
- **Agents can still be anywhere.** Workload clusters only need outbound access to the agent host and the KAS host. They don't have to share a network with your admins, so you don't need peering or VPNs to every cluster's network.
- **Separate network controls.** Each host has its own ingress, so you can firewall the agent host to the NAT gateway CIDRs of your clusters, or put it behind a WAF, without affecting how admins reach the console.

{% callout severity="info" %}
The split routes every agent-facing path onto the agent host, including devbox gateways, the AI proxy and observability ingest. That needs a console chart release after `0.4.57`, and a console version that serves the workbench MCP under `/ext`. Older charts only routed the core agent API there.
{% /callout %}

## Prerequisites

This guide assumes two ingress controllers on your management cluster: a public one, and one on an internal load balancer. The runtime chart on management clusters created with `plural up` sets these up with Traefik. Traefik serves the `nginx` ingress class from an internet-facing load balancer, and the `internal-nginx` class from an internal one. Both use Traefik's ingress-nginx compatible provider, so the console chart's default annotations for sticky sessions and long-lived WebSockets work unchanged. If your management cluster still runs ingress-nginx, the same two classes work as they are, and you can move to Traefik later with [Migrating from ingress-nginx to Traefik](/getting-started/advanced-config/ingress-migration).

If you run Traefik yourself, you can mirror that setup with a second Traefik release. Give it a different ingress class, an internal load balancer, and generous timeouts. Console sessions, KAS tunnels and devbox streams are long-lived WebSockets, so the entrypoints shouldn't cut connections after a short idle period:

```yaml
providers:
  kubernetesIngress:
    enabled: false
  kubernetesIngressNGINX:
    enabled: true
    ingressClass: internal-nginx
    controllerClass: k8s.io/internal-ingress-nginx
    publishService:
      enabled: true
    proxyReadTimeout: 3600
    proxySendTimeout: 3600
extraObjects:
- apiVersion: networking.k8s.io/v1
  kind: IngressClass
  metadata:
    name: internal-nginx
  spec:
    controller: k8s.io/internal-ingress-nginx
ports:
  websecure:
    transport:
      respondingTimeouts:
        readTimeout: 0
        writeTimeout: 0
        idleTimeout: 3600s
service:
  annotations:
    # pick the one for your cloud
    service.beta.kubernetes.io/aws-load-balancer-scheme: internal
    networking.gke.io/load-balancer-type: "Internal"
    service.beta.kubernetes.io/azure-load-balancer-internal: "true"
```

If you use Traefik's standard Kubernetes Ingress provider instead, set the console chart's ingress classes to your Traefik classes. Then replace the chart's default `nginx.ingress.kubernetes.io/*` annotations with Traefik equivalents, or remove them. Traefik configures sticky sessions on the Service rather than the Ingress, and the console chart doesn't expose Service annotations. So without the compatible provider, the console runs without sticky sessions. It still works, but WebSockets reconnect less efficiently.

## Helm configuration

Add these to your console's Helm values (the `console` service in your management cluster's infrastructure repo, or the values file you install the chart with):

```yaml
ingress:
  # admin host: the UI, full API and login, on the internal load balancer
  ingressClass: internal-nginx
  console_dns: console.your.domain
  # where agents are told to reach KAS (keep it the same as kas.ingress.kas_dns)
  kas_dns: kas.your.domain

externalIngress:
  # agent host: only /ext paths, on the public load balancer
  hostname: console-ext.your.domain
  ingressClass: nginx

kas:
  ingress:
    # agents hold their tunnels open to KAS, so it stays public
    ingressClass: nginx
    kas_dns: kas.your.domain
```

If you've enabled the bundled Dex for login, it serves `/dex` on the admin host, so move it onto the internal class as well:

```yaml
dex:
  ingress:
    className: internal-nginx
```

With this in place, the chart creates:

| Ingress | Class | Host | Serves |
| --- | --- | --- | --- |
| `console` | `internal-nginx` | `console.your.domain` | everything: UI, API, `/ext` |
| `console-external` | `nginx` | `console-ext.your.domain` | only `/ext/...` |
| KAS | `nginx` | `kas.your.domain` | KAS agent tunnels, devbox streams, `/k8s-proxy` |

The console then hands agents URLs on the agent host: the deploy operator's console URL, tarballs, Terraform state backends, and webhook URLs. If you use external-dns, it publishes a record for each host. The admin host's record points at the internal load balancer, so it only resolves to something reachable from inside your network.

If you use Gateway API instead of Ingress (`gatewayApi.enabled: true`), the same split applies. The chart creates a `console-external` HTTPRoute for the agent host. `gatewayApi.external.parentRefs` attaches it to a different (public) Gateway than the admin route.

### Moving an existing console

Clusters already running an agent were installed with your admin host's URL. The console rewrites each cluster's agent configuration with the agent host's URL when it rotates deploy tokens, which it does daily at midnight UTC. So switch over in two steps:

1. Add `externalIngress` (and its DNS record) while the admin host is still public, then wait a day for the agents to pick up the new URL. You can check the `url` in each cluster's `deploy-operator` service configuration.
2. Move `ingress.ingressClass` to the internal class.

Webhooks you created in your source control provider before the switch still point at the admin host. Recreate them, or update their URLs to the agent host. Likewise, a workbench job or devbox that was started before the switch holds a workbench MCP URL on the admin host, so restart those once the admin host is private.

## Optional: reaching the admin host over Tailscale

Once the admin host is on an internal load balancer, admins need a route into that network. If your team uses Tailscale, a subnet router in the management cluster is the simplest way to do it, and nothing about the console has to change.

### 1. Install the Tailscale operator

In the Tailscale admin console:

- Add tags for the operator and the devices it creates to your tailnet policy file:

  ```json
  "tagOwners": {
    "tag:k8s-operator": [],
    "tag:k8s": ["tag:k8s-operator"],
  },
  ```

- Create an OAuth client tagged `tag:k8s-operator`, with the write scopes Tailscale's operator docs list (including `Devices Core` and `Auth Keys`).

Then install the operator in the management cluster. You can manage it as a Plural service like any other chart, or install it directly:

```sh
helm repo add tailscale https://pkgs.tailscale.com/helmcharts
helm upgrade --install tailscale-operator tailscale/tailscale-operator \
  --namespace tailscale --create-namespace \
  --set-string oauth.clientId=<client-id> \
  --set-string oauth.clientSecret=<client-secret> \
  --wait
```

See Tailscale's [Kubernetes operator docs](https://tailscale.com/kb/1236/kubernetes-operator) for the full set of options.

### 2. Advertise the management cluster's network

A `Connector` runs a subnet router that advertises your VPC's CIDR to the tailnet:

```yaml
apiVersion: tailscale.com/v1alpha1
kind: Connector
metadata:
  name: plural-mgmt
spec:
  hostname: plural-mgmt-subnet-router
  subnetRouter:
    advertiseRoutes:
    - 10.0.0.0/16 # your management cluster's VPC CIDR
```

Approve the route in the Tailscale admin console, or approve it automatically with an `autoApprovers` entry in your policy file:

```json
"autoApprovers": {
  "routes": {
    "10.0.0.0/16": ["tag:k8s"],
  },
},
```

Then make sure your ACLs let admins reach that CIDR on port 443.

### 3. Resolve the admin host

How admins resolve `console.your.domain` depends on where its DNS record lives:

- **In a public zone**, which is how external-dns sets it up by default, the record already resolves to the internal load balancer's private addresses. Tailnet clients only need the route from the previous step.
- **In a private zone**, such as a Route 53 private hosted zone, add a split DNS nameserver in the Tailscale admin console (DNS > Nameservers > Add nameserver > Custom, restricted to your domain). Point it at your VPC's resolver: on AWS, the VPC CIDR's base address plus two, for example `10.0.0.2`.

Admins on the tailnet can now open `https://console.your.domain`, while it stays unreachable from the internet.

{% callout severity="info" %}
Keep the agent host and KAS off the tailnet-only path. Agents in your workload clusters reach those over the public load balancer. Only people need the tailnet.
{% /callout %}
