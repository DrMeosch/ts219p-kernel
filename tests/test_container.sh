#!/usr/bin/env bash
# scripts/container.sh with a fake engine that records its arguments (no podman/docker needed).
source "$(dirname "$0")/lib.sh"

mkdir -p "$TMP/bin"
cat > "$TMP/bin/fake-engine" <<'ENGINE'
#!/bin/sh
echo "$*" >> "$FAKE_LOG"
case "$1 $2" in
    "image inspect") [ -n "$FAKE_HAVE_IMAGE" ] ;;
    "cp -") cat >/dev/null ;;
    "cp -") cat >/dev/null ;;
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
    env -i PATH="$PATH" HOME="$HOME" "$@" FAKE_LOG="$TMP/log" CONTAINER_ENGINE="$TMP/bin/$engine" \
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

expect_rc 0 "build date settings" run_container docker FAKE_HAVE_IMAGE=1 SOURCE_DATE_EPOCH=1 KBUILD_BUILD_TIMESTAMP=x KBUILD_BUILD_VERSION=7
expect_out " -e SOURCE_DATE_EPOCH -e KBUILD_BUILD_TIMESTAMP -e KBUILD_BUILD_VERSION -v " "passes the build date settings"

# Remote engines: DOCKER_HOST (docker) / CONTAINER_HOST (podman) other than a unix:// socket.
for c in "docker DOCKER_HOST=tcp://h:2376 1" "docker DOCKER_HOST=ssh://u@h 1" "podman CONTAINER_HOST=ssh://u@h 1" \
         "docker DOCKER_HOST=unix:///run/docker.sock 0" "podman CONTAINER_HOST=unix:///run/podman.sock 0" "docker X=1 0"; do
    read -r eng setting want <<< "$c"
    expect_rc 0 "$eng $setting" run_container "$eng" FAKE_HAVE_IMAGE=1 "$setting"
    got=0; if grep -q '^volume create ' "$TMP/.cmd-output"; then got=1; fi
    if [[ $got != "$want" ]]; then echo "FAILED: $eng $setting remote=$got, expected $want"; failures=$((failures + 1)); fi
done

expect_rc 0 "remote docker" run_container docker FAKE_HAVE_IMAGE=1 DOCKER_HOST=tcp://h:2376 BASE_CONFIG=defconfig SOURCE_DATE_EPOCH=1 \
    OUT_DIR="$TMP/o" LOG_DIR="$TMP/l" BUILD_DIR="$TMP/b"
expect_out "^volume create ts219p-kernel-[0-9]+$" "creates a volume"
expect_out "^create --name ts219p-kernel-[0-9]+ --user 0:0 -v ts219p-kernel-[0-9]+:/work ts219p-kernel-builder true$" "creates the helper container"
expect_out "^cp - ts219p-kernel-[0-9]+:/work$" "copies the repo in"
expect_out "^run --rm --user 0:0 -v ts219p-kernel-[0-9]+:/work ts219p-kernel-builder chown -R builder:builder /work$" "hands the files to builder"
expect_out "^run --rm -e BASE_CONFIG -e SOURCE_DATE_EPOCH -v ts219p-kernel-[0-9]+:/work -w /work ts219p-kernel-builder make source config build$" "builds as the image user, settings forwarded"
expect_out "^cp ts219p-kernel-[0-9]+:/work/out/\. $TMP/o$" "copies out/ back"
expect_out "^cp ts219p-kernel-[0-9]+:/work/logs/\. $TMP/l$" "copies logs/ back"
expect_out "^cp ts219p-kernel-[0-9]+:/work/build/configs/\. $TMP/b/configs$" "copies build/configs back"
expect_out "^volume rm -f ts219p-kernel-[0-9]+$" "removes the volume"
if grep -q -- "$ROOT:/work" "$TMP/.cmd-output" || grep -q -- '--user [1-9]' "$TMP/.cmd-output"; then
    echo "FAILED: remote path bind-mounts the repo or runs as the caller"; failures=$((failures + 1))
fi
finish
