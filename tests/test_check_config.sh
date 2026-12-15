#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"

cat > "$TMP/required.list" <<'EOF'
# comment
ARM_APPENDED_DTB y
MTD              y|m
SATA_MV          y|m
EOF

printf 'CONFIG_ARM_APPENDED_DTB=y\nCONFIG_MTD=m\nCONFIG_SATA_MV=y\n' > "$TMP/good"
expect_rc 0 "all requirements met" "$ROOT/scripts/check-config.sh" "$TMP/good" "$TMP/required.list"
expect_out "OK: 3 required" "reports count"

printf 'CONFIG_ARM_APPENDED_DTB=m\nCONFIG_MTD=m\n# CONFIG_SATA_MV is not set\n' > "$TMP/bad"
expect_rc 1 "violations detected" "$ROOT/scripts/check-config.sh" "$TMP/bad" "$TMP/required.list"
expect_out "FAIL: CONFIG_ARM_APPENDED_DTB=m" "built-in requirement enforced"
expect_out "FAIL: CONFIG_SATA_MV=n" "'is not set' treated as n"

printf 'CONFIG_ARM_APPENDED_DTB=y\n' > "$TMP/absent"
expect_rc 1 "absent symbol is n" "$ROOT/scripts/check-config.sh" "$TMP/absent" "$TMP/required.list"
expect_out "FAIL: CONFIG_MTD=n" "absent reported"

# The real required.list must parse (every line: symbol + allowed values).
awk '!/^#/ && NF && NF != 2 {print "bad line: " $0; bad=1} END{exit bad}' "$ROOT/config/required.list" \
    || { echo "FAILED: config/required.list has malformed lines"; failures=$((failures + 1)); }
finish
