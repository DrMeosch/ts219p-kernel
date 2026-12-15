#!/usr/bin/env bash
# Install build dependencies on a Debian/Ubuntu build host (amd64 or arm64).
# Usage: scripts/setup-host.sh        (uses sudo when not root)
set -euo pipefail
pkgs=(
    crossbuild-essential-armel gcc-arm-linux-gnueabi   # armel cross compiler
    build-essential bc bison flex libssl-dev libelf-dev # kernel build
    rsync kmod cpio xz-utils git                        # kernel build + packaging
    ca-certificates                                     # git clone over https (make source)
    dpkg-dev debhelper fakeroot                         # bindeb-pkg
    u-boot-tools                                        # mkimage for the flash size check
    shellcheck jq                                       # make lint, make test
    openssh-client                                      # NAS access (ssh, scp)
)
sudo=""; [[ $(id -u) -eq 0 ]] || sudo="sudo"
$sudo apt-get update
$sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends "${pkgs[@]}"
arm-linux-gnueabi-gcc --version | head -n1
echo "OK: build host ready"
