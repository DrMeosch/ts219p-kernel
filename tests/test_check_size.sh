#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"

head -c 2900000 /dev/zero > "$TMP/zImage-ok"
head -c 3100000 /dev/zero > "$TMP/zImage-big"
head -c 14000   /dev/zero > "$TMP/board.dtb"

expect_rc 0 "2.9 MB kernel fits 3 MiB with 64 KiB margin" \
    "$ROOT/scripts/check-size.sh" "$TMP/zImage-ok" "$TMP/board.dtb" 3145728 65536
expect_out "uImage 2914064 bytes|uImage 291406[0-9] bytes" "uImage = zImage + dtb + 64-byte header"
expect_out "^OK: fits" "says it fits"

expect_rc 1 "3.1 MB kernel + dtb leaves < 64 KiB" \
    "$ROOT/scripts/check-size.sh" "$TMP/zImage-big" "$TMP/board.dtb" 3145728 65536
expect_out "TOO BIG" "says too big"

expect_rc 2 "missing input is a usage error" "$ROOT/scripts/check-size.sh" "$TMP/nope" "$TMP/board.dtb"
finish
