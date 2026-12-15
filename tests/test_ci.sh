#!/usr/bin/env bash
# scripts/ci.sh (GitHub Actions helpers) against a scratch repo copy, fake packages and a fake gh.
source "$(dirname "$0")/lib.sh"

R="$TMP/repo"
mkdir -p "$R/scripts" "$R/config/base" "$R/nas-state" "$TMP/bin"
cp "$ROOT/scripts/lib.sh" "$ROOT/scripts/ci.sh" "$ROOT/scripts/check-size.sh" "$R/scripts/"
cp "$ROOT/config/nas.env.example" "$R/config/"
ci() { env -i PATH="$TMP/bin:$PATH" HOME="$HOME" OUT_DIR="$TMP/out" GH_LOG="$TMP/gh.log" "$R/scripts/ci.sh" "$@"; }

# --- settings: base config ---------------------------------------------------
expect_rc 0 "no NAS snapshot" ci settings branch main
expect_out "^BASE_CONFIG=defconfig$" "builds from defconfig without a snapshot"
if grep -q '^TAG=' "$TMP/.cmd-output"; then echo "FAILED: branch run pins a tag"; failures=$((failures + 1)); fi

echo h > "$R/config/base/config-6.1.0-99-marvell"
expect_rc 1 "snapshot without a known-good kernel name" ci settings branch main
expect_out "KNOWN_GOOD_KERNEL" "says what is missing"

echo 6.1.0-99-marvell > "$R/nas-state/known-good-kernel.txt"
expect_rc 1 "NAS snapshot without lsmod.txt" ci settings branch main
expect_out "lsmod.txt" "says the module check input is missing"
echo "Module Size" > "$R/nas-state/lsmod.txt"
expect_rc 0 "NAS snapshot present" ci settings branch main
expect_out "^BASE_CONFIG=nas$" "builds from the NAS config when its snapshot is committed"
rm "$R/config/base/config-6.1.0-99-marvell" "$R/nas-state/known-good-kernel.txt" "$R/nas-state/lsmod.txt"

# --- settings: release tags --------------------------------------------------
expect_rc 0 "release tag" ci settings tag v6.12.122-3
expect_out "^TAG=v6\.12\.122$" "tag names the kernel"
expect_out "^DEB_REVISION=3$" "tag names the revision"
expect_out "^KERNEL_SERIES=6\.12$" "series follows the tag"
expect_rc 0 "ref from the Actions environment" \
    env -i PATH="$PATH" HOME="$HOME" GITHUB_REF_TYPE=tag GITHUB_REF_NAME=v6.1.2-1 "$R/scripts/ci.sh" settings
expect_out "^KERNEL_SERIES=6\.1$" "reads GITHUB_REF_TYPE/GITHUB_REF_NAME"
for bad in v6.12.122 6.12.122-1 v6.12.122-x v6.12.122-1-rc1 vfoo-1; do
    expect_rc 1 "bad tag $bad" ci settings tag "$bad"
    expect_out "is not v<kernel version>-<DEB_REVISION>" "rejects $bad"
done

# --- settings: kernel tag input (workflow_call from the update check) ----------------
expect_rc 0 "kernel tag input" env -i PATH="$PATH" HOME="$HOME" BUILD_KERNEL_TAG=v9.9.10 DEB_REVISION=4 \
    "$R/scripts/ci.sh" settings branch main
expect_out "^TAG=v9\.9\.10$" "builds the given tag"
expect_out "^DEB_REVISION=4$" "with the configured revision"
expect_out "^KERNEL_SERIES=9\.9$" "series follows the tag"
expect_rc 0 "kernel tag input wins over a release tag ref" env -i PATH="$PATH" HOME="$HOME" BUILD_KERNEL_TAG=v9.9.10 \
    "$R/scripts/ci.sh" settings tag v9.9.8-2
expect_out "^TAG=v9\.9\.10$" "the input"
expect_rc 0 "empty kernel tag input changes nothing" env -i PATH="$PATH" HOME="$HOME" BUILD_KERNEL_TAG= \
    "$R/scripts/ci.sh" settings tag v9.9.8-2
expect_out "^TAG=v9\.9\.8$" "the release tag"
for bad in 9.9.10 v9.9.10-1 latest; do
    expect_rc 1 "bad kernel tag input $bad" env -i PATH="$PATH" HOME="$HOME" BUILD_KERNEL_TAG="$bad" "$R/scripts/ci.sh" settings
    expect_out "is not a kernel tag" "rejects $bad"
done

