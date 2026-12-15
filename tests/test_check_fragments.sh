#!/usr/bin/env bash
source "$(dirname "$0")/lib.sh"

cat > "$TMP/frag.config" <<'EOF'
# comment
CONFIG_KERNEL_XZ=y
# CONFIG_KERNEL_GZIP is not set
CONFIG_SYSTEM_REVOCATION_KEYS=""
CONFIG_FOO=m
EOF

printf 'CONFIG_KERNEL_XZ=y\n# CONFIG_KERNEL_GZIP is not set\nCONFIG_FOO=m\n' > "$TMP/cfg-ok"
expect_rc 0 "all fragment values kept (absent empty string tolerated)" \
    "$ROOT/scripts/check-fragments.sh" "$TMP/cfg-ok" "$TMP/frag.config"

printf 'CONFIG_KERNEL_GZIP=y\nCONFIG_FOO=y\n' > "$TMP/cfg-drop"
expect_rc 1 "dropped values reported" "$ROOT/scripts/check-fragments.sh" "$TMP/cfg-drop" "$TMP/frag.config"
expect_out 'wanted "CONFIG_KERNEL_XZ=y", got "<absent>"' "absent value"
expect_out 'wanted "# CONFIG_KERNEL_GZIP is not set", got "CONFIG_KERNEL_GZIP=y"' "overridden unset"
expect_out 'wanted "CONFIG_FOO=m", got "CONFIG_FOO=y"' "m forced to y"

# Every real fragment line must be a CONFIG line, an unset line or a comment.
for f in "$ROOT"/config/fragments/*.config; do
    if grep -vE '^(#.*|CONFIG_[A-Z0-9_]+=.*|)$' "$f"; then
        echo "FAILED: malformed line in $f"; failures=$((failures + 1))
    fi
done
finish
