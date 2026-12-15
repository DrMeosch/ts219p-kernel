#!/usr/bin/env bash
# Helpers for the GitHub Actions workflow (.github/workflows/ci.yml). They also run locally.
# Usage:
#   scripts/ci.sh settings [<ref_type> <ref_name>]   KEY=value lines for $GITHUB_ENV
#   scripts/ci.sh collect [<tag> <deb_revision>]     check out/<release>/; release= and dir= for $GITHUB_OUTPUT
#   scripts/ci.sh summary [<console_log>]            Markdown job summary of the build
#   scripts/ci.sh publish <tag> <dir>                attach <dir> to the GitHub Release <tag> (gh)
# ref_type/ref_name default to GITHUB_REF_TYPE/GITHUB_REF_NAME (set by GitHub Actions).
source "$(dirname "$0")/lib.sh"

# base_config: nas when config/base holds the snapshot of the known-good kernel, defconfig when
# there is no snapshot yet. A snapshot without a matching known-good kernel name is an error,
# not a silent defconfig build.
base_config() {
    load_env
    if [[ -n "$KNOWN_GOOD_KERNEL" && -f "$BASE_DIR/config-$KNOWN_GOOD_KERNEL" ]]; then
        [[ -f "$STATE_DIR/lsmod.txt" ]] \
            || die "NAS config snapshot without $STATE_DIR/lsmod.txt; the module check would be skipped (commit nas-state/lsmod.txt)"
        echo nas
    elif compgen -G "$BASE_DIR/config-*" >/dev/null; then
        die "config/base has a config snapshot but none for KNOWN_GOOD_KERNEL='$KNOWN_GOOD_KERNEL' (commit nas-state/known-good-kernel.txt)"
    else
        echo defconfig
    fi
}

# parse_release_tag <tag>: v<kernel version>-<DEB_REVISION>, e.g. v6.12.122-1 -> TAG, DEB_REVISION, KERNEL_SERIES.
parse_release_tag() {
    [[ "$1" =~ ^v(([0-9]+\.[0-9]+)(\.[0-9]+)?)-([0-9]+)$ ]] \
        || die "tag '$1' is not v<kernel version>-<DEB_REVISION> (e.g. v6.12.122-1)"
    echo "TAG=v${BASH_REMATCH[1]}"
    echo "DEB_REVISION=${BASH_REMATCH[4]}"
    echo "KERNEL_SERIES=${BASH_REMATCH[2]}"
}

cmd_settings() {
    local ref_type="${1:-${GITHUB_REF_TYPE:-}}" ref_name="${2:-${GITHUB_REF_NAME:-}}" base
    base="$(base_config)"
    echo "BASE_CONFIG=$base"
    if [[ "$ref_type" == tag ]]; then parse_release_tag "$ref_name"; fi
}

# info <file> <key>: value of key= in build-info.txt
info() { sed -n "s/^$2=//p" "$1" | head -n1; }

