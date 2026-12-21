#!/usr/bin/env bash
set -Eeuo pipefail

readonly CODENAME="jammy"
readonly ARCH="amd64"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
BUNDLE_DIR="${PROJECT_ROOT}/xrdp-offline-bundle"
TARGET_USER=""
DRY_RUN=0
FORCE=0
NO_FIREWALL=0

usage() {
  printf '%s\n' \
    "Usage: $(basename "$0") [options]" \
    "" \
    "Install and enable xrdp from a local .deb bundle on Ubuntu ${CODENAME} ${ARCH}." \
    "" \
    "Options:" \
    "  -b, --bundle DIR   Bundle directory (default: ${BUNDLE_DIR})" \
    "  -u, --user USER    User for the GNOME RDP session (default: auto-detect)" \
    "  -n, --no-firewall  Do not open TCP 3389 with ufw" \
    "      --dry-run      Validate inputs and print planned changes only" \
    "      --force        Skip Ubuntu ${CODENAME}/${ARCH} checks" \
    "  -h, --help         Show this help"
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

while (($#)); do
  case "$1" in
    -b|--bundle)
      (($# >= 2)) || die "$1 needs a directory"
      BUNDLE_DIR="$2"
      shift 2
      ;;
    -u|--user)
      (($# >= 2)) || die "$1 needs a username"
      TARGET_USER="$2"
      shift 2
      ;;
    -n|--no-firewall)
      NO_FIREWALL=1
      shift
      ;;
    --dry-run)
      DRY_RUN=1
      shift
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

[[ $BUNDLE_DIR == /* ]] || BUNDLE_DIR="$(pwd)/${BUNDLE_DIR}"
if ((DRY_RUN == 0 && EUID != 0)); then
  die "run as root or use --dry-run"
fi

command -v dpkg >/dev/null 2>&1 || die "dpkg is required"
command -v dpkg-deb >/dev/null 2>&1 || die "dpkg-deb is required"
command -v systemctl >/dev/null 2>&1 || die "systemctl is required"

if ((FORCE == 0)); then
  [[ -r /etc/os-release ]] || die "/etc/os-release is missing"
  . /etc/os-release
  [[ ${ID:-} == ubuntu ]] || die "this script is for Ubuntu only"
  [[ ${VERSION_CODENAME:-} == "$CODENAME" ]] || die "expected Ubuntu ${CODENAME}, got ${VERSION_CODENAME:-unknown}"
  [[ $(dpkg --print-architecture) == "$ARCH" ]] || die "expected ${ARCH}, got $(dpkg --print-architecture)"
fi

[[ -d $BUNDLE_DIR ]] || die "bundle directory not found: ${BUNDLE_DIR}"
[[ -f ${BUNDLE_DIR}/SHA256SUMS ]] || die "SHA256SUMS missing in ${BUNDLE_DIR}"
(cd "$BUNDLE_DIR" && sha256sum -c SHA256SUMS >/dev/null) || die "checksum verification failed"

shopt -s nullglob
local_debs=("${BUNDLE_DIR}"/*.deb)
shopt -u nullglob
((${#local_debs[@]})) || die "no .deb files in ${BUNDLE_DIR}"

compgen -G "${BUNDLE_DIR}/xrdp_*.deb" >/dev/null || die "xrdp_*.deb is missing"
compgen -G "${BUNDLE_DIR}/xorgxrdp_*.deb" >/dev/null || die "xorgxrdp_*.deb is missing"

to_install=()
for deb in "${local_debs[@]}"; do
  pkg="$(dpkg-deb -f "$deb" Package)"
  ver="$(dpkg-deb -f "$deb" Version)"
  status="$(dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null || true)"
  installed="$(dpkg-query -W -f='${Version}' "$pkg" 2>/dev/null || true)"
  if [[ $status == 'install ok installed' ]]; then
    if [[ $installed == "$ver" ]]; then
      continue
    fi
    if dpkg --compare-versions "$installed" gt "$ver"; then
      printf 'SKIP: %s %s is newer than bundle %s\n' "$pkg" "$installed" "$ver"
      continue
    fi
  fi
  to_install+=("$deb")
done

if [[ -z $TARGET_USER ]]; then
  if [[ -n ${SUDO_USER:-} && ${SUDO_USER} != root ]] && id "${SUDO_USER}" >/dev/null 2>&1; then
    TARGET_USER="$SUDO_USER"
  else
    for home in /home/*; do
      [[ -d $home ]] || continue
      candidate="${home##*/}"
      uid="$(id -u "$candidate" 2>/dev/null)" || continue
      ((uid >= 1000)) || continue
      TARGET_USER="$candidate"
      break
    done
  fi
fi

[[ -n $TARGET_USER ]] || die "cannot detect RDP user; use --user"
id "$TARGET_USER" >/dev/null 2>&1 || die "user does not exist: ${TARGET_USER}"
USER_HOME="$(getent passwd "$TARGET_USER" | awk -F: '{print $6}')"
[[ -n $USER_HOME && -d $USER_HOME ]] || die "home directory not found for ${TARGET_USER}"

printf 'Bundle: %s\nDeb files: %d\nRDP user: %s\nMode: %s\n' \
  "$BUNDLE_DIR" "${#local_debs[@]}" "$TARGET_USER" "$([[ $DRY_RUN -eq 1 ]] && printf dry-run || printf install)"

if ((DRY_RUN)); then
  printf '[dry-run] dpkg -i %d .deb files\n' "${#to_install[@]}"
  printf '[dry-run] set WaylandEnable=false in /etc/gdm3/custom.conf\n'
  printf '[dry-run] rewrite /etc/xrdp/startwm.sh\n'
  printf '[dry-run] write %s/.xsession for %s\n' "$USER_HOME" "$TARGET_USER"
  printf '[dry-run] add xrdp to ssl-cert\n'
  printf '[dry-run] enable and start xrdp\n'
  printf '[dry-run] allow 3389/tcp with ufw\n'
  exit 0
fi

if ((${#to_install[@]})); then
  DEBIAN_FRONTEND=noninteractive dpkg -i "${to_install[@]}" \
    || die "dpkg failed; install missing dependencies or rebuild the bundle on an identical Ubuntu ${CODENAME} machine"
fi

dpkg-query -W -f='${Status}\n' xrdp xorgxrdp 2>/dev/null | grep -qx 'install ok installed' \
  || die "xrdp/xorgxrdp are not fully installed"

backup_file() {
  local file="$1"
  [[ -f $file ]] || return 0
  cp -a "$file" "${file}.bak.$(date +%Y%m%d%H%M%S)"
}

configure_wayland() {
  local conf="/etc/gdm3/custom.conf" tmp
  [[ -f $conf ]] || {
    printf 'SKIP: %s not found\n' "$conf"
    return 0
  }
  backup_file "$conf"
  tmp="$(mktemp)"
  awk '
    /^[[:space:]]*\[daemon\]/ {print; print "WaylandEnable=false"; inside=1; next}
    /^[[:space:]]*\[/ {inside=0}
    inside && /^[[:space:]]*#?[[:space:]]*WaylandEnable/ {next}
    {print}
  ' "$conf" > "$tmp"
  cat "$tmp" > "$conf"
  rm -f "$tmp"
  printf 'Configured: %s (Wayland disabled)\n' "$conf"
}

configure_startwm() {
  local file="/etc/xrdp/startwm.sh"
  backup_file "$file"
  cat > "$file" <<'EOF'
#!/bin/sh
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
unset XDG_RUNTIME_DIR
if [ -r /etc/default/locale ]; then
  . /etc/default/locale
  export LANG LANGUAGE
fi
. /etc/X11/Xsession
EOF
  chmod 755 "$file"
  printf 'Configured: %s\n' "$file"
}

configure_user_session() {
  local file="${USER_HOME}/.xsession"
  backup_file "$file"
  cat > "$file" <<'EOF'
#!/bin/sh
export GNOME_SHELL_SESSION_MODE=ubuntu
export XDG_CURRENT_DESKTOP=ubuntu:GNOME
exec /usr/bin/gnome-session --session=ubuntu
EOF
  chmod 755 "$file"
  chown "${TARGET_USER}:$(id -gn "$TARGET_USER")" "$file"
  printf 'Configured: %s\n' "$file"
}

configure_xrdp_group() {
  getent group ssl-cert >/dev/null 2>&1 || {
    printf 'SKIP: ssl-cert group not found\n'
    return 0
  }
  if id -nG xrdp 2>/dev/null | grep -qw ssl-cert; then
    printf 'Already configured: xrdp in ssl-cert\n'
    return 0
  fi
  usermod -aG ssl-cert xrdp
  printf 'Configured: xrdp added to ssl-cert\n'
}

enable_services() {
  systemctl enable --now xrdp
  if systemctl cat xrdp-sesman.service >/dev/null 2>&1; then
    systemctl enable --now xrdp-sesman
  fi
  systemctl try-restart gdm3 >/dev/null 2>&1 || true
  printf 'Services enabled: xrdp\n'
}

configure_firewall() {
  if ((NO_FIREWALL)); then
    printf 'SKIP: firewall changes disabled\n'
    return 0
  fi
  if ! command -v ufw >/dev/null 2>&1; then
    printf 'SKIP: ufw not installed\n'
    return 0
  fi
  if ufw status 2>/dev/null | grep -q '^Status: active'; then
    ufw allow 3389/tcp >/dev/null
    printf 'Firewall: TCP 3389 allowed\n'
  else
    printf 'SKIP: ufw is inactive\n'
  fi
}

systemctl daemon-reload
configure_wayland
configure_startwm
configure_user_session
configure_xrdp_group
enable_services
configure_firewall

systemctl is-active --quiet xrdp || die "xrdp service is not active; check /var/log/xrdp.log"
if command -v ss >/dev/null 2>&1; then
  ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ':3389$' \
    || die "nothing is listening on TCP 3389; check /var/log/xrdp.log"
else
  printf 'SKIP: ss not available, port check omitted\n'
fi

printf 'RDP ready: rdp://%s (user: %s)\n' "$(hostname -I 2>/dev/null | awk '{print $1}')" "$TARGET_USER"
printf 'Logs: /var/log/xrdp.log /var/log/xrdp-sesman.log %s/.xsession-errors\n' "$USER_HOME"
