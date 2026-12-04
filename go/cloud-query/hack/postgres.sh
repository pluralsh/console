#!/usr/bin/env bash

set -euo pipefail

# Use a predefined database provider and version
DB_PROVIDER="postgres"
DB_VERSION="pg15"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKSUM_FILE="${CHECKSUM_FILE:-${SCRIPT_DIR}/steampipe-extensions.sha256}"

OS="linux"
ARCH=""
DEST_DIR=""
PROVIDER=""
VERSION=""

# Usage function
usage() {
  echo "Usage: $0 -d <destination_directory> -p <aws|gcp|azure|vsphere> -v <version> [-a <amd64|arm64>]"
  echo "  -d  Destination directory where ${DB_PROVIDER} extensions will be unpacked"
  echo "  -p  Provider to download (aws,gcp,azure,vsphere)"
  echo "  -v  Specific version to download for the provider"
  echo "  -a  Target architecture (defaults to the host architecture)"
  echo "  -h  Display this help message"
  echo
  echo "Archives are verified against ${CHECKSUM_FILE}."
  exit 1
}

# Parse command line arguments
while getopts "a:d:p:v:h" opt; do
  case ${opt} in
    a) ARCH=${OPTARG} ;;
    d) DEST_DIR=${OPTARG} ;;
    p) PROVIDER=${OPTARG} ;;
    v) VERSION=${OPTARG} ;;
    h) usage ;;
    \?)
      echo "Invalid option: -${OPTARG}" 1>&2
      usage
      ;;
    :)
      echo "Option -${OPTARG} requires an argument" 1>&2
      usage
      ;;
  esac
done

if [ -z "${DEST_DIR}" ]; then
  echo "ERROR: Destination directory (-d) is required"
  usage
fi

if [ -z "${PROVIDER}" ]; then
  echo "ERROR: Provider (-p) is required. Supported providers are: aws, gcp, azure, vsphere."
  usage
fi

if [ -z "${VERSION}" ]; then
  echo "ERROR: Version (-v) is required. Please specify a ${PROVIDER} version to download."
  usage
fi

if [ -z "${ARCH}" ]; then
  case "$(uname -m)" in
    x86_64 | amd64) ARCH="amd64" ;;
    aarch64 | arm64) ARCH="arm64" ;;
    *)
      echo "ERROR: Unsupported architecture $(uname -m), pass -a explicitly"
      exit 1
      ;;
  esac
fi

mkdir -p "${DEST_DIR}"

# Function to check if plugin is already installed
check_plugin_installed() {
  local provider=$1
  [ -e "${DEST_DIR}/steampipe_${DB_PROVIDER}_${provider}.so" ]
}

# Look up the expected checksum for an archive from the checksum file
expected_checksum() {
  local key=$1
  awk -v key="${key}" '$1 !~ /^#/ && $2 == key { print $1; exit }' "${CHECKSUM_FILE}"
}

# Function to download, verify and unpack a plugin
download_plugin() {
  local provider=$1
  local version=$2

  if check_plugin_installed "${provider}"; then
    echo "Skipping download for ${provider} as it's already installed."
    return 0
  fi

  local archive="steampipe_${DB_PROVIDER}_${provider}.${DB_VERSION}.${OS}_${ARCH}.tar.gz"
  local download_url="https://github.com/pluralsh/steampipe-plugin-${provider}/releases/download/v${version}/${archive}"
  local checksum
  checksum="$(expected_checksum "${provider}/${version}/${archive}")"

  if [ -z "${checksum}" ]; then
    echo "ERROR: No checksum for ${provider}/${version}/${archive} in ${CHECKSUM_FILE}."
    echo "       Run hack/update-extension-checksums.sh after bumping extension versions."
    return 1
  fi

  local temp_dir
  temp_dir="$(mktemp -d)"
  trap 'rm -rf "${temp_dir}"' RETURN

  echo "Downloading ${DB_PROVIDER} extension from: ${download_url}"
  curl -fsSL --retry 3 -o "${temp_dir}/plugin.tar.gz" "${download_url}"

  echo "${checksum}  ${temp_dir}/plugin.tar.gz" | sha256sum -c -

  echo "Extracting ${provider} ${DB_PROVIDER} extension..."
  tar -xzf "${temp_dir}/plugin.tar.gz" -C "${DEST_DIR}" --strip-components=1
  rm -f "${DEST_DIR}/install.sh" "${DEST_DIR}/README.md"

  if ! check_plugin_installed "${provider}"; then
    echo "ERROR: Archive for ${provider} did not contain steampipe_${DB_PROVIDER}_${provider}.so"
    return 1
  fi

  echo "Successfully installed ${provider} ${DB_PROVIDER} extension to ${DEST_DIR}"
}

download_plugin "${PROVIDER}" "${VERSION}"