# check_dir <dir> [<tag> <deb_revision>]: everything a release needs is there and consistent.
check_dir() {
    local dir="$1" tag="${2:-}" rev="${3:-}" f
    for f in "$dir"/linux-image-*_armel.deb "$dir"/linux-headers-*_armel.deb \
             "$dir/SHA256SUMS" "$dir/uImage-check.txt" "$dir/build-info.txt"; do
        [[ -f "$f" ]] || die "missing in $dir: $(basename "$f")"
    done
    if compgen -G "$dir/linux-libc-dev*" >/dev/null; then
        die "$dir contains linux-libc-dev; it must never be shipped (it would replace Debian's)"
    fi
    grep -q '^OK: fits' "$dir/uImage-check.txt" || die "$dir/uImage-check.txt does not say the kernel fits"
    (cd "$dir" && sha256sum --quiet -c SHA256SUMS) || die "checksum mismatch in $dir"
    for f in "$dir"/*.deb; do
        grep -qF "  ./$(basename "$f")" "$dir/SHA256SUMS" || die "$(basename "$f") is not in SHA256SUMS"
    done
    if [[ "$(info "$dir/build-info.txt" base_config)" == nas* ]]; then
        grep -q '^OK: all ' "$dir/module-check.txt" 2>/dev/null \
            || die "$dir/module-check.txt does not say the NAS modules are all available"
    fi
    if [[ -n "$tag" ]]; then
        [[ "$(info "$dir/build-info.txt" tag)" == "$tag" ]] \
            || die "built tag '$(info "$dir/build-info.txt" tag)' is not $tag"
        [[ "$(info "$dir/build-info.txt" package_version)" == "${tag#v}-$rev" ]] \
            || die "package version '$(info "$dir/build-info.txt" package_version)' is not ${tag#v}-$rev"
    fi
}

# built_dirs: out/<release>/ directories that hold a linux-image .deb
built_dirs() { built_releases | sed "s|^|$OUT_DIR/|"; }

cmd_collect() {
    local -a dirs
    mapfile -t dirs < <(built_dirs)
    [[ ${#dirs[@]} -eq 1 ]] || die "expected one built release in $OUT_DIR, found ${#dirs[@]}: ${dirs[*]}"
    check_dir "${dirs[0]}" "$@"
    ok "$(basename "${dirs[0]}") is complete and consistent"
    echo "release=$(basename "${dirs[0]}")"
    echo "dir=${dirs[0]}"
}

# size_rows <uImage-check.txt or console log>: table rows from the last size check in it.
size_rows() {
    local line part
    line="$(grep -E -- '-> uImage [0-9]+ bytes' "$1" | tail -n1)"
    part="$(grep -E '^partition [0-9]+ bytes: ' "$1" | tail -n1)"
    [[ -n "$line" && -n "$part" ]] || return 0
    [[ "$line" =~ uImage\ ([0-9]+)\ bytes ]] && echo "| uImage | ${BASH_REMATCH[1]} bytes |"
    [[ "$part" =~ ^partition\ ([0-9]+)\ bytes:\ ([0-9.]+%)\ used,\ (-?[0-9]+)\ bytes\ free\ \(margin\ required:\ ([0-9]+)\) ]] \
        && echo "| Flash partition | ${BASH_REMATCH[1]} bytes, ${BASH_REMATCH[2]} used |" \
        && echo "| Free | ${BASH_REMATCH[3]} bytes (margin required: ${BASH_REMATCH[4]}) |"
    if grep -q 'TOO BIG' "$1"; then echo "| Size check | **TOO BIG** |"
    elif grep -q '^OK: fits' "$1"; then echo "| Size check | OK: fits |"; fi
}

cmd_summary() {
    local console="${1:-}" dir bi base f
    dir="$(built_dirs | tail -n1)"
    if [[ -z "$dir" ]]; then
        echo "## Kernel build failed"
        echo
        if [[ -n "$console" && -f "$console" ]] && grep -q 'TOO BIG' "$console"; then
            echo "The kernel does not fit the flash partition; nothing deployable was produced."
            echo "See docs/size-budget.md."
            echo
            echo "| | |"
            echo "|---|---|"
            size_rows "$console"
        else
            echo "No packages were produced; see the job log."
        fi
        return 0
    fi
    bi="$dir/build-info.txt"
    base="$(info "$bi" base_config)"
    [[ "$base" == defconfig* ]] && base="defconfig (upstream mvebu_v5_defconfig + fragments; no NAS config snapshot in config/base yet)"
    echo "## Kernel $(basename "$dir")"
    echo
    echo "| | |"
    echo "|---|---|"
    echo "| Tag | $(info "$bi" tag) |"
    echo "| Package version | $(info "$bi" package_version) |"
    echo "| DEB_REVISION | $(info "$bi" deb_revision) |"
    echo "| Base config | $base |"
    echo "| Fragments | $(info "$bi" fragments) |"
    echo "| Compiler | $(info "$bi" compiler) |"
    size_rows "$dir/uImage-check.txt"
    echo
    echo "| File | Bytes |"
    echo "|---|---|"
    for f in "$dir"/*; do echo "| $(basename "$f") | $(stat -c %s "$f") |"; done
}

cmd_publish() {
    local tag="${1:-}" dir="${2:-}" parsed notes
    [[ -n "$tag" && -d "$dir" ]] || die "usage: ci.sh publish <tag> <dir>"
    parsed="$(parse_release_tag "$tag")"
    check_dir "$dir" "$(sed -n 's/^TAG=//p' <<<"$parsed")" "$(sed -n 's/^DEB_REVISION=//p' <<<"$parsed")"
    need_cmds gh
    notes="$(mktemp)"
    {
        echo "Kernel $(info "$dir/build-info.txt" release) for the QNAP TS-219P+ (Debian trixie, armel)."
        echo "Install and flash with \`make deploy\` (docs/procedure.md); verify with \`sha256sum -c SHA256SUMS\`."
        echo
        echo '```'
        cat "$dir/build-info.txt"
        echo
        cat "$dir/uImage-check.txt"
        echo '```'
    } > "$notes"
    local -a files=("$dir"/*)
    if gh release view "$tag" >/dev/null 2>&1; then
        log "release $tag exists; replacing its files"
        gh release upload "$tag" "${files[@]}" --clobber
        gh release edit "$tag" --notes-file "$notes"
    else
        log "creating release $tag"
        gh release create "$tag" "${files[@]}" --verify-tag --title "$tag" --notes-file "$notes"
    fi
    rm -f "$notes"
    ok "release $tag has $(basename "$dir")"
}

case "${1:-}" in
    settings) shift; cmd_settings "$@" ;;
    collect)  shift; cmd_collect "$@" ;;
    summary)  shift; cmd_summary "$@" ;;
    publish)  shift; cmd_publish "$@" ;;
    *) die "usage: ci.sh settings|collect|summary|publish ... (see the header of $0)" ;;
esac
