#!/usr/bin/env bash
# Run make targets inside the Debian trixie build container (podman, or docker).
# Usage: scripts/container.sh <make target>...     e.g. scripts/container.sh source config build
# Build-side targets only: nas-state/deploy/verify/rollback need your SSH keys; run those on the host.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
engine="${CONTAINER_ENGINE:-$(command -v podman || command -v docker || true)}"
[[ -n "$engine" ]] || { echo "ERROR: need podman or docker" >&2; exit 1; }
image="${BUILDER_IMAGE:-ts219p-kernel-builder}"

if ! "$engine" image inspect "$image" >/dev/null 2>&1; then
    "$engine" build -t "$image" -f "$REPO_ROOT/container/Containerfile" "$REPO_ROOT"
fi

userns=()
[[ "$(basename "$engine")" == podman ]] && userns=(--userns=keep-id)
exec "$engine" run --rm -it "${userns[@]}" -v "$REPO_ROOT:/work:Z" -w /work "$image" make "$@"
