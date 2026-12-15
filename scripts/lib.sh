#!/usr/bin/env bash
# Shared helpers. Source this file; don't execute it.
# shellcheck disable=SC2034  # variables are used by the scripts that source this file

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$REPO_ROOT/build}"
OUT_DIR="${OUT_DIR:-$REPO_ROOT/out}"
LOG_DIR="${LOG_DIR:-$REPO_ROOT/logs}"
STATE_DIR="${STATE_DIR:-$REPO_ROOT/nas-state}"
FRAGMENT_DIR="$REPO_ROOT/config/fragments"
BASE_DIR="$REPO_ROOT/config/base"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*" >&2; }
warn() { printf '\033[1;33mWARN:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
ok()   { printf '\033[1;32mOK:\033[0m %s\n' "$*" >&2; }

# Settings read from config/nas.env. The same names set in the environment win over the file,
# so one-off overrides work: EXTRA_FRAGMENTS="90-trim" make config build
SETTINGS_VARS=(NAS_HOST NAS_USER NAS_SSH_OPTS KERNEL_SERIES KERNEL_TAG LOCALVERSION DEB_REVISION
    KERNEL_GIT_URL BASE_CONFIG KNOWN_GOOD_KERNEL FRAGMENTS EXTRA_FRAGMENTS DTB_NAME DTB_SUBDIR
    MTD_KERNEL_BYTES MTD_INITRD_BYTES SIZE_MARGIN_BYTES UIMAGE_LOAD_ADDR CROSS_COMPILE JOBS
    REQUIRED_MOUNTS REBOOT_WAIT_SECONDS)

# load_env: read config/nas.env (or $NAS_ENV), keep settings from the environment,
# apply defaults for anything unset.
load_env() {
    local env_file="${NAS_ENV:-$REPO_ROOT/config/nas.env}" v
    local -a from_env=()
    for v in "${SETTINGS_VARS[@]}"; do
        if [[ -v $v ]]; then from_env+=("$v=${!v}"); fi
    done
    if [[ -f "$env_file" ]]; then
        # shellcheck disable=SC1090
        source "$env_file"
    else
        warn "no $env_file; using defaults from config/nas.env.example"
        # shellcheck disable=SC1091
        source "$REPO_ROOT/config/nas.env.example"
    fi
    for v in "${from_env[@]}"; do
        printf -v "${v%%=*}" '%s' "${v#*=}"
    done
    : "${NAS_HOST:=nas.lan}" "${NAS_USER:=root}" "${NAS_SSH_OPTS:=}"
    : "${KERNEL_SERIES:=6.12}" "${KERNEL_TAG:=}" "${LOCALVERSION:=-kirkwood}" "${DEB_REVISION:=1}"
    : "${KERNEL_GIT_URL:=https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git}"
    : "${BASE_CONFIG:=nas}" "${KNOWN_GOOD_KERNEL:=}"
    : "${FRAGMENTS:=00-packaging 10-size 20-board-ts219 30-debian-userspace 40-local}"
    : "${EXTRA_FRAGMENTS:=}"
    : "${DTB_NAME:=kirkwood-ts219-6282.dtb}" "${DTB_SUBDIR:=marvell}"
    : "${MTD_KERNEL_BYTES:=3145728}" "${MTD_INITRD_BYTES:=12582912}" "${SIZE_MARGIN_BYTES:=65536}"
    : "${UIMAGE_LOAD_ADDR:=0x00008000}"
    : "${CROSS_COMPILE:=arm-linux-gnueabi-}" "${JOBS:=}"
    : "${REQUIRED_MOUNTS:=/ /data}" "${REBOOT_WAIT_SECONDS:=600}"
    [[ -n "$JOBS" ]] || JOBS="$(nproc)"
    export ARCH=arm CROSS_COMPILE
    # Read the known-good kernel recorded by fetch-nas-state.sh if not set explicitly.
    if [[ -z "$KNOWN_GOOD_KERNEL" && -f "$STATE_DIR/known-good-kernel.txt" ]]; then
        KNOWN_GOOD_KERNEL="$(<"$STATE_DIR/known-good-kernel.txt")"
    fi
}

# resolve_tag: print the tag to build (KERNEL_TAG, or the newest v<series>.N upstream).
resolve_tag() {
    if [[ -n "$KERNEL_TAG" ]]; then
        printf '%s\n' "$KERNEL_TAG"
        return
    fi
    local tag
    tag="$(git ls-remote --tags --refs "$KERNEL_GIT_URL" "refs/tags/v${KERNEL_SERIES}.*" \
        | awk -F/ '{print $3}' | grep -E "^v${KERNEL_SERIES//./\\.}\.[0-9]+$" | sort -V | tail -n1)"
    [[ -n "$tag" ]] || die "could not find any v${KERNEL_SERIES}.N tag at $KERNEL_GIT_URL"
    printf '%s\n' "$tag"
}

# src_dir <tag>: where the kernel tree for a tag lives.
src_dir() { printf '%s/src/linux-%s\n' "$BUILD_DIR" "${1#v}"; }

# current_src: the tree recorded by fetch-source.sh.
current_src() {
    [[ -f "$BUILD_DIR/current-src" ]] || die "no kernel source yet; run: make source"
    cat "$BUILD_DIR/current-src"
}

# build_timestamp <src>: the build date written into the kernel: SOURCE_DATE_EPOCH if set,
# else the date of the source commit. The clock time would differ on every build (version
# string, built-in initramfs, build ID) and with it the size of the compressed image.
build_timestamp() {
    local epoch="${SOURCE_DATE_EPOCH:-}"
    [[ -n "$epoch" ]] || epoch="$(git -C "$1" log -1 --format=%ct 2>/dev/null || true)"
    [[ -n "$epoch" ]] || return 0      # no git tree: the kernel uses the clock
    LC_ALL=C date -u -d "@$epoch"
}

# kmake <src> <args...>: make with the cross-compile settings and a fixed LOCALVERSION.
# LOCALVERSION= (empty, but set) stops setlocalversion from appending '+' to patched trees.
# Fixed build user, host, date and version (#DEB_REVISION, as bindeb-pkg uses) make the same
# tag, config and toolchain give the same image on any host or container.
kmake() {
    local src="$1"; shift
    KBUILD_BUILD_USER=ts219p-kernel KBUILD_BUILD_HOST=builder \
    KBUILD_BUILD_TIMESTAMP="${KBUILD_BUILD_TIMESTAMP:-$(build_timestamp "$src")}" \
    KBUILD_BUILD_VERSION="${KBUILD_BUILD_VERSION:-${DEB_REVISION:-1}}" \
    DEBEMAIL="ts219p-kernel@localhost" DEBFULLNAME="ts219p-kernel" KDEB_CHANGELOG_DIST=trixie \
    make -C "$src" ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" LOCALVERSION= -j"$JOBS" "$@"
}

# kernel_release <src>: e.g. 6.12.122-kirkwood
# Computed from kernelversion + CONFIG_LOCALVERSION, because `make kernelrelease` only
# sees CONFIG_LOCALVERSION after a build has generated include/config/auto.conf.
# Valid because LOCALVERSION_AUTO is off and kmake passes an empty LOCALVERSION.
kernel_release() {
    local v lv
    v="$(kmake "$1" -s kernelversion 2>/dev/null | tail -n1)"
    lv="$(sed -n 's/^CONFIG_LOCALVERSION="\(.*\)"$/\1/p' "$1/.config" 2>/dev/null)"
    printf '%s%s\n' "$v" "$lv"
}

# NAS access ------------------------------------------------------------------
need_cmds() {
    local c
    for c in "$@"; do command -v "$c" >/dev/null 2>&1 || die "missing command '$c' (run: make deps)"; done
}
nas_ssh() {
    # shellcheck disable=SC2086  # NAS_SSH_OPTS is intentionally word-split
    ssh $NAS_SSH_OPTS -o BatchMode=yes -o ConnectTimeout=10 "${NAS_USER}@${NAS_HOST}" "$@"
}
nas_scp() {
    # shellcheck disable=SC2086
    scp $NAS_SSH_OPTS -o BatchMode=yes -o ConnectTimeout=10 "$@"
}
nas_target() { printf '%s@%s' "$NAS_USER" "$NAS_HOST"; }

# need_nas: ssh/scp exist and the NAS answers (key-based login as NAS_USER).
need_nas() {
    need_cmds ssh scp
    nas_ssh true 2>/dev/null || die "cannot log in to $(nas_target) with SSH keys (check NAS_HOST/NAS_SSH_OPTS, ssh-copy-id)"
}

# confirm <question>: ask y/N on a terminal; ASSUME_YES=1 skips (only for humans who know why).
confirm() {
    [[ "${ASSUME_YES:-0}" == 1 ]] && return 0
    [[ -t 0 ]] || die "confirmation needed but no terminal: $1"
    local reply
    read -r -p "$1 [y/N] " reply
    [[ "$reply" == [yY] || "$reply" == [yY][eE][sS] ]]
}

timestamp() { date -u +%Y%m%dT%H%M%SZ; }

# known_good_from_snapshot <state.txt>: the known-good Debian kernel named in the snapshot's
# kernel-packages section (dpkg-query `${db:Status-Abbrev} ${Package} ${Version}` lines):
# the newest installed linux-image-<version>-marvell package, preferring held ones. The
# known-good kernel is held (AGENTS.md), so dpkg shows it as `hi`; an older Debian kernel that
# is merely installed shows `ii` and must not win. Prints nothing when there is none.
known_good_from_snapshot() {
    local pkgs
    pkgs="$(awk '/^### kernel-packages$/{f=1; next} /^### /{f=0}
        f && ($1 == "hi" || $1 == "ii") && $2 ~ /^linux-image-[0-9].*-marvell$/ {
            sub("^linux-image-", "", $2); print $1, $2 }' "$1")"
    { grep '^hi ' <<<"$pkgs" || grep '^ii ' <<<"$pkgs" || true; } | cut -d' ' -f2 | sort -V | tail -n1
}

# version_newer <a> <b>: true when kernel version <a> is newer than <b> (sort -V order),
# e.g. 6.12.10 is newer than 6.12.9. The one version comparison of the repo.
version_newer() {
    [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$1" ]]
}

# built_releases: the out/<release>/ names that contain a linux-image .deb, oldest first; none
# (and success) without out/. Not the out/<release>.TOO-BIG-*/ directories build.sh moves a
# kernel that does not fit to.
built_releases() {
    { find "$OUT_DIR" -mindepth 2 -maxdepth 2 -name 'linux-image-*_armel.deb' -printf '%h\n' 2>/dev/null || true; } \
        | xargs -r -n1 basename | { grep -v '\.TOO-BIG-' || true; } | sort -uV
}

# latest_built_release: newest out/<release>/ that actually contains a linux-image .deb.
latest_built_release() { built_releases | tail -n1; }