# --- collect: a complete release directory --------------------------------------
make_release() {   # make_release <release> <pkgver>: fake out/<release>/ as build.sh leaves it
    local d="$TMP/out/$1"
    mkdir -p "$d"
    echo img > "$d/linux-image-$1_$2_armel.deb"
    echo hdr > "$d/linux-headers-$1_$2_armel.deb"
    echo cfg > "$d/config-$1"
    printf 'release=%s\ntag=v%s\npackage_version=%s\ndeb_revision=%s\nbase_config=defconfig \n' \
        "$1" "${2%-*}" "$2" "${2##*-}" > "$d/build-info.txt"
    head -c 2900000 /dev/zero > "$TMP/zImage"; head -c 14000 /dev/zero > "$TMP/board.dtb"
    "$R/scripts/check-size.sh" "$TMP/zImage" "$TMP/board.dtb" > "$d/uImage-check.txt"
    (cd "$d" && sha256sum ./*.deb "config-$1" > SHA256SUMS)
}
rel=9.9.1-kirkwood
make_release "$rel" 9.9.1-2
expect_rc 0 "complete release" ci collect
expect_out "^release=$rel$" "names the release"
expect_out "^dir=$TMP/out/$rel$" "names the directory"
expect_rc 0 "matches the tag" ci collect v9.9.1 2
expect_rc 1 "other tag" ci collect v9.9.2 2
expect_out "is not v9.9.2" "reports the tag mismatch"
expect_rc 1 "other revision" ci collect v9.9.1 3
expect_out "is not 9.9.1-3" "reports the revision mismatch"

d="$TMP/out/$rel"
mv "$d/linux-headers-${rel}_9.9.1-2_armel.deb" "$TMP/hdr"
expect_rc 1 "headers missing" ci collect
expect_out "missing in .*linux-headers" "names the missing package"
mv "$TMP/hdr" "$d/linux-headers-${rel}_9.9.1-2_armel.deb"

echo libc > "$d/linux-libc-dev_9.9.1-2_armel.deb"
expect_rc 1 "linux-libc-dev present" ci collect
expect_out "linux-libc-dev" "refuses to ship linux-libc-dev"
rm "$d/linux-libc-dev_9.9.1-2_armel.deb"

echo tampered >> "$d/linux-image-${rel}_9.9.1-2_armel.deb"
expect_rc 1 "checksum mismatch" ci collect
expect_out "checksum mismatch" "verifies SHA256SUMS"
rm -rf "$d"; make_release "$rel" 9.9.1-2

cp "$d/uImage-check.txt" "$TMP/check"; echo "TOO BIG" > "$d/uImage-check.txt"
expect_rc 1 "size check did not pass" ci collect
expect_out "does not say the kernel fits" "refuses a kernel that does not fit"
cp "$TMP/check" "$d/uImage-check.txt"

mkdir -p "$TMP/out/$rel.TOO-BIG-20260101T000000Z"; cp "$d"/*.deb "$TMP/out/$rel.TOO-BIG-20260101T000000Z/"
expect_rc 0 "a moved-aside TOO-BIG build is ignored" ci collect
make_release 9.9.2-kirkwood 9.9.2-1
expect_rc 1 "two releases" ci collect
expect_out "expected one built release" "refuses to guess"
rm -rf "$TMP/out/9.9.2-kirkwood"

sed -i 's/^base_config=.*/base_config=nas 6.1.0-99-marvell/' "$d/build-info.txt"
expect_rc 1 "NAS build without a module check" ci collect
expect_out "module-check.txt" "requires the module check for NAS builds"
echo "MISSING: foo" > "$d/module-check.txt"
expect_rc 1 "NAS build with missing modules" ci collect
echo "OK: all 3 modules loaded on the NAS are available" > "$d/module-check.txt"
expect_rc 0 "NAS build with a passing module check" ci collect
rm "$d/module-check.txt"; sed -i 's/^base_config=.*/base_config=defconfig /' "$d/build-info.txt"

# --- summary -----------------------------------------------------------------------
expect_rc 0 "summary of a good build" ci summary
expect_out "^## Kernel $rel$" "heading names the release"
expect_out "^\| Package version \| 9\.9\.1-2 \|$" "package version"
expect_out "^\| DEB_REVISION \| 2 \|$" "revision"
expect_out "^\| Base config \| defconfig .*no NAS config snapshot" "says which base was used"
expect_out "^\| uImage \| [0-9]+ bytes \|$" "uImage size"
expect_out "^\| Free \| [0-9]+ bytes \(margin required: [0-9]+\) \|$" "free bytes"
expect_out "^\| Size check \| OK: fits \|$" "size check result"
expect_out "^\| SHA256SUMS \| [0-9]+ \|$" "file list"
expect_out "^\| Module check \| skipped \(no nas-state/lsmod\.txt\) \|$" "says the module check was skipped"
echo "OK: all 3 modules loaded on the NAS are available" > "$d/module-check.txt"
expect_rc 0 "summary with a module check" ci summary
expect_out "^\| Module check \| OK: all 3 modules loaded on the NAS are available \|$" "module check result"
printf 'MISSING: foo\nMISSING: bar\n' > "$d/module-check.txt"
expect_rc 0 "summary with missing modules (defconfig base: a warning)" ci summary
expect_out "^\| Module check \| \*\*missing:\*\* bar, foo \|$" "names the missing modules"
rm "$d/module-check.txt"

rm -rf "$TMP/out"
head -c 3100000 /dev/zero > "$TMP/zImage-big"
"$R/scripts/check-size.sh" "$TMP/zImage-big" "$TMP/board.dtb" > "$TMP/console.log" 2>&1
expect_rc 0 "summary of a kernel that does not fit" ci summary "$TMP/console.log"
expect_out "^## Kernel build failed$" "says the build failed"
expect_out "does not fit the flash" "says why"
expect_out "^\| Free \| -?[0-9]+ bytes" "shows the free bytes"
expect_out "^\| Size check \| \*\*TOO BIG\*\* \|$" "shows the result"
"$R/scripts/check-size.sh" "$TMP/zImage" "$TMP/board.dtb" > "$TMP/console-mod.log" 2>&1
printf 'MISSING: foo\nERROR: modules used on the NAS are missing\n' >> "$TMP/console-mod.log"
expect_rc 0 "summary of a build with missing modules" ci summary "$TMP/console-mod.log"
expect_out "^## Kernel build failed$" "says the build failed"
expect_out "^Modules loaded on the NAS are missing" "says why"
expect_out "^\| Size check \| OK: fits \|$" "the size check passed"
expect_out "^\| Module check \| \*\*missing:\*\* foo \|$" "names the missing module"
echo "compile failed" > "$TMP/console.log"
expect_rc 0 "summary of another failure" ci summary "$TMP/console.log"
expect_out "No packages were produced" "points to the log"
if grep -q '^| ' "$TMP/.cmd-output"; then echo "FAILED: a table without rows"; failures=$((failures + 1)); fi

# --- publish (fake gh) ------------------------------------------------------------------
cat > "$TMP/bin/gh" <<'GH'
#!/bin/sh
echo "$*" >> "$GH_LOG"
case "$1 $2" in
    "release view") [ -n "$GH_HAVE_RELEASE" ] ;;
    "release create") for a in "$@"; do case "$prev" in --notes-file) cp "$a" "$GH_LOG.notes" ;; esac; prev="$a"; done ;;
