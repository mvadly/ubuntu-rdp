#!/usr/bin/env bash
set -Eeuo pipefail

BUNDLE_DIR="/opt/xrdp-test/xrdp-offline-bundle"
fail=0

check() {
  local desc="$1"
  shift
  if "$@"; then
    printf 'PASS: %s\n' "$desc"
  else
    printf 'FAIL: %s\n' "$desc" >&2
    fail=1
  fi
}

package_installed() {
  test "$(dpkg-query -W -f='${Status}' "$1" 2>/dev/null)" = 'install ok installed'
}

wayland_disabled() {
  test "$(grep -c '^WaylandEnable=false$' /etc/gdm3/custom.conf)" = 1 \
    && ! grep -q '^WaylandEnable=true$' /etc/gdm3/custom.conf
}

xrdp_in_ssl_cert() {
  id -nG xrdp 2>/dev/null | grep -qw ssl-cert
}

port_listening() {
  ss -ltn 2>/dev/null | awk '{print $4}' | grep -q ':3389$'
}

dpkg_clean() {
  test -z "$(dpkg --audit 2>/dev/null)"
}

bundle_valid() {
  (cd "$BUNDLE_DIR" && sha256sum -c SHA256SUMS >/dev/null)
}

check "bundle checksum" bundle_valid
check "xrdp installed" package_installed xrdp
check "xorgxrdp installed" package_installed xorgxrdp
check "dpkg audit clean" dpkg_clean
check "Wayland disabled" wayland_disabled
check "startwm delegates to Xsession" grep -qxF '. /etc/X11/Xsession' /etc/xrdp/startwm.sh
check "GNOME .xsession" grep -qxF 'exec /usr/bin/gnome-session --session=ubuntu' /root/.xsession
check "xrdp in ssl-cert" xrdp_in_ssl_cert
check "xrdp service active" systemctl is-active --quiet xrdp
check "TCP 3389 listening" port_listening

if ((fail)); then
  printf '%s\n' '--- /var/log/xrdp.log ---'
  tail -n 40 /var/log/xrdp.log 2>/dev/null || true
  printf '%s\n' '--- /var/log/xrdp-sesman.log ---'
  tail -n 40 /var/log/xrdp-sesman.log 2>/dev/null || true
  printf '%s\n' 'ASSERT FAILED'
  exit 1
fi

printf '%s\n' 'ASSERT OK'
