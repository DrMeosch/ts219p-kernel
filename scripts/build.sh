#!/usr/bin/env bash
# Compile the kernel, check it fits the flash, and package it as .deb.
# Usage: scripts/build.sh
# Output: out/<kernelrelease>/{linux-image-*.deb, linux-headers-*.deb, uImage-check.txt, build-info.txt, SHA256SUMS}
source "$(dirname "$0")/lib.sh"
load_env

src="$(current_src)"
[[ -f "$src/.config" ]] || die "no .config; run: make config"
tag="$(git -C "$src" describe --tags --exact-match HEAD 2>/dev/null || basename "$src")"
release="$(kernel_release "$src")"
pkgver="${tag#v}-${DEB_REVISION}"
out="$OUT_DIR/$release"
mkdir -p "$out" "$LOG_DIR"
blog="$LOG_DIR/build-$release-$(timestamp).log"

log "building $release (package version $pkgver) with $JOBS job(s); log: $blog"
start=$SECONDS
kmake "$src" zImage modules dtbs >"$blog" 2>&1 || { tail -n 40 "$blog" >&2; die "compile failed (see $blog)"; }
log "compiled in $(( (SECONDS - start) / 60 )) min"

dtb="$src/arch/arm/boot/dts/$DTB_SUBDIR/$DTB_NAME"
[[ -f "$dtb" ]] || dtb="$src/arch/arm/boot/dts/$DTB_NAME"      # pre-6.5 flat layout
[[ -f "$dtb" ]] || die "DTB $DTB_NAME was not built; is MACH_KIRKWOOD enabled?"

log "flash size check (early, on the compiled zImage)"
if ! MTD_KERNEL_BYTES="$MTD_KERNEL_BYTES" SIZE_MARGIN_BYTES="$SIZE_MARGIN_BYTES" UIMAGE_LOAD_ADDR="$UIMAGE_LOAD_ADDR" \
     "$REPO_ROOT/scripts/check-size.sh" "$src/arch/arm/boot/zImage" "$dtb"; then
    die "kernel does not fit the ${MTD_KERNEL_BYTES}-byte flash partition; nothing was packaged"
fi

if [[ -f "$STATE_DIR/lsmod.txt" ]]; then
    log "checking that every module loaded on the NAS exists in this build"
    if ! "$REPO_ROOT/scripts/check-modules.sh" "$src" "$STATE_DIR/lsmod.txt" | tee "$out/module-check.txt"; then
        if [[ "$BASE_CONFIG" == nas && "${ALLOW_MISSING_MODULES:-0}" != 1 ]]; then
            die "modules used on the NAS are missing (ALLOW_MISSING_MODULES=1 to override)"
        fi
        warn "modules missing compared to the NAS (BASE_CONFIG=$BASE_CONFIG); see $out/module-check.txt"
    fi
else
    warn "no nas-state/lsmod.txt; skipping module comparison (run: make nas-state)"
fi

log "packaging with bindeb-pkg"
rm -f "$(dirname "$src")"/linux-*"${release}"*_armel.deb
# DPKG_FLAGS=-d: dpkg-checkbuilddeps would demand libssl-dev for the armel *target*, which a
# cross build doesn't need; the real host dependencies come from `make deps`.
# KBUILD_DEBARCH=armel: the NAS is armel. bindeb-pkg would guess armhf from CONFIG_VFP (set in
# Debian's marvell config), and dpkg on the NAS refuses an armhf package.
kmake "$src" bindeb-pkg KDEB_PKGVERSION="$pkgver" KDEB_COMPRESS=xz DPKG_FLAGS=-d KBUILD_DEBARCH=armel >>"$blog" 2>&1 \
    || { tail -n 40 "$blog" >&2; die "bindeb-pkg failed (see $blog)"; }

shopt -s nullglob
debs=("$(dirname "$src")"/linux-image-"${release}"_"${pkgver}"_armel.deb
      "$(dirname "$src")"/linux-headers-"${release}"_"${pkgver}"_armel.deb)
shopt -u nullglob
[[ ${#debs[@]} -ge 1 && -f "${debs[0]}" ]] || die "bindeb-pkg produced no linux-image .deb"
# linux-libc-dev from bindeb-pkg is deliberately NOT copied: it would replace Debian's.
mv "${debs[@]}" "$out/"

# Packaging relinks the kernel, so check the files that will really be
# flashed: vmlinuz + DTB from inside the .deb. This result is authoritative.
log "flash size check on the packaged kernel"
pk="$(mktemp -d)"
dpkg-deb -x "$out/linux-image-${release}_${pkgver}_armel.deb" "$pk"
pdtb="$(find "$pk/usr/lib/linux-image-$release" -name "$DTB_NAME" | head -n1)"
[[ -n "$pdtb" ]] || { rm -rf "$pk"; die "$DTB_NAME missing from the package"; }
if ! MTD_KERNEL_BYTES="$MTD_KERNEL_BYTES" SIZE_MARGIN_BYTES="$SIZE_MARGIN_BYTES" UIMAGE_LOAD_ADDR="$UIMAGE_LOAD_ADDR" \
     "$REPO_ROOT/scripts/check-size.sh" "$pk/boot/vmlinuz-$release" "$pdtb" | tee "$out/uImage-check.txt"; then
    rm -rf "$pk"; mv "$out" "$out.TOO-BIG-$(timestamp)"
    die "packaged kernel does not fit; packages moved aside, not deployable"
fi
echo "dtb_in_package=${pdtb#"$pk"}" >> "$out/uImage-check.txt"
rm -rf "$pk"

cp "$src/.config" "$out/config-$release"
{
    echo "release=$release"
    echo "tag=$tag"
    echo "package_version=$pkgver"
    echo "deb_revision=$DEB_REVISION"
    echo "base_config=$BASE_CONFIG ${KNOWN_GOOD_KERNEL:-}"
    echo "fragments=$FRAGMENTS $([[ "$BASE_CONFIG" == defconfig ]] && echo 35-defconfig-extras) $EXTRA_FRAGMENTS"
    echo "patches=$(cat "$src/.ts219-patches" 2>/dev/null || echo none)"
    echo "compiler=$("${CROSS_COMPILE}gcc" --version | head -n1)"
    echo "built_at=$(timestamp)"
    echo "build_host=$(uname -n)"
} > "$out/build-info.txt"
(cd "$out" && sha256sum ./*.deb "config-$release" > SHA256SUMS)

ok "packages in $out:"
ls -l "$out" >&2
