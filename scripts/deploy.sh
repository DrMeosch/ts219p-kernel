#!/usr/bin/env bash
# Install a built kernel on the NAS. dpkg's hooks regenerate the initramfs and flash-kernel
# writes kernel + initramfs to SPI flash. Does NOT reboot unless --reboot is given.
# Usage: scripts/deploy.sh [kernelrelease] [--reboot]
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/lib-flash.sh"
load_env
need_nas

release=""; do_reboot=0
for a in "$@"; do
    case "$a" in
        --reboot) do_reboot=1 ;;
        -*) die "unknown option $a" ;;
        *) release="$a" ;;
    esac
done
if [[ -z "$release" ]]; then
    release="$(latest_built_release)"
    [[ -n "$release" ]] || die "nothing built yet; run: make build"
fi
out="$OUT_DIR/$release"
deb="$(find "$out" -maxdepth 1 -name "linux-image-${release}_*_armel.deb" | sort -V | tail -n1)"
[[ -f "$deb" ]] || die "no linux-image .deb for $release in $out"
[[ -n "$KNOWN_GOOD_KERNEL" ]] || die "KNOWN_GOOD_KERNEL unknown; run: make nas-state"
(cd "$out" && sha256sum --quiet -c SHA256SUMS) || die "checksum mismatch in $out"
grep -q '^OK: fits' "$out/uImage-check.txt" || die "$out/uImage-check.txt does not say the kernel fits"

mkdir -p "$LOG_DIR"
dlog="$LOG_DIR/deploy-$release-$(timestamp).log"

log "preflight on $(nas_target)"
nas_scp "$REPO_ROOT/nas/preflight.sh" "$(nas_target):/tmp/ts219-preflight.sh"
if ! nas_ssh "sh /tmp/ts219-preflight.sh '$KNOWN_GOOD_KERNEL' '$MTD_KERNEL_BYTES' '$MTD_INITRD_BYTES'" | tee "$dlog"; then
    die "preflight blocked the install (see $dlog)"
fi

cat >&2 <<EOF

About to install $(basename "$deb") on $(nas_target).
This writes the SPI flash (kernel + initramfs, several minutes). Do not interrupt it.
Known-good fallback: $KNOWN_GOOD_KERNEL (scripts/rollback.sh)
EOF
confirm "Install and flash $release now?" || die "aborted by user"

nas_ssh 'mkdir -p /root/ts219p-kernel'
nas_scp "$deb" "$(nas_target):/root/ts219p-kernel/"
log "dpkg -i (flash-kernel output follows; initramfs flashing takes minutes)"
set +e
nas_ssh "dpkg -i /root/ts219p-kernel/$(basename "$deb")" 2>&1 | tee -a "$dlog"
dpkg_rc=${PIPESTATUS[0]}
set -e

if [[ $dpkg_rc -ne 0 ]] || ! check_flash_log "$dlog" "$DTB_NAME" "$MTD_KERNEL_BYTES" "$MTD_INITRD_BYTES"; then
    cat >&2 <<EOF

!!! The install or the flash did not complete cleanly (dpkg exit $dpkg_rc). DO NOT REBOOT. !!!
The flash may hold a partial image. Restore the known-good kernel to flash first:
    scripts/rollback.sh $KNOWN_GOOD_KERNEL
Log: $dlog
EOF
    if confirm "Run the rollback to $KNOWN_GOOD_KERNEL now?"; then
        exec "$REPO_ROOT/scripts/rollback.sh" "$KNOWN_GOOD_KERNEL"
    fi
    exit 1
fi

printf '%s\t%s\t%s\t%s\n' "$(timestamp)" "$release" "flashed" "$(grep -E '^Flashing (kernel|initramfs)' "$dlog" | tail -n2 | tr '\n' ' ')" \
    >> "$LOG_DIR/deployments.tsv"
ok "$release installed and flashed. Log: $dlog"

if [[ $do_reboot -eq 1 ]]; then
    confirm "Reboot the NAS into $release now?" || { log "not rebooting; run: make verify after you reboot"; exit 0; }
    nas_ssh 'systemctl reboot' || true
    exec "$REPO_ROOT/scripts/verify.sh" --wait "$release"
fi
log "next: reboot the NAS (ssh $(nas_target) reboot), then run: make verify"
