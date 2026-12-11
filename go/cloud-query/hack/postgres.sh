#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "Usage: $0 -d <directory> -p <provider> -v <version> [-a <linux arch>] [-s <sha256>]"
}

arch= checksum= dest= provider= version=
while getopts 'a:d:p:s:v:h' opt; do
  case "$opt" in
    a) arch=$OPTARG ;;
    d) dest=$OPTARG ;;
    p) provider=$OPTARG ;;
    s) checksum=$OPTARG ;;
    v) version=$OPTARG ;;
    h) usage; exit 0 ;;
    *) usage >&2; exit 1 ;;
  esac
done
if [[ -z "$dest" || -z "$provider" || -z "$version" ]]; then
  usage >&2
  exit 1
fi

library="steampipe_postgres_${provider}"
if [[ -z "$checksum" && -f "$dest/$library.so" ]]; then
  exit 0
fi
os=linux
if [[ -z "$arch" ]]; then
  # The local Makefile also downloads binaries for the developer's platform.
  arch=$(go env GOARCH)
  os=$(go env GOOS)
fi
archive="$library.pg15.${os}_${arch}.tar.gz"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL --retry 3 -o "$tmp/$archive" \
  "https://github.com/pluralsh/steampipe-plugin-$provider/releases/download/v$version/$archive"
if [[ -n "$checksum" ]]; then
  echo "$checksum  $tmp/$archive" | sha256sum -c -
fi
tar -xzf "$tmp/$archive" -C "$tmp" --strip-components=1
mkdir -p "$dest"
cp "$tmp/$library.so" "$tmp/$library.control" "$tmp/$library"*.sql "$dest/"
