#!/usr/bin/env bash
# Fetch the kernel source for the tag to build and apply local patches.
# Usage: scripts/fetch-source.sh [tag]      (default: KERNEL_TAG or newest v<KERNEL_SERIES>.N)
source "$(dirname "$0")/lib.sh"
load_env

tag="${1:-$(resolve_tag)}"
src="$(src_dir "$tag")"
mkdir -p "$BUILD_DIR/src"

# Patches: patches/common/*.patch, then patches/<series>/*.patch, in name order.
mapfile -t patches < <(find "$REPO_ROOT/patches/common" "$REPO_ROOT/patches/$KERNEL_SERIES" \
    -maxdepth 1 -name '*.patch' 2>/dev/null | sort)
patch_hash="$(cat /dev/null "${patches[@]}" | sha256sum | cut -c1-16)"
stamp="$src/.ts219-patches"

if [[ -d "$src/.git" ]]; then
    have_tag="$(git -C "$src" describe --tags --exact-match HEAD 2>/dev/null || true)"
    [[ "$have_tag" == "$tag" ]] || die "$src exists but is at '${have_tag:-unknown}', not $tag; remove it"
    if [[ -f "$stamp" && "$(<"$stamp")" == "$patch_hash" ]]; then
        log "source $tag already present with the same patch set"
        printf '%s\n' "$src" > "$BUILD_DIR/current-src"
        exit 0
    fi
    log "patch set changed; resetting $src to $tag (build objects are kept)"
    git -C "$src" reset -q --hard "$tag"
else
    log "cloning $tag from $KERNEL_GIT_URL (shallow)"
    git clone -q --depth 1 --branch "$tag" "$KERNEL_GIT_URL" "$src"
fi

for p in "${patches[@]}"; do
    log "applying $(basename "$p")"
    git -C "$src" apply --check "$p" || die "patch does not apply to $tag: $p"
    git -C "$src" apply "$p"
done
printf '%s\n' "$patch_hash" > "$stamp"
printf '%s\n' "$src" > "$BUILD_DIR/current-src"
ok "source ready: $src (${#patches[@]} patch(es))"
