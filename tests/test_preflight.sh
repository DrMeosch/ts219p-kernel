#!/usr/bin/env bash
# nas/preflight.sh package checks with a fake dpkg: the known-good kernel and flash-kernel are
# held on the NAS, so dpkg reports "hold ok installed" for them, and that counts as installed.
# The hardware checks (/proc, /dev) fail on a build host; only the package lines are checked.
source "$(dirname "$0")/lib.sh"

kg=6.1.0-99-marvell
mkdir -p "$TMP/bin"
cat > "$TMP/bin/dpkg-query" <<'EOF'
#!/bin/sh
# dpkg-query -W -f <format> <package>
fmt="$3"; pkg="$4"
st="$(sed -n "s/^$pkg //p" "$FAKE_DPKG_STATUS")"
[ -n "$st" ] || { echo "dpkg-query: no packages found matching $pkg" >&2; exit 1; }
case "$fmt" in
    *Status*) printf '%s\n' "$st" ;;
    *Version*) printf '1.0' ;;
esac
EOF
cat > "$TMP/bin/apt-mark" <<'EOF'
#!/bin/sh
cat "$FAKE_HOLDS"
EOF
printf '#!/bin/sh\necho 0\n' > "$TMP/bin/id"
printf '#!/bin/sh\n[ "$1" = --print-architecture ] && echo armel\nexit 0\n' > "$TMP/bin/dpkg"
printf '#!/bin/sh\nexit 1\n' > "$TMP/bin/pgrep"
chmod +x "$TMP/bin/"*

preflight() {   # preflight <status file> <holds file>
    env PATH="$TMP/bin:$PATH" FAKE_DPKG_STATUS="$1" FAKE_HOLDS="$2" sh "$ROOT/nas/preflight.sh" "$kg"
}

printf 'flash-kernel hold ok installed\nlinux-image-%s hold ok installed\n' "$kg" > "$TMP/held"
printf 'flash-kernel\nlinux-image-%s\n' "$kg" > "$TMP/holds"
expect_rc 1 "held packages (hardware checks fail off the NAS)" preflight "$TMP/held" "$TMP/holds"
expect_out "PREFLIGHT ok: +flash-kernel installed" "held flash-kernel counts as installed"
expect_out "PREFLIGHT ok: +known-good kernel linux-image-$kg installed" "held known-good kernel counts as installed"
expect_out "PREFLIGHT ok: +known-good kernel is held" "hold detected"

printf 'flash-kernel install ok installed\nlinux-image-%s install ok installed\n' "$kg" > "$TMP/installed"
: > "$TMP/none"
expect_rc 1 "installed, not held" preflight "$TMP/installed" "$TMP/none"
expect_out "PREFLIGHT ok: +known-good kernel linux-image-$kg installed" "installed kernel"
expect_out "PREFLIGHT WARN: linux-image-$kg is not held" "warns about the missing hold"

printf 'flash-kernel hold ok installed\nlinux-image-%s deinstall ok config-files\n' "$kg" > "$TMP/removed"
expect_rc 1 "known-good kernel removed" preflight "$TMP/removed" "$TMP/holds"
expect_out "PREFLIGHT FAIL: known-good kernel linux-image-$kg is not installed" "removed kernel blocks"
finish
