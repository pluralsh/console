#!/bin/sh
# Embedded in devbox-daemon. Runs as the devbox user during golden boot only.
set -eu
export AGY_CLI_DISABLE_AUTO_UPDATE=true
version=1.5.32
pin=${1:-}

check_cli() {
    actual=$("$1" --version)
    if [ -z "$actual" ] || { [ -n "$pin" ] && [ "$actual" != "$pin" ]; }; then
        echo "Expected Antigravity CLI $pin, found $actual in $1" >&2
        exit 1
    fi
    "$1" acp --help >/dev/null 2>&1 || { echo "Antigravity CLI lacks ACP support" >&2; exit 1; }
}

if [ -n "${2:-}" ]; then
    check_cli "$2"
    exit 0
fi
pin=${pin:-$version}
if [ "$pin" != "$version" ]; then
    echo "Automatic installation supports Antigravity CLI $version. Supply $pin in the runner image." >&2
    exit 1
fi

# Pin the archive and SHA-512 together from Google's CLI release manifests.
case "$(uname -m)" in
    x86_64) archive=linux-x64/cli_linux_x64.tar.gz
        sha=f6ad9a71eaedf44327e9923336b5997566d2c42a960871b7dc900b38fd6a8087b37f5d2a69d155ef885292c76de655cd70d0c4c29c9e0f5592bb7f6895125545 ;;
    aarch64) archive=linux-arm/cli_linux_arm64.tar.gz
        sha=b70c88fcc428517080a2b3978b517a85bcbded6ce90d72feb7b377ee3561536fcb58a18e4a250cc853ca2ee06a338a592541c940ae51c905bf6beec41232ee16 ;;
    *) echo "Unsupported architecture for Antigravity CLI" >&2; exit 1 ;;
esac
bin="$HOME/.local/bin"
mkdir -p "$bin"
tmp="$(mktemp -d "$bin/.agy-XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
echo "Downloading Antigravity CLI $version from storage.googleapis.com"
curl -q -fsS --connect-timeout 10 --max-time 180 --retry 2 --max-filesize 268435456 \
    "https://storage.googleapis.com/antigravity-public/antigravity-cli/${version}-6473668667244544/${archive}" -o "$tmp/agy.tgz"
printf '%s  %s\n' "$sha" "$tmp/agy.tgz" | sha512sum -c -
tar -xzf "$tmp/agy.tgz" -C "$tmp" antigravity
chmod 0755 "$tmp/antigravity"
check_cli "$tmp/antigravity"
mv -T "$tmp/antigravity" "$bin/agy"
command -v agy >/dev/null || { echo "Add $bin to the devbox PATH" >&2; exit 1; }
