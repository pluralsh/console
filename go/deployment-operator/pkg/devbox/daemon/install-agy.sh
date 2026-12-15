#!/bin/sh
# Embedded in devbox-daemon. Runs as the devbox user during golden boot only.
set -eu
export AGY_CLI_DISABLE_AUTO_UPDATE=true
version=1.5.30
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
        sha=de52a594377781005cf96e28736e15f9e198abec6c473a366ada3c96072798d37a6327c8af4e6297e9bada5f3a1419c686588d85d09ac59a38335525d99dc868 ;;
    aarch64) archive=linux-arm/cli_linux_arm64.tar.gz
        sha=9d8cd240217558b6bfd78d1128f61972266e2da8461f1c0a099e211042847863c50bc9873232f3927b123901585faa8513375b614cd4318817452b41562f0e83 ;;
    *) echo "Unsupported architecture for Antigravity CLI" >&2; exit 1 ;;
esac
bin="$HOME/.local/bin"
mkdir -p "$bin"
tmp="$(mktemp -d "$bin/.agy-XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
echo "Downloading Antigravity CLI $version from storage.googleapis.com"
curl -q -fsS --connect-timeout 10 --max-time 180 --retry 2 --max-filesize 268435456 \
    "https://storage.googleapis.com/antigravity-public/antigravity-cli/${version}-6546581994995712/${archive}" -o "$tmp/agy.tgz"
printf '%s  %s\n' "$sha" "$tmp/agy.tgz" | sha512sum -c -
tar -xzf "$tmp/agy.tgz" -C "$tmp" antigravity
chmod 0755 "$tmp/antigravity"
check_cli "$tmp/antigravity"
mv -T "$tmp/antigravity" "$bin/agy"
command -v agy >/dev/null || { echo "Add $bin to the devbox PATH" >&2; exit 1; }
