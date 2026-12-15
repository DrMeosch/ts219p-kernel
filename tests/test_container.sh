#!/usr/bin/env bash
# scripts/container.sh with a fake engine that records its arguments (no podman/docker needed).
source "$(dirname "$0")/lib.sh"

mkdir -p "$TMP/bin"
cat > "$TMP/bin/fake-engine" <<'ENGINE'
#!/bin/sh
echo "$*" >> "$FAKE_LOG"
case "$1 $2" in
    "image inspect") [ -n "$FAKE_HAVE_IMAGE" ] ;;
    "info --format") echo "${FAKE_SECURITY:-[name=seccomp,profile=builtin]}" ;;
    *) exit 0 ;;
esac
ENGINE
chmod +x "$TMP/bin/fake-engine"
ln -s fake-engine "$TMP/bin/docker"
ln -s fake-engine "$TMP/bin/podman"

run_container() {   # run_container <engine> [VAR=value...]: runs it without a terminal
    local engine="$1"; shift
    : > "$TMP/log"
    env -u EXTRA_FRAGMENTS -u BASE_CONFIG "$@" FAKE_LOG="$TMP/log" CONTAINER_ENGINE="$TMP/bin/$engine" \
        "$ROOT/scripts/container.sh" source config build </dev/null
    cat "$TMP/log"
}

expect_rc 0 "docker, image missing" run_container docker
expect_out "^build -t ts219p-kernel-builder -f $ROOT/container/Containerfile $ROOT/container$" \
    "builds the image with container/ as the context"
expect_out "^run --rm --user $(id -u):$(id -g) -e HOME=/tmp -v $ROOT:/work:Z -w /work ts219p-kernel-builder make source config build$" \
    "docker runs as the calling user, without -t/-i when there is no terminal"

expect_rc 0 "docker, image present, settings in the environment" \
    run_container docker FAKE_HAVE_IMAGE=1 EXTRA_FRAGMENTS=90-trim BASE_CONFIG=defconfig
expect_out " -e BASE_CONFIG -e EXTRA_FRAGMENTS -v " "passes settings from the environment"
if grep -q '^build ' "$TMP/.cmd-output"; then
    echo "FAILED: rebuilt an existing image"; failures=$((failures + 1))
fi

expect_rc 0 "rootless docker" run_container docker FAKE_HAVE_IMAGE=1 FAKE_SECURITY="[name=seccomp name=rootless]"
expect_out "^run --rm --user 0:0 -v " "rootless docker runs as container root (= the calling user)"

expect_rc 0 "podman" run_container podman FAKE_HAVE_IMAGE=1
expect_out "^run --rm --userns=keep-id -v " "podman keeps the user namespace"

mkdir -p "$TMP/no-engine"
ln -s "$(command -v dirname)" "$TMP/no-engine/dirname"
expect_rc 1 "no engine" env PATH="$TMP/no-engine" CONTAINER_ENGINE= "$BASH" "$ROOT/scripts/container.sh" build
expect_out "need podman or docker" "says what is missing"
finish
