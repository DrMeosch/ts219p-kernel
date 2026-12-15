#!/usr/bin/env bash
# End-to-end decision logic of deploy.sh / rollback.sh with fake ssh/scp (no NAS needed).
# The fake "NAS" replays flash-kernel output chosen by $FAKE_FLASH (ok | nospace).
source "$(dirname "$0")/lib.sh"

rel=6.12.122-kirkwood
mkdir -p "$TMP/bin" "$TMP/out/$rel" "$TMP/logs"
echo deb > "$TMP/out/$rel/linux-image-${rel}_6.12.122-1_armel.deb"
echo "OK: fits" > "$TMP/out/$rel/uImage-check.txt"
(cd "$TMP/out/$rel" && sha256sum ./*.deb > SHA256SUMS)
cat > "$TMP/nas.env" <<EOF
NAS_HOST=fake-nas
KNOWN_GOOD_KERNEL=6.1.0-44-marvell
EOF

# Fake scp: always succeeds.
printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/scp"
# Fake ssh: the last argument is the remote command.
cat > "$TMP/bin/ssh" <<'EOF'
#!/bin/sh
for a; do cmd="$a"; done
case "$cmd" in
    true|"mkdir -p /root/ts219p-kernel") exit 0 ;;
    *ts219-preflight.sh*) echo "PREFLIGHT RESULT: OK"; exit 0 ;;
    *"dpkg -i"*)
        echo "Using DTB: kirkwood-ts219-6282.dtb"
        echo "Generating kernel u-boot image... done."
        if [ "$FAKE_FLASH" = nospace ]; then
            echo "Not enough space for kernel in MTD 'Kernel' (need 3201234 but is actually 3145728)."
            exit 1
        fi
        echo "Flashing kernel (using 2950118/3145728 bytes)... done."
        echo "Flashing initramfs (using 6100000/12582912 bytes)... done."
        exit 0 ;;
    *dpkg-query*)
        # rollback.sh's installed check, run for real against the fake NAS's dpkg-query and /boot.
        PATH="$FAKE_NAS/bin:$PATH" sh -c "$(printf '%s' "$cmd" | sed "s#/boot/#$FAKE_NAS/boot/#g")"
        exit $? ;;
    *linux-version*)
        [ -n "$FAKE_NEWEST" ] || exit 127
        echo "$FAKE_NEWEST"; exit 0 ;;
    "test -c /dev/mtd1 && test -c /dev/mtd2") exit 0 ;;
    *"flash-kernel --force"*)
        echo "Using DTB: kirkwood-ts219-6282.dtb"
        echo "Flashing kernel (using 2678848/3145728 bytes)... done."
        echo "Flashing initramfs (using 5957616/12582912 bytes)... done."
        exit 0 ;;
esac
echo "fake ssh: unexpected command: $cmd" >&2
exit 99
EOF
chmod +x "$TMP/bin/ssh" "$TMP/bin/scp"
# The fake NAS: its dpkg-query and /boot. The known-good kernel is held, as on the real NAS, so
# dpkg reports "hold ok installed" for it.
mkdir -p "$TMP/nas/bin" "$TMP/nas/boot"
touch "$TMP/nas/boot/initrd.img-6.1.0-44-marvell" "$TMP/nas/boot/initrd.img-6.12.121-kirkwood" \
    "$TMP/nas/boot/initrd.img-6.12.122-kirkwood"
cat > "$TMP/nas/bin/dpkg-query" <<'EOF'
#!/bin/sh
for a; do pkg="$a"; done
case "$pkg" in
    linux-image-6.1.0-44-marvell) printf 'hold ok installed' ;;
    linux-image-6.12.121-kirkwood|linux-image-6.12.122-kirkwood) printf 'install ok installed' ;;
    *) echo "dpkg-query: no packages found matching $pkg" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP/nas/bin/dpkg-query"

run_deploy() {
    env PATH="$TMP/bin:$PATH" NAS_ENV="$TMP/nas.env" OUT_DIR="$TMP/out" LOG_DIR="$TMP/logs" \
        STATE_DIR="$TMP/state" ASSUME_YES=1 FAKE_FLASH="$1" FAKE_NAS="$TMP/nas" FAKE_NEWEST="${FAKE_NEWEST-$rel}" "$ROOT/scripts/deploy.sh"
}
run_rollback() {   # run_rollback <target> <newest installed kernel, empty = unreadable>
    env PATH="$TMP/bin:$PATH" NAS_ENV="$TMP/nas.env" OUT_DIR="$TMP/out" LOG_DIR="$TMP/logs" \
        STATE_DIR="$TMP/state" ASSUME_YES=1 FAKE_FLASH=ok FAKE_NAS="$TMP/nas" FAKE_NEWEST="$2" "$ROOT/scripts/rollback.sh" "$1"
}

expect_rc 0 "good flash: deploy succeeds" run_deploy ok
expect_out "FLASH-CHECK: OK" "flash verified"
expect_out "installed and flashed" "reports success"
grep -q "$rel"$'\t'flashed "$TMP/logs/deployments.tsv" \
    || { echo "FAILED: deployments.tsv not updated"; failures=$((failures + 1)); }

expect_rc 0 "failed flash: deploy offers rollback, rollback (auto-confirmed in test) succeeds" run_deploy nospace
expect_out "DO NOT REBOOT" "warns not to reboot"
expect_out "6.1.0-44-marvell is in flash" "rolled back to the known-good kernel"
expect_out "flashes the newest installed kernel .*again" "warns that a later update re-flashes the newest kernel"
grep -q $'6.1.0-44-marvell\trolled-back-flash' "$TMP/logs/deployments.tsv" \
    || { echo "FAILED: rollback not recorded"; failures=$((failures + 1)); }

warns() { grep -q 'flashes the newest installed kernel' "$TMP/.cmd-output"; }
expect_rc 0 "rollback to the known-good kernel" run_rollback 6.1.0-44-marvell "$rel"
warns || { echo "FAILED: no re-flash warning for the known-good target"; failures=$((failures + 1)); }
expect_rc 0 "rollback to an older custom kernel" run_rollback 6.12.121-kirkwood "$rel"
warns || { echo "FAILED: no re-flash warning for an older custom target"; failures=$((failures + 1)); }
expect_rc 0 "rollback to the newest installed kernel" run_rollback "$rel" "$rel"
! warns || { echo "FAILED: re-flash warning although the target is the newest kernel"; failures=$((failures + 1)); }
expect_rc 0 "rollback with an unreadable kernel list" run_rollback "$rel" ""
warns || { echo "FAILED: no re-flash warning when the kernel list is unreadable"; failures=$((failures + 1)); }

# Tampered package must be refused before anything touches the NAS.
echo tampered > "$TMP/out/$rel/linux-image-${rel}_6.12.122-1_armel.deb"
expect_rc 1 "checksum mismatch blocks deploy" run_deploy ok
expect_out "checksum mismatch" "says why"
finish
