# Devbox images

Dockerfiles for the devbox sandbox and gateway images (DBX-49). All builds use
`./go` as the context, like the other deployment operator images.

| Image | Dockerfile | Contents |
|---|---|---|
| `ghcr.io/pluralsh/devbox-minimal` | `minimal.Dockerfile` | Environment image: every harness and ACP adapter, Node, Chromium, Xvfb, voxl, Playwright MCP, shell tools, `mise` (and a `devbox-daemon`, see below) |
| `ghcr.io/pluralsh/devbox-fat` | `fat.Dockerfile` | Environment image: `devbox-minimal` plus language toolchains, DevOps tools, cloud CLIs, the Bitbucket CLI `bkt` (`gh` and `glab` come from `devbox-minimal`), Docker Engine (with buildx and compose) and kind, which run only on microVM runners whose Agent Substrate allows privileged actors; `docker` starts `dockerd` on first use, under a supervisor that restarts it and never runs a second one; its sockets live on tmpfs, since the root filesystem's snapshots drop sockets |
| `ghcr.io/pluralsh/devbox-runtime-core` | `runtime-core.Dockerfile` | Runtime image: `devbox-daemon`, the coding agents (claude, codex, opencode, gemini, pi) with their ACP adapters, Playwright MCP, the Node they run on, and the installer that delivers them |
| `ghcr.io/pluralsh/devbox-gateway` | `gateway.Dockerfile` | `devbox-gateway` on distroless |
| `ghcr.io/pluralsh/devbox-voxl` | `voxl.Dockerfile` | a statically linked `voxl` at `/voxl` (amd64, arm64), which `devbox-minimal` copies |

`devbox-voxl` is published by `.github/workflows/devbox-voxl.yaml`, tagged with
voxl's version, from master (or a pull request that introduces a new version);
bump `VOXL_IMAGE` in `minimal.Dockerfile` with `VOXL_VERSION`. Its build context
is `dockerfiles/devbox`.

