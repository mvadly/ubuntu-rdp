FROM ubuntu:22.04 AS base

ENV DEBIAN_FRONTEND=noninteractive

RUN printf '%s\n' \
      'deb http://archive.ubuntu.com/ubuntu jammy main restricted universe multiverse' \
      'deb http://archive.ubuntu.com/ubuntu jammy-updates main restricted universe multiverse' \
      'deb http://security.ubuntu.com/ubuntu jammy-security main restricted universe multiverse' \
      > /etc/apt/sources.list \
 && rm -f /etc/apt/sources.list.d/*.sources \
 && apt-get update \
 && printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d \
 && chmod 755 /usr/sbin/policy-rc.d

FROM base AS online

COPY scripts/download-debs.sh /opt/xrdp-test/scripts/download-debs.sh

RUN chmod 755 /opt/xrdp-test/scripts/download-debs.sh \
 && /opt/xrdp-test/scripts/download-debs.sh --output /opt/xrdp-test/xrdp-offline-bundle

FROM base AS test

ENV container=docker

RUN apt-get install -y --no-install-recommends \
      systemd \
      systemd-sysv \
      dbus \
      iproute2 \
      procps \
 && rm -rf /var/lib/apt/lists/* \
 && mkdir -p /etc/gdm3 \
 && printf '%s\n' '[daemon]' '#WaylandEnable=true' '' '[security]' '' > /etc/gdm3/custom.conf

COPY --from=online /opt/xrdp-test/xrdp-offline-bundle /opt/xrdp-test/xrdp-offline-bundle
COPY scripts/install-rdp-offline.sh /opt/xrdp-test/scripts/install-rdp-offline.sh
COPY tests/assert.sh /opt/xrdp-test/tests/assert.sh

RUN chmod 755 /opt/xrdp-test/scripts/install-rdp-offline.sh /opt/xrdp-test/tests/assert.sh

STOPSIGNAL SIGRTMIN+3

CMD ["/sbin/init"]
