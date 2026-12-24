# Custom devbox images

`DevboxRunner.spec.image` accepts any image that meets the devbox image contract.
The supported way to meet it is to build on one of Plural's images:

- `ghcr.io/pluralsh/devbox-minimal`: the daemon, default harnesses, the browser stack
  and an interactive shell. The smallest base.
- `ghcr.io/pluralsh/devbox-fat`: `devbox-minimal` plus Go, Rust, Java, .NET,
  Node/TypeScript and Python toolchains, DevOps tools and cloud CLIs.

Both are tagged with the console release version (`0.12.3`), its minor line
(`0.12`), and are signed by digest.

## Files here

- `Dockerfile`: a custom image `FROM devbox-minimal` that adds a package, an
  optional internal CA and default dotfiles.
- `dotfiles/`: copied to `/etc/devbox/skel/`, which the daemon seeds into the
  home directory on first boot.
- `build-and-bump.yaml`: a GitHub Actions workflow that builds and pushes the
  image for amd64 and arm64, then pins your `DevboxRunner` manifest to the new
  digest.

Build it locally with:

```bash
docker build --build-arg BASE_IMAGE=ghcr.io/pluralsh/devbox-minimal:0.12 -t my-devbox .
```

## Image contract (v1)

The golden boot checks these, and stops the template revision with a clear
condition if one fails:

- The image keeps the `sh.plural.devbox/contract=v1` label (inherited from the
  base).
- It has a POSIX shell at `/bin/sh`. The operator starts the container with it
  to launch `devbox-daemon`, so `ENTRYPOINT` and `CMD` are not used. If your
  image keeps its shell elsewhere, set `spec.runtime.shell` on the runner.
- Every agent in `spec.agents` is present and passes the ACP probe.
- The `dev` user is UID 1000, and the trust directory `/var/lib/devbox/trust` is
  writable by it.

## The daemon is not yours to maintain

`devbox-daemon` is delivered by the deployment operator, in a sidecar next to
your image, so you never rebuild to pick up a daemon fix: upgrading the operator
is enough. The daemon in the base image is ignored.

When the daemon or your image changes, the runner rolls a new template
revision. New instances start on it. Existing instances are **updated**, which
restarts them on the new revision:

- Kept: the home directory (`/home/dev`: repositories, dotfiles, agent
  history) and the instance's threads.
- Lost: running processes, and anything changed outside the home directory
  since the instance started (packages installed with `sudo apt`, files under
  `/usr/local` or `/opt`). The root filesystem is the image's again.

`spec.instanceUpdatePolicy.mode` on the runner says when that happens:
`onResume` (the default) updates a suspended instance the next time it is
resumed; `manual` leaves instances alone until a user updates theirs or an admin
updates the box from Settings. An admin can also force an update for a
security fix, which restarts instances in use after warning their users.

Users who need something outside their home after every restart can put the
commands in `~/.config/devbox/boot.sh`. The daemon runs it with `sh`, as `dev`,
whenever an existing instance cold-boots (5 minute limit, output in
`~/.plural/boot.log`); a failure is reported on the instance and never stops
it from starting. Better still, put it in the image.

## Rules of thumb

- `/home/dev` is the workspace volume. Anything the image writes there is hidden
  at runtime. Install tools under `/usr/local` or `/opt`, and put default
  dotfiles in `/etc/devbox/skel/`. The base images set `HOME=/home/dev`, so set
  `ENV HOME=/root` after `USER root` (and back before `USER dev`); otherwise
  root's npm, pip or dotnet caches land, root-owned, in the home directory.
- Add CAs with `update-ca-certificates`. The daemon combines the system store
  with the egress gateway's CA into `/var/lib/devbox/trust/ca-bundle.pem`, which
  `SSL_CERT_FILE`, `NODE_EXTRA_CA_CERTS`, `REQUESTS_CA_BUNDLE`, `HEX_CACERTS_PATH`
  and the other package managers' CA variables point at.
  `/etc/ssl/certs/ca-certificates.crt` links to the same bundle for tools that
  only read the system store; a hook in `/etc/ca-certificates/update.d` keeps
  the link when `update-ca-certificates` runs.
- Never bake secrets into the image. SCM, AI proxy and console credentials are
  injected by the egress gateway; cloud access uses federated tokens.
- Small additions (a CLI, a mise tool) can go in the runner's bootstrap script or
  mise config instead. They run once during the golden boot and are captured in
  the golden snapshot.
- Private registries need node-level pull credentials; see the Substrate chart's
  image credential provider presets.

## Antigravity CLI

Declare `agy` on a standard `devbox-minimal` or `devbox-fat` runner. The daemon
installs Antigravity CLI 1.5.32 for Linux amd64 or arm64 before cloning
repositories or running your bootstrap script. It verifies the archive's
SHA-512 digest before extraction. A failed check blocks the snapshot.
Instances reuse the CLI and login helper from the golden home.

Use a dedicated runner for workloads where full autonomy is acceptable.
Antigravity CLI 1.5.30 can write
under `/tmp` without requesting permission. Keep the existing policy on runners
that require approvals.

```yaml
spec:
  agents:
    - type: agy
      default: true
      models: [vertex/gemini-3.5-flash]
  autonomy:
    default: full
    max: full
```

### Network access

Allow only the HTTPS destinations needed for your deployment. The following
hosts are in addition to the usual Console and gateway endpoints.