Both `devbox-minimal` and `devbox-fat` support [Antigravity CLI](examples/README.md#antigravity-cli).
The daemon installs it into the home during golden boot only for runners that declare `agy`;
`devbox-runtime-core` doesn't carry it. Because it lives in the home, an instance can't move to a
revision that installs it differently (another image or adapter pin).

## Environment and runtime

A devbox instance runs two images side by side:

- The **environment image** (`spec.image` of the `DevboxRunner`, `devbox-fat`
  by default) is what the user and the agents work in: tools, agents, browser.
  Users build their own `FROM devbox-minimal`, `FROM devbox-fat`, or from one
  of the bare bases in `base/` (see [Custom environment images](#custom-environment-images)).
- The **runtime image** (`devbox-runtime-core`) holds `devbox-daemon` and the
  coding agents. It isn't configurable per runner: the deployment operator uses
  the one of its own version, so every operator release delivers its daemon and
  agents, and their fixes, to every runner, whatever environment image the
  runner uses.

They meet in the home volume. The instance's actor has two containers, in this
order:

1. `devbox`, the environment image, started with
   `/bin/sh -c '<wait for the runtime, then exec it>'`.
2. `plural-runtime`, the runtime image. Its entrypoint
   (`devbox-runtime-installer`) installs the daemon and the components of the
   runner's `spec.agents` (plus Playwright MCP with the browser enabled), writes
   the install ID to `~/.plural-runtime/ready`, and stays alive:

   ```
   ~/.plural-runtime/ready                          sha256:<digest>+<hash of the agents>
   ~/.plural-runtime/components/<name>-<hash>/      one component, named after its content
   ~/.plural-runtime/sha256-<digest>-<hash>/        the install: manifest.json and bin/
   ```

   Components are listed in `runtime/components.json`. Node is one, and only the
   agents' launchers use it: it is not put on `PATH`, so it never shadows a
   repository's own Node.

Once `ready` names the install ID of the instance's template, the `devbox`
container execs the daemon from the home volume, which is PID 1 from then on,
as the image's user, with `DEVBOX_RUNTIME_DIR` naming the install. The daemon
reads its `manifest.json`, puts its `bin/` first on `PATH` and runs the agents
from there; the runtime's agents win over any the environment image has
(`/etc/devbox/image.json`), which only fills in agents the runtime doesn't
carry. Components are named after their content, so a runtime update copies
only the ones that changed. An install that matches is never rewritten (the
daemon may be running from it); anything else under `~/.plural-runtime` is
replaced or pruned. The directory is root-owned, but it is on the user's volume
and is not a security boundary: it is checked and repaired at every cold boot,
and the installer never follows links out of the home.

The `devbox-daemon` baked into `devbox-minimal` and `devbox-fat`, and their
`ENTRYPOINT`, are only used when the image is run on its own (`docker run`,
`test.sh`). The operator ignores both.

### Why it is built this way

Substrate only lets an existing actor move to a template with the same
volumes and, for its existing containers, the same mounts. The layout above is
what was found to work on Substrate v1.0.0 with gVisor (PROD-5487), and each
part is load-bearing:

- The `devbox` container must be first. gVisor files a volume's checkpoint
  under the first container that mounts it, and an instance moved to a template
  with another container first loses its home.
- The sidecar must keep running. An actor with an exited container can't be
  restored from a memory snapshot.
- The sidecar mounts the home at `/mnt/home`, not `/home/dev`.
- What a runner installs is copied into each of its instances' home volume and
  so into every snapshot, and a sync suspend costs about 5 ms per MB of home
  (measured on kind with gVisor). That is why only the runner's own agents are
  installed. Sizes on amd64: claude 320 MB, codex 320 MB, opencode 177 MB, pi
  with pi-mcp-adapter 190 MB, gemini 97 MB, Node 116 MB, the ACP adapters 5 MB
  together, the daemon 20 MB. A claude and codex runner copies about 0.8 GB;
  `test.sh runtime` enforces a budget on the whole image.

The microVM sandbox class has not been verified with this layout yet.

### Reproducible runtime builds

The operator pins the runtime by digest, and a new digest rolls a new template
revision on every runner. So the digest must only change when the daemon does:

- `runtime-src-hash.sh` hashes everything that decides the image's contents:
  the daemon's, installer's and manifest tool's own sources, the versions of the
  modules they link (not `go.mod`/`go.sum`, which change for dependencies they
  don't use), the Dockerfile (which pins the Go and Node images and the agents'
  versions), the bake file, and `runtime/` (the component spec and the build
  script).
  CD builds once per hash (`devbox-runtime-core:src-<hash>`) and later releases
  with the same hash only add their tags to that digest. A tag is only a name,
  so a release reuses a digest only if a release run of the CD workflow signed
  it (`cosign verify`), and builds it otherwise. Pull requests use their own
  `pr-src-<hash>` tags. The runtime build uses no registry cache, which pull
  requests can write.
- The build itself is reproducible (pinned toolchain and Node, pinned agent
  versions whose dependencies npm resolves as of two hours after each release
  (`--before`; see below for the limits), `-trimpath -buildid=`, the adapters bundled from a fixed
  path, `SOURCE_DATE_EPOCH=0`, `rewrite-timestamp`, no attestations or
  build-time labels), so the same sources give the same digest anyway.
- The daemon's version is the release that first built its sources. It can
  trail the operator's version by any distance; that means nothing changed.

If you add an input to the image, add it to `runtime-src-hash.sh` too, or a
release will ship the previous daemon.

To update an agent, change its `ARG` in `runtime-core.Dockerfile` (Renovate does
this); `test.sh versions` checks the pins against `dockerfiles/agent-harness`.
There are no lockfiles: an agent's dependencies resolve to the versions that
existed two hours after its release, and the build refuses a version younger than
that (Renovate waits two days). npm still prefers non-deprecated versions and
the current `latest` tag, so a dependency deprecated or retagged later can
change a component when the image is rebuilt; its hash in the manifest then
changes, and instances copy that component again.

Published by `.github/workflows/deployment-operator-cd-devbox.yaml` on
`go/deployment-operator/v*` tags, with `X.Y.Z` and `X.Y` tags, cosign-signed by
digest. The same workflow builds pull requests (`pr-<number>` and `sha-<sha>`
tags), runs `test.sh` against each pushed digest (`MINIMAL_IMAGE`, `FAT_IMAGE`,
`GATEWAY_IMAGE`, `RUNTIME_IMAGE`) and caches layers in `ghcr.io/pluralsh/console-cache`.
`.github/workflows/deployment-operator-ci-devbox.yaml` runs the static checks.

## Layout

- `rootfs/minimal/`: files copied into `devbox-minimal`: the skeleton dotfiles
  (`/etc/devbox/skel`), the shared shell setup that loads cloud identities
  (`/usr/local/lib/devbox/devbox.sh`) and the `dev` sudoers entry.
- `rootfs/fat/`: the `aws`, `gcloud` and `az` wrappers that load the daemon's
  federated identity environment before running the real CLI.
- `stub/`: a placeholder for `devbox-daemon` and `devbox-gateway`, used with
  `DAEMON_SOURCE=stub` / `GATEWAY_SOURCE=stub` to build and test the images
  before the real binaries compile. Never publish a stub build.
- `tests/`: container-structure-test configs. `common.yaml` is the image
  contract and the minimal image's contents, so it also applies to `devbox-fat`
  and to custom images.
- `runtime-src-hash.sh`: the source hash of `devbox-runtime-core` (see above).
- `runtime/`: what `devbox-runtime-core` carries besides the daemon: the
  component spec (`components.json`, with each component's npm package), the
  build script (`assemble.sh`) and the probe matrix (`probe-matrix.sh`).
- `base/`: bare environment images on Ubuntu (`ubuntu.Dockerfile`) and UBI 9
  (`ubi.Dockerfile`) that meet the contract and nothing more, to extend or copy.
- `examples/`: a sample custom image `FROM devbox-minimal` and the Antigravity runner.

## Testing

```bash
./test.sh                    # versions, lint, minimal, gateway, runtime, fat-check
./test.sh runtime            # the runtime image: install into a home volume, run the daemon and agents from it
runtime/probe-matrix.sh <runtime image>   # every agent's ACP handshake in Debian, Ubuntu 20.04, UBI 8; Alpine must report the missing glibc
./test.sh fat example        # full fat build and the example image (several GB)
./test.sh agy                # download Antigravity at golden boot, then probe ACP offline
DAEMON_SOURCE=stub ./test.sh minimal
```

`versions` fails if the runtime's agent pins drift from `dockerfiles/agent-harness`.
`lint` runs hadolint, `fat-check` runs `docker buildx build --check`, and the
build steps run container-structure-test plus a runtime check that the daemon is
PID 1, answers `/readyz` and exits promptly on `SIGTERM`. Test images are removed
afterwards unless `KEEP_IMAGES=1`.

## Custom environment images

The requirements for an environment image, the base images to build one from
and how to troubleshoot one are user documentation:
[Environment images](https://docs.plural.sh/plural-features/workbenches/devboxes/environment-images)
(source: `js/documentation/pages/plural-features/workbenches/devboxes/environment-images.md`).
Keep it in step with the contract below and with `runtime/probe-matrix.sh`,
which checks the glibc requirement against real distributions.

## Contract with devbox-daemon

What an environment image must provide for the daemon the runtime delivers.
The operator checks the label, the user and the trust directory when it
resolves the image; the rest fails the golden boot or its agent probe.

| What | Value |
|---|---|
| Shell | A POSIX shell at `/bin/sh` (`spec.runtime.shell` if it is elsewhere), with `sleep` on `PATH`. It starts the daemon, and the agents' launchers run with it |
| User | `dev` (1000:1000), declared numerically (`USER 1000:1000`), cwd `/home/dev` |
| Listen | `:80`; the daemon serves `GET /readyz` there |
| Labels | `sh.plural.devbox/contract=v1`, `sh.plural.devbox/flavor` (`minimal`, `fat`, `base-ubuntu`, `base-ubi` or your own) |
| Entrypoint | Not used by the operator. The base images keep `/usr/local/bin/devbox-daemon` so they run on their own |
| Skeleton | `/etc/devbox/skel/` (`$DEVBOX_SKEL_DIR`), copied into `/home/dev` on first boot without overwriting |
| Trust store | `/var/lib/devbox/trust/` (`$DEVBOX_TRUST_DIR`, owned by `dev`). Write `ca-bundle.pem` = the system bundle (`$DEVBOX_SYSTEM_CA_BUNDLE`, `/etc/ssl/certs/ca-certificates.crt` by default) + egress CA, replacing the build-time symlink. In `devbox-fat`, also import the egress CA into `java-cacerts` (PKCS12, password `changeit`) |
| Identities | `/run/plural/identity/<name>/token` (`$DEVBOX_IDENTITY_DIR`) plus `/run/plural/identity/env`, `KEY=value` lines loaded by shells and the cloud CLI wrappers |
| Subscription credentials | `/run/plural/agent-auth/` (the daemon's `--agent-auth-dir` default, mode 0700), e.g. `codex/auth.json` |
| Browser | `$DEVBOX_CHROMIUM` (`/usr/bin/chromium`), `Xvfb`, `voxl` (streams the display as H.264), `xsettingsd` (Chromium's scale for HiDPI viewers), `DISPLAY=:99`. `playwright-mcp` comes from the runtime |
| Agents | From the runtime (`$DEVBOX_RUNTIME_DIR/manifest.json`). Optionally `/etc/devbox/image.json` (`harness.ImageInfo`): `contract`, `flavor`, `daemonVersion`, `playwrightMcp` (command), and per agent its command, version and ACP command/args, for agents the runtime doesn't carry |
