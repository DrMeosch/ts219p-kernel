#!/usr/bin/env bash
# scripts/prune.sh against a fake NAS. The fake dpkg-query prints synthetic
# `${db:Status-Abbrev} ${Package}` lines: `ii` installed, `hi` installed and held, `rc` removed
# with config files left. A held kernel counts as installed (towards the kept ones) but is never
# removed; neither are the running and the known-good kernel.
source "$(dirname "$0")/lib.sh"

mkdir -p "$TMP/bin"
printf '#!/bin/sh\nexit 0\n' > "$TMP/bin/scp"
cat > "$TMP/bin/ssh" <<'SSH'
#!/bin/sh
# The remote command: the arguments after user@host, joined with spaces (as ssh does).
cmd=; host=
for a; do
    if [ -n "$host" ]; then cmd="${cmd:+$cmd }$a"; fi
    case "$a" in *@fake-nas) host=1 ;; esac
done
case "$cmd" in
    true) exit 0 ;;
    "uname -r") echo "$FAKE_RUNNING"; exit 0 ;;
    *dpkg-query*) [ -z "$FAKE_SSH_FAIL" ] || exit 255; exec sh -c "$cmd" ;;
    "dpkg --purge "*) echo "${cmd#dpkg --purge }" > "$FAKE_PURGED"; exit 0 ;;
esac
echo "fake ssh: unexpected command: $cmd" >&2
exit 99
SSH
# dpkg-query as documented: with no matching package it exits 1 and says so on stderr.
cat > "$TMP/bin/dpkg-query" <<'DPKG'
#!/bin/sh
if [ -s "$FAKE_DPKG" ]; then cat "$FAKE_DPKG"; exit 0; fi
echo "dpkg-query: no packages found matching linux-image-*-kirkwood" >&2
exit 1
DPKG
chmod +x "$TMP/bin/ssh" "$TMP/bin/scp" "$TMP/bin/dpkg-query"
printf 'NAS_HOST=fake-nas\nKNOWN_GOOD_KERNEL=6.1.0-99-marvell\n' > "$TMP/nas.env"

pkgs="$FIX/prune-kernel-packages.txt"
nas_env="$TMP/nas.env"
prune() {   # prune <dpkg list> <running kernel> [keep]
    rm -f "$TMP/purged"
    env PATH="$TMP/bin:$PATH" NAS_ENV="$nas_env" STATE_DIR="$TMP/state" ASSUME_YES=1 \
        FAKE_DPKG="$1" FAKE_RUNNING="$2" FAKE_PURGED="$TMP/purged" "$ROOT/scripts/prune.sh" ${3:+"$3"}
}
purged() {   # purged <expected package list, empty = nothing> <description>
    local got=""
    [[ -f "$TMP/purged" ]] && got="$(<"$TMP/purged")"
    if [[ "$got" != "$1" ]]; then
        echo "FAILED: $2 (purged '${got}', expected '$1')"; sed 's/^/    /' "$TMP/.cmd-output"; failures=$((failures + 1))
    fi
}
k() { printf 'linux-image-6.12.%s-kirkwood' "$1"; }

expect_rc 0 "held kernels among the installed ones" prune "$pkgs" 6.12.101-kirkwood
expect_out "custom installed: 6\.12\.97-kirkwood 6\.12\.98-kirkwood 6\.12\.99-kirkwood 6\.12\.100-kirkwood 6\.12\.101-kirkwood" \
    "lists held (hi) and installed (ii) kernels in version order, not removed (rc) ones"
expect_out "held: 6\.12\.98-kirkwood 6\.12\.101-kirkwood" "names the held kernels"
purged "$(k 97) $(k 99)" "keeps the 2 newest (one of them held) and the older held one"

expect_rc 0 "running kernel is an old one" prune "$pkgs" 6.12.99-kirkwood
purged "$(k 97)" "keeps the running kernel"

nas_env="$TMP/nas-kg.env"
printf 'NAS_HOST=fake-nas\nKNOWN_GOOD_KERNEL=6.12.97-kirkwood\n' > "$nas_env"
expect_rc 0 "known-good kernel among the custom ones" prune "$pkgs" 6.12.101-kirkwood
purged "$(k 99)" "keeps the known-good kernel"
nas_env="$TMP/nas.env"

expect_rc 0 "keep 3" prune "$pkgs" 6.12.101-kirkwood 3
purged "$(k 97)" "keeps the 3 newest"

sed 's/^ii /hi /' "$pkgs" > "$TMP/all-held.txt"
expect_rc 0 "all kernels held" prune "$TMP/all-held.txt" 6.12.101-kirkwood
expect_out "nothing to remove" "says so"
purged "" "removes no held kernel"

: > "$TMP/none.txt"
expect_rc 0 "no custom kernel installed" prune "$TMP/none.txt" 6.1.0-99-marvell
expect_out "nothing to remove" "says so"
purged "" "removes nothing"

FAKE_SSH_FAIL=1 expect_rc 1 "ssh fails while listing the kernel packages" prune "$pkgs" 6.12.101-kirkwood
expect_out "cannot list" "reports the failed listing"
purged "" "removes nothing when the listing failed"
unset FAKE_SSH_FAIL
finish
