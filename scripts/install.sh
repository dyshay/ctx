#!/usr/bin/env bash
set -euo pipefail

# Installs the ctx CLI from GitHub Releases, verifies its SHA-256 checksum, then
# runs `ctx setup` to index discovered local history. ctx runs fully locally:
# it makes no network requests of its own. This script is the only network step.

CTX_REPO="${CTX_REPO:-dyshay/ctx}"

usage() {
  cat <<'USAGE'
usage: install.sh [--version TAG] [--platform PLATFORM] [--bin-dir DIR] [--no-setup] [--no-man] [--dry-run]

Downloads the ctx binary for this host from the GitHub Releases of the
configured repository (default: dyshay/ctx), verifies its SHA-256 checksum, and
installs it. By default it installs the latest release.

Options:
  --version TAG    Release tag to install (e.g. v0.1.0). Defaults to the latest.
  --platform PLATFORM  linux-x64, macos-arm64, macos-x64, or freebsd-x64.
                       Defaults to the current host when it can be detected.
  --bin-dir DIR    Install directory. Defaults to $HOME/.local/bin.
  --man-dir DIR    Man page directory. Defaults to $HOME/.local/share/man/man1.
  --no-setup       Install only; do not run ctx setup after install.
  --no-man         Do not install generated man pages.
  --dry-run        Print the planned install without downloading.
  -h, --help       Show this help.

Environment:
  CTX_REPO         GitHub owner/repo to install from (default: dyshay/ctx).

Quick install:
  curl -fsSL https://raw.githubusercontent.com/dyshay/ctx/main/scripts/install.sh | sh
USAGE
}

fail() {
  printf 'install.sh: %s\n' "$*" >&2
  exit 1
}

detect_platform() {
  local os arch
  os="$(uname -s 2>/dev/null || printf unknown)"
  arch="$(uname -m 2>/dev/null || printf unknown)"

  case "${os}:${arch}" in
    Linux:x86_64|Linux:amd64)
      printf 'linux-x64'
      ;;
    Darwin:arm64|Darwin:aarch64)
      printf 'macos-arm64'
      ;;
    Darwin:x86_64|Darwin:amd64)
      printf 'macos-x64'
      ;;
    FreeBSD:x86_64|FreeBSD:amd64)
      printf 'freebsd-x64'
      ;;
    *)
      return 1
      ;;
  esac
}

download_file() {
  local url="$1"
  local dest="$2"

  case "${url}" in
    https://*) ;;
    *) fail "refusing non-HTTPS download URL: ${url}" ;;
  esac

  if command -v curl >/dev/null 2>&1; then
    curl --proto '=https' --tlsv1.2 -fsSL --retry 3 --connect-timeout 20 "${url}" -o "${dest}"
    return 0
  fi
  if command -v wget >/dev/null 2>&1; then
    wget --https-only -q -O "${dest}" "${url}"
    return 0
  fi
  fail "curl or wget is required for HTTPS downloads"
}

sha256_file() {
  local path="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "${path}" | awk '{ print $1 }'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "${path}" | awk '{ print $1 }'
  elif command -v sha256 >/dev/null 2>&1; then
    sha256 -q "${path}"
  else
    fail "sha256sum, shasum, or sha256 is required"
  fi
}

version=""
platform=""
bin_dir="${HOME:-}/.local/bin"
man_dir="${CTX_MAN_DIR:-${HOME:-}/.local/share/man/man1}"
dry_run=0
run_setup=1
install_man=1

while (($# > 0)); do
  case "$1" in
    --version) shift; version="${1:-}" ;;
    --platform) shift; platform="${1:-}" ;;
    --bin-dir) shift; bin_dir="${1:-}" ;;
    --man-dir) shift; man_dir="${1:-}" ;;
    --no-setup) run_setup=0 ;;
    --no-man) install_man=0 ;;
    --dry-run) dry_run=1 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
  shift || true
done

test -n "${bin_dir}" || fail "--bin-dir cannot be empty"
test -n "${man_dir}" || fail "--man-dir cannot be empty"

if [[ -z "${platform}" ]]; then
  platform="$(detect_platform)" || fail "cannot detect this host platform; pass --platform"
fi

case "${platform}" in
  linux-x64|macos-arm64|macos-x64|freebsd-x64) ;;
  *) fail "unsupported platform: ${platform}" ;;
esac

asset="ctx-${platform}"
if [[ -n "${version}" ]]; then
  base_url="https://github.com/${CTX_REPO}/releases/download/${version}"
  release_desc="${version}"
else
  base_url="https://github.com/${CTX_REPO}/releases/latest/download"
  release_desc="latest"
fi

install_path="${bin_dir%/}/ctx"

printf 'ctx install plan: repo=%s release=%s platform=%s bin=%s\n' \
  "${CTX_REPO}" "${release_desc}" "${platform}" "${install_path}"
if ((install_man)); then
  printf 'ctx man page plan: dir=%s\n' "${man_dir}"
fi

if ((dry_run)); then
  exit 0
fi

tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/ctx-install.XXXXXX")"
trap 'rm -rf "${tmp_dir}"' EXIT

download_path="${tmp_dir}/${asset}"
download_file "${base_url}/${asset}" "${download_path}"

# Checksum verification: the release ships a matching <asset>.sha256 file.
checksum_path="${tmp_dir}/${asset}.sha256"
if download_file "${base_url}/${asset}.sha256" "${checksum_path}" 2>/dev/null; then
  expected="$(awk '{ print $1 }' "${checksum_path}")"
  [[ "${expected}" =~ ^[0-9a-fA-F]{64}$ ]] || fail "published checksum for ${asset} is not a SHA-256 digest"
  actual="$(sha256_file "${download_path}")"
  if [[ "${actual,,}" != "${expected,,}" ]]; then
    fail "checksum mismatch for ${asset}: expected ${expected}, got ${actual}"
  fi
  printf 'verified %s sha256=%s\n' "${asset}" "${actual}"
else
  printf 'warning: no published checksum for %s; skipping verification\n' "${asset}" >&2
fi

mkdir -p "${bin_dir}"
install -m 0755 "${download_path}" "${install_path}"
printf 'installed ctx to %s\n' "${install_path}"

if [[ "${CTX_INSTALL_NO_MAN:-0}" == "1" ]]; then
  install_man=0
fi
if ((install_man)); then
  mkdir -p "${man_dir}"
  if "${install_path}" docs man --out "${man_dir}"; then
    printf 'installed ctx man pages to %s\n' "${man_dir}"
  else
    printf 'warning: failed to install ctx man pages to %s\n' "${man_dir}" >&2
  fi
fi

if [[ "${CTX_INSTALL_NO_SETUP:-0}" == "1" ]]; then
  run_setup=0
fi
if ((run_setup)); then
  setup_progress="${CTX_SETUP_PROGRESS:-auto}"
  printf 'running ctx setup to index local history (pass --no-setup or set CTX_INSTALL_NO_SETUP=1 to skip next time)\n'
  "${install_path}" setup --progress "${setup_progress}"
else
  printf 'setup skipped; run %s setup to index local history\n' "${install_path}"
fi
