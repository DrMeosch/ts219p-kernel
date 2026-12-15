#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"
H="$ROOT/nas/hooks"
v=6.12.122-kirkwood
d="$TMP/usr/lib/linux-image-$v"
mkdir -p "$d/marvell"
echo dtb > "$d/marvell/kirkwood-ts219-6282.dtb"
echo dtb > "$d/marvell/armada-370-db.dtb"

expect_rc 0 "postinst hook succeeds" env TS219_ROOT="$TMP" sh "$H/postinst.d-00-ts219-dtb" "$v" /boot/vmlinuz-$v
[[ -f "$d/kirkwood-ts219-6282.dtb" ]] || { echo "FAILED: kirkwood DTB not copied up"; failures=$((failures + 1)); }
[[ ! -e "$d/armada-370-db.dtb" ]]   || { echo "FAILED: non-kirkwood DTB copied"; failures=$((failures + 1)); }

expect_rc 0 "postinst is a no-op for flat (Debian) kernels" env TS219_ROOT="$TMP" sh "$H/postinst.d-00-ts219-dtb" 6.1.0-44-marvell
expect_rc 0 "postrm keeps copies while package files exist" env TS219_ROOT="$TMP" sh "$H/postrm.d-00-ts219-dtb" "$v"
[[ -f "$d/kirkwood-ts219-6282.dtb" ]] || { echo "FAILED: postrm removed DTB too early"; failures=$((failures + 1)); }

rm -rf "$d/marvell"   # what dpkg does on removal
expect_rc 0 "postrm cleans up after removal" env TS219_ROOT="$TMP" sh "$H/postrm.d-00-ts219-dtb" "$v"
[[ ! -e "$d" ]] || { echo "FAILED: $d left behind"; failures=$((failures + 1)); }
finish