| Purpose | Destination from the devbox |
|---|---|
| Download at golden boot | `storage.googleapis.com` |
| Plural AI proxy | Your configured AI proxy host. The proxy connects to Vertex. |
| Direct Gemini API key | `generativelanguage.googleapis.com` |
| Google account | `oauth2.googleapis.com`, `cloudcode-pa.googleapis.com`, `daily-cloudcode-pa.googleapis.com`. Account and plan discovery also require `GET https://www.googleapis.com/oauth2/v2/userinfo` and `GET https://businessaicode.googleapis.com/v1beta:fetchLicenses`. Browser consent happens on the user's machine. |

The default Go package preset includes the download host. On runners with
`packageServers.go: false`, you can allow just that host. Network access at
golden boot requires the Substrate `GoldenEgressPolicy` preview gate.

```yaml
spec:
  httpAllowlist:
    - host: storage.googleapis.com
      passthrough: true
```

This runner setting also applies to running instances. To keep Google Storage
blocked, disable the Go preset and supply an ACP-compatible CLI on the image's
`PATH` or set `agents.agy.acp.command` in `/etc/devbox/image.json` to its absolute
path. Keep `/home/dev/.local/bin` on `PATH` for the login helper. The daemon checks
the existing CLI without downloading it. Set `agents[].adapterVersion` to require
an exact version. Only the pinned release can be installed automatically.

Restoring a snapshot preserves its home and skips golden boot. Start a fresh
devbox if the runner has added or removed `agy`, changed its version pin, or
changed the image used for Antigravity since the snapshot was taken.

### Choose how Antigravity pays for model calls

The runner needs a successful [ACP probe](https://antigravity.google/docs/ide/extensions/acp/).
Choose billing when you create the instance. To change it, start a new instance.
A failed sign-in never changes the billing source.

**Plural AI proxy** is the default. Enable a matching Vertex Gemini model on
the proxy. The workbench pays for these calls. The CLI can use the first
configured model for background requests after a model switch. Check the proxy
credentials, egress policy and budget if requests fail.

For either personal option, enable `allowSubscriptionCredentials` on the
workbench and list native model IDs under the runner's `agy` entry. Use IDs
offered by the account and CLI version. For example, the pinned CLI offered
`models: [gemini-3.1-pro]` with direct API authentication in a local test.
Use the ACP model selector's value. The CLI sets thinking level separately,
so a legacy entry such as `gemini-3.1-pro-low` will not work here.
To offer both routes, list each ID explicitly, for example
`models: [vertex/gemini-3.5-flash, gemini-3.1-pro]`. Console only offers
the native ID for personal billing.
Confirm that the provider serves the model before enabling it.

Personal instances are private to the owner. Every process in the instance can
potentially use its account or egress rule. Personal model calls bypass the
workbench budget. You cannot share the instance, take a snapshot or restore
one into it.

**Google account** uses the [CLI sign-in flow](https://antigravity.google/docs/install/?tab=cli).
[Google Workspace](https://antigravity.google/docs/workspace/) requires CLI
1.5.31 or later and an eligible organization with Antigravity access and
billing enabled. Workspace usage may be billed to your organization.
Open the devbox chat and select **Sign in with Google**. Select **Continue
to Google**, sign in, then paste the one-time code into the Console dialog
and select **Verify code**. If the CLI prompts for a plan, select the plan
you want to use on this devbox. Only the owner can open this dialog. Console
checks the sign-in when you open a session or resume the devbox.
For troubleshooting, use `agy-devbox-login --status` to check the session and
`agy-devbox-login --logout` to sign out. Google determines the account's
entitlements. Console does not verify a paid subscription. The CLI keeps
its login and native conversation files in a private temporary home. If that
home is cleared, sign in again. Native imports can only see sessions in the
same home. Tools launched by this agent use the workspace Git configuration
but do not inherit Google cloud credentials from the devbox.

**Gemini API key** uses a key linked in **Profile → AI subscriptions**.
Restrict it to the Gemini API. Console checks [model listing](https://ai.google.dev/api/models)
and stores the key encrypted. The agent sends a placeholder. Egress replaces
the `x-goog-api-key` header for `generativelanguage.googleapis.com` and
limits direct traffic to streaming generation for permitted models. The CLI
can request a separate helper model. Unlisted helpers are denied. Relink a
key to rotate it. If you unlink it and create a new credential, start a new
instance to select it.

Before deploying either personal option, verify browser sign-in, key delivery,
billing and revocation on a test runner. Local CLI tests use synthetic responses.

### Import and test

Use **Import session** to open an Antigravity conversation created in the
same devbox home. The daemon looks up the original directory by session ID
and restores the transcript. A conversation already linked to a thread
disappears from the import list. If the directory is missing or resolves
outside the home after a restart, restore the original checkout before retrying.

The following tests use disposable homes, a local model gateway and a mock
workbench MCP server. They import a conversation created with `agy --print`,
restart the daemon and check tool denial, usage, cancellation and model
switching. They also cover missing Google sign-in, a simulated logout,
and recovery after a rejected proxy token or Gemini key. They require no
live credentials. Run them from
`go/deployment-operator` with the pinned CLI on your path.

```sh
AGY_BIN="$(command -v agy)" go test -count=1 -run TestAntigravity \
  ./pkg/devbox/daemon ./pkg/devbox/daemon/agents ./pkg/devbox/daemon/harness \
  ./pkg/devbox/gateway/core ./pkg/devbox/gateway/egress
```
