#!/usr/bin/env bash
# Run make targets inside the Debian trixie build container (podman, or docker).
# Usage: scripts/container.sh <make target>...     e.g. scripts/container.sh source config build
# Build-side targets only: nas-state/deploy/verify/rollback need your SSH keys; run those on the host.
# config/nas.env applies inside the container as well; settings exported in the environment
# (e.g. EXTRA_FRAGMENTS="90-trim") are passed in and win over it, as on the host.
source "$(dirname "$0")/lib.sh"
engine="${CONTAINER_ENGINE:-$(command -v podman || command -v docker || true)}"
[[ -n "$engine" ]] || die "need podman or docker"
image="${BUILDER_IMAGE:-ts219p-kernel-builder}"

if ! "$engine" image inspect "$image" >/dev/null 2>&1; then
    # The Containerfile copies nothing in, so container/ is the whole build context.
    "$engine" build -t "$image" -f "$REPO_ROOT/container/Containerfile" "$REPO_ROOT/container"
fi

run=(run --rm)
# A terminal only when there is one: CI runners and pipes have none, and -t fails there.
if [[ -t 0 && -t 1 ]]; then run+=(-it); fi
if [[ "$(basename "$engine")" == podman ]]; then
    run+=(--userns=keep-id)
elif [[ "$("$engine" info --format '{{.SecurityOptions}}' 2>/dev/null)" == *rootless* ]]; then
    run+=(--user 0:0)      # rootless docker: container root is the calling user
else
    # docker: write build/, out/ and logs/ as the calling user, not as the image's uid 1000.
    run+=(--user "$(id -u):$(id -g)" -e HOME=/tmp)
fi
for v in "${SETTINGS_VARS[@]}" ALLOW_MISSING_MODULES; do
    if [[ -v $v ]]; then run+=(-e "$v"); fi
done
exec "$engine" "${run[@]}" -v "$REPO_ROOT:/work:Z" -w /work "$image" make "$@"
