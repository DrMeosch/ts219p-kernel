#!/usr/bin/env bash
# Parse flash-kernel output (from dpkg -i or flash-kernel --force). Source this file.
# check_flash_log <logfile> <dtb_name> <kernel_bytes> <initrd_bytes>
# Prints a summary; returns 0 only if the LAST kernel and initramfs flash both say "done",
# the expected DTB was used, and nothing reported a size or version problem.
check_flash_log() {
    local logf="$1" dtb="$2" kbytes="$3" ibytes="$4" rc=0 kline iline
    if grep -qiE 'not enough space|ignoring old or unknown version|unsupported platform|error|failed' "$logf"; then
        echo "FLASH-CHECK: problem reported:" >&2
        grep -iE 'not enough space|ignoring old or unknown version|unsupported platform|error|failed' "$logf" >&2
        rc=1
    fi
    if ! grep -qF "Using DTB: $dtb" "$logf"; then
        echo "FLASH-CHECK: flash-kernel did not report 'Using DTB: $dtb'" >&2
        rc=1
    fi
    kline="$(grep -E '^Flashing kernel' "$logf" | tail -n1 || true)"
    iline="$(grep -E '^Flashing initramfs' "$logf" | tail -n1 || true)"
    if [[ ! "$kline" =~ ^Flashing\ kernel\ \(using\ [0-9]+/${kbytes}\ bytes\)\.\.\.\ done\.?$ ]]; then
        echo "FLASH-CHECK: kernel flash not confirmed: '${kline:-<none>}'" >&2
        rc=1
    fi
    if [[ ! "$iline" =~ ^Flashing\ initramfs\ \(using\ [0-9]+/${ibytes}\ bytes\)\.\.\.\ done\.?$ ]]; then
        echo "FLASH-CHECK: initramfs flash not confirmed: '${iline:-<none>}'" >&2
        rc=1
    fi
    if [[ $rc -eq 0 ]]; then
        echo "FLASH-CHECK: OK ($kline | $iline)" >&2
    fi
    return $rc
}