esac
GH
chmod +x "$TMP/bin/gh"
make_release "$rel" 9.9.1-2
: > "$TMP/gh.log"
expect_rc 0 "publish a new release" ci publish v9.9.1-2 "$d"
expect_out "creating release v9.9.1-2" "creates it"
for f in "linux-image-${rel}_9.9.1-2_armel.deb" "linux-headers-${rel}_9.9.1-2_armel.deb" SHA256SUMS uImage-check.txt build-info.txt; do
    grep -qE "^release create v9\.9\.1-2 .*/$f .*--verify-tag --title v9\.9\.1-2 --notes-file " "$TMP/gh.log" \
        || { echo "FAILED: gh release create does not attach $f"; cat "$TMP/gh.log"; failures=$((failures + 1)); }
done
grep -q "^package_version=9.9.1-2$" "$TMP/gh.log.notes" || { echo "FAILED: notes lack build-info"; failures=$((failures + 1)); }
grep -q "^OK: fits$" "$TMP/gh.log.notes" || { echo "FAILED: notes lack the size check"; failures=$((failures + 1)); }

: > "$TMP/gh.log"
expect_rc 0 "publish again (re-run)" env GH_HAVE_RELEASE=1 PATH="$TMP/bin:$PATH" OUT_DIR="$TMP/out" GH_LOG="$TMP/gh.log" \
    "$R/scripts/ci.sh" publish v9.9.1-2 "$d"
grep -qE "^release upload v9\.9\.1-2 .* --clobber$" "$TMP/gh.log" \
    || { echo "FAILED: existing release not updated with --clobber"; cat "$TMP/gh.log"; failures=$((failures + 1)); }
grep -qE "^release edit v9\.9\.1-2 --notes-file " "$TMP/gh.log" \
    || { echo "FAILED: existing release notes not refreshed"; cat "$TMP/gh.log"; failures=$((failures + 1)); }

: > "$TMP/gh.log"
expect_rc 1 "publish a mismatched tag" ci publish v9.9.1-3 "$d"
expect_rc 1 "publish a bad tag" ci publish latest "$d"
if grep -q 'release create\|release upload' "$TMP/gh.log"; then echo "FAILED: published a mismatch"; failures=$((failures + 1)); fi
finish
