#!/usr/bin/env bash
# Write an installed kernel (default: the known-good Debian kernel) back to flash.
# The running kernel must expose /dev/mtd1 and /dev/mtd2. Reboot afterwards to activate.
# Usage: scripts/rollback.sh [kernelrelease]
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/lib-flash.sh"
load_env
need_nas

target="${1:-$KNOWN_GOOD_KERNEL}"
[[ -n "$target" ]] || die "no target kernel and KNOWN_GOOD_KERNEL unknown"
mkdir -p "$LOG_DIR"
rlog="$LOG_DIR/rollback-$target-$(timestamp).log"

# dpkg Status: "install ok installed", or "hold ok installed" for a held kernel (the known-good one).
nas_ssh "dpkg-query -W -f '\${Status}' linux-image-$target | grep -qE '^(install|hold) ok installed\$' && test -f /boot/initrd.img-$target" \
    || die "linux-image-$target (with /boot/initrd.img-$target) is not installed on the NAS"
nas_ssh 'test -c /dev/mtd1 && test -c /dev/mtd2' \
    || die "the running kernel has no /dev/mtd1 or /dev/mtd2; only the serial console can help now (docs/recovery.md)"

confirm "Flash $target to the NAS (several minutes, do not interrupt)?" || die "aborted"
set +e
nas_ssh "flash-kernel --force '$target'" 2>&1 | tee "$rlog"
rc=${PIPESTATUS[0]}
set -e
if [[ $rc -ne 0 ]] || ! check_flash_log "$rlog" "$DTB_NAME" "$MTD_KERNEL_BYTES" "$MTD_INITRD_BYTES"; then
    die "rollback flash did not complete cleanly (log: $rlog). Retry before rebooting."
fi
printf '%s\t%s\t%s\n' "$(timestamp)" "$target" "rolled-back-flash" >> "$LOG_DIR/deployments.tsv"
ok "$target is in flash. Reboot the NAS, then: scripts/verify.sh $target"
# flash-kernel only flashes the newest installed version unless forced (PLAN.md P4).
newest="$(nas_ssh 'linux-version list | linux-version sort --reverse | head -n 1' 2>/dev/null || true)"
if [[ "$newest" != "$target" ]]; then
    warn "the next kernel or initramfs update flashes the newest installed kernel (${newest:-unknown}) again; to keep $target, remove the newer kernel packages"
fi
