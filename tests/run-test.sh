#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONTAINER_STARTED=0
KEEP_ON_FAILURE=0

die() {
  printf 'ERROR: %s\n' "$*" >&2
  if ((CONTAINER_STARTED)); then
    KEEP_ON_FAILURE=1
  fi
  exit 1
}

command -v docker >/dev/null 2>&1 || die "docker CLI not found"
docker compose version >/dev/null 2>&1 || die "docker compose v2 is required"

HOST_PORT="${RDP_HOST_PORT:-3389}"
[[ $HOST_PORT =~ ^[0-9]+$ ]] || die "RDP_HOST_PORT must be numeric"

cleanup() {
  if ((KEEP_ON_FAILURE)); then
    printf '%s\n' 'Container kept for inspection: docker compose logs xrdp-test'
  else
    docker compose down --remove-orphans >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

docker compose build
docker compose up -d
CONTAINER_STARTED=1

deadline=$((SECONDS + 90))
until docker compose exec -T xrdp-test test -d /run/systemd/system >/dev/null 2>&1; do
  if ((SECONDS >= deadline)); then
    docker compose logs --tail=100 xrdp-test >&2 || true
    die "systemd did not start in the container"
  fi
  sleep 1
done

docker compose exec -T xrdp-test \
  /opt/xrdp-test/scripts/install-rdp-offline.sh \
  --user root \
  --bundle /opt/xrdp-test/xrdp-offline-bundle \
  || die "installer failed"

docker compose exec -T xrdp-test /opt/xrdp-test/tests/assert.sh \
  || die "assertions failed"

if command -v timeout >/dev/null 2>&1; then
  timeout 5 bash -c "exec 3<>/dev/tcp/127.0.0.1/${HOST_PORT}" >/dev/null 2>&1 \
    || die "host cannot reach 127.0.0.1:${HOST_PORT}"
  printf 'PASS: host reached 127.0.0.1:%s\n' "$HOST_PORT"
fi

printf '%s\n' 'TEST OK'
