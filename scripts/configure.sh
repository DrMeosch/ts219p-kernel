#!/usr/bin/env bash
# Build the kernel .config: base config + fragments, then olddefconfig and checks.
# Usage: scripts/configure.sh
source "$(dirname "$0")/lib.sh"
load_env

src="$(current_src)"
cfg="$src/.config"

case "$BASE_CONFIG" in
    nas)
        [[ -n "$KNOWN_GOOD_KERNEL" ]] || die "KNOWN_GOOD_KERNEL unknown; run: make nas-state (or set it in config/nas.env)"
        base="$BASE_DIR/config-$KNOWN_GOOD_KERNEL"
        [[ -f "$base" ]] || die "missing $base; run: make nas-state"
        log "base: $base"
        cp "$base" "$cfg"
        ;;
    defconfig)
        log "base: mvebu_v5_defconfig (upstream)"
        kmake "$src" -s mvebu_v5_defconfig
        FRAGMENTS="$FRAGMENTS 35-defconfig-extras"
        ;;
    *) die "BASE_CONFIG must be 'nas' or 'defconfig', not '$BASE_CONFIG'" ;;
esac

frag_files=()
for f in $FRAGMENTS $EXTRA_FRAGMENTS; do
    path="$FRAGMENT_DIR/$f.config"
    [[ -f "$path" ]] || die "fragment not found: $path"
    frag_files+=("$path")
done

log "merging fragments: $FRAGMENTS $EXTRA_FRAGMENTS"
# merge_config.sh -m only merges; olddefconfig below resolves dependencies.
(cd "$src" && ARCH=arm CROSS_COMPILE="$CROSS_COMPILE" \
    scripts/kconfig/merge_config.sh -m -O "$src" "$cfg" "${frag_files[@]}" >"$BUILD_DIR/merge_config.log" 2>&1) \
    || { cat "$BUILD_DIR/merge_config.log" >&2; die "merge_config.sh failed"; }

"$src/scripts/config" --file "$cfg" --set-str LOCALVERSION "$LOCALVERSION" --disable LOCALVERSION_AUTO
kmake "$src" -s olddefconfig

# Report fragment values that Kconfig silently dropped (unknown symbol or unmet dependency).
"$REPO_ROOT/scripts/check-fragments.sh" "$cfg" "${frag_files[@]}" || true

"$REPO_ROOT/scripts/check-config.sh" "$cfg" "$REPO_ROOT/config/required.list"

release="$(kernel_release "$src")"
mkdir -p "$BUILD_DIR/configs"
cp "$cfg" "$BUILD_DIR/configs/config-$release"
ok "configured $release (saved build/configs/config-$release)"
