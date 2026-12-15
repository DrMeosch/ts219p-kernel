#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
source "$ROOT/scripts/lib-flash.sh"
D=kirkwood-ts219-6282.dtb

expect_rc 0 "real flash-kernel output from the NAS (2026-12-14) passes" \
    check_flash_log "$FIX/flash-ok.log" "$D" 3145728 12582912
expect_out "FLASH-CHECK: OK" "reports OK"

expect_rc 1 "not enough space fails" check_flash_log "$FIX/flash-nospace.log" "$D" 3145728 12582912
expect_out "Not enough space" "quotes the problem"

expect_rc 1 "interrupted initramfs flash fails" check_flash_log "$FIX/flash-interrupted.log" "$D" 3145728 12582912
expect_out "initramfs flash not confirmed" "says initramfs unconfirmed"

expect_rc 1 "old version ignored fails" check_flash_log "$FIX/flash-ignored.log" "$D" 3145728 12582912

expect_rc 1 "wrong partition size in output fails" check_flash_log "$FIX/flash-ok.log" "$D" 2097152 12582912
finish
