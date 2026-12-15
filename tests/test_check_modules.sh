#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"

mkdir -p "$TMP/src"
printf 'drivers/net/ethernet/marvell/mv643xx_eth.o\ndrivers/ata/sata_mv.o\nfs/ext4/ext4.o\n' > "$TMP/src/modules.order"
printf 'kernel/drivers/md/dm-mod.ko\n' > "$TMP/src/modules.builtin"
cat > "$TMP/lsmod" <<'EOF'
Module                  Size  Used by
mv643xx_eth            36864  0
sata_mv                32768  2
dm_mod                110592  3
ext4                  581632  1
EOF
expect_rc 0 "all modules available (module or built-in, dash/underscore normalised)" \
    "$ROOT/scripts/check-modules.sh" "$TMP/src" "$TMP/lsmod" /dev/null
expect_out "OK: all 4 modules" "counts modules"

echo "raid1                  40960  1" >> "$TMP/lsmod"
expect_rc 1 "missing module detected" "$ROOT/scripts/check-modules.sh" "$TMP/src" "$TMP/lsmod" /dev/null
expect_out "MISSING: raid1" "names the module"

echo "raid1" > "$TMP/ignore"
expect_rc 0 "ignore list honoured" "$ROOT/scripts/check-modules.sh" "$TMP/src" "$TMP/lsmod" "$TMP/ignore"
finish
