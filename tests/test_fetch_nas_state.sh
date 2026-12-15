#!/usr/bin/env bash
# Known-good kernel selection (lib.sh known_good_from_snapshot) and fetch-nas-state.sh against a
# fake NAS. The known-good kernel is held, so dpkg lists it as `hi`, not `ii`.
source "$(dirname "$0")/lib.sh"

kg() { bash -c 'source "$1/scripts/lib.sh"; known_good_from_snapshot "$2"' _ "$ROOT" "$1"; }
only() {   # only <regex> <description>: the previous command printed exactly one line, matching
    if [[ "$(wc -l < "$TMP/.cmd-output")" -ne 1 ]] || ! grep -qxE -- "$1" "$TMP/.cmd-output"; then
        echo "FAILED: $2 (output is not /$1/)"; sed 's/^/    /' "$TMP/.cmd-output"; failures=$((failures + 1))
    fi
}
snap="$FIX/nas-state-packages.txt"

expect_rc 0 "held kernel next to an older installed one" kg "$snap"
only '6\.1\.0-50-marvell' "the held kernel, not the installed 5.10 or the removed 4.19 (rc)"

sed 's/^hi /ii /' "$snap" > "$TMP/none-held.txt"
expect_rc 0 "nothing held" kg "$TMP/none-held.txt"
only '6\.1\.0-50-marvell' "the newest installed marvell kernel"

sed 's/^ii  linux-image-5\.10\.0-32-marvell .*/ii  linux-image-6.1.0-51-marvell 6.1.177-1/' "$snap" > "$TMP/newer-unheld.txt"
expect_rc 0 "newer kernel installed but not held" kg "$TMP/newer-unheld.txt"
only '6\.1\.0-50-marvell' "the held kernel wins over a newer unheld one"

grep -v -e '^hi  linux-image-6' -e '^ii  linux-image-5' "$snap" > "$TMP/removed-only.txt"
expect_rc 0 "only removed kernels (rc)" kg "$TMP/removed-only.txt"
if [[ -s "$TMP/.cmd-output" ]]; then echo "FAILED: removed kernels are not candidates"; failures=$((failures + 1)); fi

{ grep -v '^ii  linux-image-5' "$snap" | sed -e 's/^hi  linux-image-6\.1\.0-50-marvell/ii  linux-image-6.1.0-50-marvell/' \
      -e '/^ii  linux-image-6\.1\.0-50-marvell/a ii  linux-image-6.12.122-kirkwood 6.12.122-1'
  printf '\n### other\nhi  linux-image-6.9.0-1-marvell 6.9.1-1\n'; } > "$TMP/custom.txt"
expect_rc 0 "custom kernels and other sections" kg "$TMP/custom.txt"
only '6\.1\.0-50-marvell' "ignores -kirkwood kernels and lines outside kernel-packages"

# --- fetch-nas-state.sh with a fake NAS, in a scratch copy of the repo ---------
R="$TMP/repo"
mkdir -p "$R/scripts" "$R/nas" "$R/config" "$TMP/bin"
cp "$ROOT/scripts/lib.sh" "$ROOT/scripts/fetch-nas-state.sh" "$R/scripts/"
cp "$ROOT/nas/collect-state.sh" "$R/nas/"
cp "$ROOT/config/nas.env.example" "$R/config/"
# Fake ssh: `sh -s` prints the snapshot, `lsmod` a module list (the last argument is the command).
# Fake scp: only the configs that exist on the fake NAS, i.e. /boot/config-<installed kernel>.
cat > "$TMP/bin/ssh" <<SSH
#!/bin/sh
for a; do cmd="\$a"; done
case "\$cmd" in
    true) exit 0 ;;
    "sh -s") cat >/dev/null; cat "$snap"; exit 0 ;;
    lsmod) printf 'Module                  Size  Used by\nsata_mv                26742  2\n'; exit 0 ;;
esac
echo "fake ssh: unexpected command: \$cmd" >&2
exit 99
SSH
cat > "$TMP/bin/scp" <<'SCP'
#!/bin/sh
for a; do last="$a"; done
for a; do
    case "$a" in
        *:/boot/config-6.1.0-50-marvell|*:/boot/config-5.10.0-32-marvell)
            echo "config of ${a##*/config-}" > "$last"; exit 0 ;;
    esac
done
echo "fake scp: no such file: $*" >&2
exit 1
SCP
chmod +x "$TMP/bin/ssh" "$TMP/bin/scp"
fetch() { env -i PATH="$TMP/bin:$PATH" HOME="$HOME" "$R/scripts/fetch-nas-state.sh"; }

expect_rc 0 "fetch-nas-state.sh against the fake NAS" fetch
expect_out "known-good kernel: 6\.1\.0-50-marvell" "reports the held kernel"
[[ "$(cat "$R/nas-state/known-good-kernel.txt" 2>/dev/null)" == 6.1.0-50-marvell ]] \
    || { echo "FAILED: known-good-kernel.txt does not name the held kernel"; failures=$((failures + 1)); }
grep -qx 'config of 6.1.0-50-marvell' "$R/config/base/config-6.1.0-50-marvell" 2>/dev/null \
    || { echo "FAILED: the held kernel's config was not copied"; failures=$((failures + 1)); }
if compgen -G "$R/config/base/config-5.10*" >/dev/null; then
    echo "FAILED: the older installed kernel's config was copied"; failures=$((failures + 1))
fi
grep -q '^sata_mv ' "$R/nas-state/lsmod.txt" 2>/dev/null \
    || { echo "FAILED: lsmod.txt not written"; failures=$((failures + 1)); }
finish
