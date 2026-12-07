# Architecture

Nexus is a lightweight HTTP gateway that fronts the Bifrost SDK, federates auth via Plural
Console gRPC, and routes AI traffic to provider backends.

## Components

- `cmd/main.go` boots the process, loads configuration, starts the HTTP server, and handles
  graceful shutdown.
- `internal/config` loads and validates configuration from file, env, and CLI flags.
- `internal/console` owns the gRPC client to Console and caches AI configuration.
- `internal/server` exposes HTTP endpoints, middleware, health checks, and graceful shutdown.
- `internal/middleware` provides request logging, recovery, and auth enforcement.
- `internal/bifrost` wraps the Bifrost SDK, mapping Console config into provider definitions.

## Request Flow

```
Client
  -> HTTP server (Chi router)
     -> request logger / recovery
     -> auth middleware (Console gRPC)
     -> Bifrost handler
        -> provider router (OpenAI, Anthropic)
        -> provider backend
```

### Authentication

Every AI request requires an `Authorization: Bearer <token>` header. Tokens are validated on
request by Console gRPC (`ProxyAuthentication`) with no local cache.

Console reports `paymentRequired` on the authentication response while Plural has cut off a Plural
Cloud console's AI usage (eg a trial that has exhausted its usage), along with
`paymentRequiredProviders`: the providers spending Plural's tokens. The token still authenticates,
and the `plural-billing-cutoff` Bifrost plugin answers attempts those providers would serve with
`402 Payment Required`, so requests (and fallbacks) using the customer's own credentials keep
working. If no providers are listed, the token itself is refused with a 402.

### Usage Metering

`internal/usage` registers a Bifrost LLM plugin that meters the token usage of every response
(input, output, cached and reasoning tokens, per provider and model). Streams are metered once, from
the last usage snapshot, when they end. Usage is aggregated in memory and reported to Console's
`MeterAiUsage` gRPC every 15 seconds. Each report carries a stable id: a failed report is retried
as-is, with the same id, before newer usage is sent, and Console ignores ids it has already
recorded, so a lost acknowledgement can't double bill. Pending usage is flushed on shutdown. Console
decides whether the usage is billable (Plural Cloud, and the reporting provider is routed through
Plural's AI proxy) and normalizes it per model into billing credits.

### Configuration Fetching

AI provider configuration is fetched from Console (`GetAiConfig`) and cached for a configurable
TTL by `internal/console`.

### Timeouts and Streaming

The server keeps `WriteTimeout` disabled to allow streaming responses. Route-level middleware
applies a 30-minute timeout to AI proxy requests and a 30-second timeout to health checks.

## Base Path Routing

`server.path` is stripped from incoming requests before routing. If you set `server.path` to
`/ai/proxy`, the externally visible endpoints become:

- `/ai/proxy/health`
- `/ai/proxy/ready`
- `/ai/proxy/*` for Bifrost provider routes
