#!/usr/bin/env bash
# Run make targets inside the Debian trixie build container (podman, or docker).
# Usage: scripts/container.sh <make target>...     e.g. scripts/container.sh source config build
# Build-side targets only: nas-state/deploy/verify/rollback need your SSH keys; run those on the host.
# config/nas.env applies inside the container as well; settings exported in the environment
# (e.g. EXTRA_FRAGMENTS="90-trim") are passed in and win over it, as on the host.
# Local engine: the repo is bind-mounted. Remote engine (endpoint from DOCKER_HOST, docker context,
# CONTAINER_HOST or podman connection is not a local unix:// socket): a bind mount would name a path on the remote machine, so the repo is copied
# into a per-checkout volume, built there as the image's builder user, and out/, logs/ and
# build/configs/ are copied back. The helper container and the volume are removed afterwards.
# NAS identity snapshots (nas-state/state*.txt) are never sent to a remote engine.
source "$(dirname "$0")/lib.sh"
engine="${CONTAINER_ENGINE:-$(command -v podman || command -v docker || true)}"
[[ -n "$engine" ]] || die "need podman or docker"
image="${BUILDER_IMAGE:-ts219p-kernel-builder}"

if ! "$engine" image inspect "$image" >/dev/null 2>&1; then
    # The Containerfile copies nothing in, so container/ is the whole build context.
    "$engine" build -t "$image" -f "$REPO_ROOT/container/Containerfile" "$REPO_ROOT/container"
fi

# The engine's effective endpoint (honours contexts and connections, not just the host variables).
host=
if [[ "$(basename "$engine")" == podman ]]; then
    case "$("$engine" info --format '{{.Host.ServiceIsRemote}}' 2>/dev/null || true)" in
        true) host=remote:// ;;
        false) host=unix:// ;;
        *) host="${CONTAINER_HOST:-}" ;;
    esac
else
    host="$("$engine" context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null || true)"
    [[ -n "$host" ]] || host="${DOCKER_HOST:-}"
fi
remote=
if [[ -n "$host" && "$host" != unix://* ]]; then remote=1; fi

run=(run --rm)
# A terminal only when there is one: CI runners and pipes have none, and -t fails there.
if [[ -t 0 && -t 1 ]]; then run+=(-it); fi
if [[ -n "$remote" ]]; then
    :       # the image's builder user; results come back through cp
elif [[ "$(basename "$engine")" == podman ]]; then
    run+=(--userns=keep-id)
elif [[ "$("$engine" info --format '{{.SecurityOptions}}' 2>/dev/null)" == *rootless* ]]; then
    run+=(--user 0:0)      # rootless docker: container root is the calling user
else
    # docker: write build/, out/ and logs/ as the calling user, not as the image's uid 1000.
    run+=(--user "$(id -u):$(id -g)" -e HOME=/tmp)
fi
for v in "${SETTINGS_VARS[@]}" ALLOW_MISSING_MODULES SOURCE_DATE_EPOCH KBUILD_BUILD_TIMESTAMP KBUILD_BUILD_VERSION; do
    if [[ -v $v ]]; then run+=(-e "$v"); fi
done

if [[ -z "$remote" ]]; then
    exec "$engine" "${run[@]}" -v "$REPO_ROOT:/work:Z" -w /work "$image" make "$@"
fi

id="ts219p-kernel-$(printf '%s' "$REPO_ROOT" | cksum | cut -d' ' -f1)"
cleanup() {
    "$engine" rm -f "$id" >/dev/null 2>&1 || true
    "$engine" volume rm -f "$id" >/dev/null 2>&1 || true
}
trap cleanup EXIT
cleanup
"$engine" volume create "$id" >/dev/null
"$engine" create --name "$id" --user 0:0 -v "$id:/work" "$image" true >/dev/null

# Sent: tracked and untracked-but-not-ignored files, plus the ignored local inputs (each file once).
log "copying the repo into volume $id"
{ git -C "$REPO_ROOT" ls-files -z -co --exclude-standard
  git -C "$REPO_ROOT" ls-files -z -o -i --exclude-standard -- config/nas.env nas-state patches; } |
    while IFS= read -r -d '' f; do
        if [[ -e "$REPO_ROOT/$f" || -L "$REPO_ROOT/$f" ]]; then printf '%s\0' "$f"; fi
    done |
    tar -C "$REPO_ROOT" --null --anchored --exclude=build --exclude=out --exclude=logs --exclude='nas-state/state*.txt' -T - -cf - |
    "$engine" cp - "$id:/work"
"$engine" run --rm --user 0:0 -v "$id:/work" "$image" chown -R builder:builder /work

rc=0
"$engine" "${run[@]}" -v "$id:/work" -w /work "$image" make "$@" || rc=$?

for d in out:"$OUT_DIR" logs:"$LOG_DIR" build/configs:"$BUILD_DIR/configs"; do
    mkdir -p "${d#*:}"
    "$engine" cp "$id:/work/${d%%:*}/." "${d#*:}" || warn "nothing to copy back from ${d%%:*}"
done
exit "$rc"
