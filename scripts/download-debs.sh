#!/usr/bin/env bash
set -Eeuo pipefail

readonly CODENAME="jammy"
readonly ARCH="amd64"
readonly PACKAGES=("xrdp" "xorgxrdp")

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
BUNDLE_DIR="${PROJECT_ROOT}/xrdp-offline-bundle"
FORCE=0

usage() {
  printf '%s\n' \
    "Usage: $(basename "$0") [-o|--output DIR] [-h|--help]" \
    "" \
    "Download xrdp, xorgxrdp and every dependency as .deb files." \
    "Run this on an online Ubuntu ${CODENAME} ${ARCH} machine." \
    "" \
    "Options:" \
    "  -o, --output DIR   Bundle directory (default: ${BUNDLE_DIR})" \
    "      --force        Skip Ubuntu ${CODENAME}/${ARCH} checks" \
    "  -h, --help         Show this help"
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

while (($#)); do
  case "$1" in
    -o|--output)
      (($# >= 2)) || die "$1 needs a directory"
      BUNDLE_DIR="$2"
      [[ $BUNDLE_DIR == /* ]] || BUNDLE_DIR="$(pwd)/${BUNDLE_DIR}"
      shift 2
      ;;
    --force)
      FORCE=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown option: $1"
      ;;
  esac
done

command -v apt-get >/dev/null 2>&1 || die "apt-get is required"
command -v apt-cache >/dev/null 2>&1 || die "apt-cache is required"
command -v dpkg >/dev/null 2>&1 || die "dpkg is required"
[[ -r /etc/os-release ]] || die "/etc/os-release is missing"
if ((FORCE == 0)); then
  . /etc/os-release
  [[ ${ID:-} == ubuntu ]] || die "this script is for Ubuntu only"
  [[ ${VERSION_CODENAME:-} == "$CODENAME" ]] || die "expected Ubuntu ${CODENAME}, got ${VERSION_CODENAME:-unknown}"
  [[ $(dpkg --print-architecture) == "$ARCH" ]] || die "expected ${ARCH}, got $(dpkg --print-architecture)"
fi

apt-cache show xrdp >/dev/null 2>&1 || die "xrdp metadata missing; run 'sudo apt update' first"
apt-cache show xorgxrdp >/dev/null 2>&1 || die "xorgxrdp metadata missing; run 'sudo apt update' first"

resolve_packages() {
  local raw=() pkg
  mapfile -t raw < <(
    {
      printf '%s\n' "${PACKAGES[@]}"
      apt-cache depends --recurse \
        --no-recommends --no-suggests \
        --no-conflicts --no-breaks --no-replaces --no-enhances \
        "${PACKAGES[@]}" 2>/dev/null \
        | awk '/^[^[:space:]]/ {print $1} /^[[:space:]]+Depends:/ {print $2}' \
        | tr -d '<>'
    } | sort -u
  )
  for pkg in "${raw[@]}"; do
    [[ $pkg =~ ^[a-z0-9][a-z0-9+.-]*$ ]] || continue
    if apt-cache show "$pkg" 2>/dev/null | awk '/^Package: / {found=1} END {exit !found}'; then
      printf '%s\n' "$pkg"
    fi
  done
}

mkdir -p "$BUNDLE_DIR"
find "$BUNDLE_DIR" -maxdepth 1 -type f \( -name '*.deb' -o -name 'SHA256SUMS' -o -name 'packages.txt' \) -delete

printf 'Resolving dependencies for: %s\n' "${PACKAGES[*]}"
mapfile -t resolved < <(resolve_packages)
((${#resolved[@]})) || die "could not resolve any packages"
printf 'Downloading %d packages into %s\n' "${#resolved[@]}" "$BUNDLE_DIR"
printf '%s\n' "${resolved[@]}" > "${BUNDLE_DIR}/packages.txt"

(cd "$BUNDLE_DIR" && apt-get download "${resolved[@]}")

shopt -s nullglob
local_debs=("${BUNDLE_DIR}"/*.deb)
shopt -u nullglob
((${#local_debs[@]})) || die "apt-get download produced no .deb files"

(cd "$BUNDLE_DIR" && sha256sum *.deb > SHA256SUMS)

printf 'Done. Deb files: %d, size: %s\n' "${#local_debs[@]}" "$(du -sh "$BUNDLE_DIR" | awk '{print $1}')"
printf 'Copy this directory to the offline machine: %s\n' "$BUNDLE_DIR"
