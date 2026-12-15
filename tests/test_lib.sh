#!/usr/bin/env bash
# scripts/lib.sh helpers.
# load_env: settings from config/nas.env, overridden by the same names in the environment.
source "$(dirname "$0")/lib.sh"

cat > "$TMP/nas.env" <<'ENV'
BASE_CONFIG=nas
EXTRA_FRAGMENTS=""
KERNEL_TAG=v6.12.1
ENV
show() {   # show [VAR=value...]: the settings load_env ends up with
    env -u BASE_CONFIG -u EXTRA_FRAGMENTS -u KERNEL_TAG -u KERNEL_SERIES "$@" NAS_ENV="$TMP/nas.env" STATE_DIR="$TMP/state" bash -c \
        'source "$1/scripts/lib.sh"; load_env; echo "base=$BASE_CONFIG extra=$EXTRA_FRAGMENTS tag=$KERNEL_TAG series=$KERNEL_SERIES"' _ "$ROOT"
}

expect_rc 0 "file values apply" show
expect_out "^base=nas extra= tag=v6.12.1 series=[0-9]" "file values and defaults"

expect_rc 0 "environment wins" show BASE_CONFIG=defconfig EXTRA_FRAGMENTS=90-trim
expect_out "^base=defconfig extra=90-trim tag=v6.12.1 " "overridden settings, others from the file"

expect_rc 0 "an empty environment value also wins" show KERNEL_TAG=
expect_out "^base=nas extra= tag= " "empty KERNEL_TAG means newest tag"

expect_rc 0 "unrelated variables are left alone" show NOT_A_SETTING=x
expect_out "^base=nas " "file value"

# build_timestamp: SOURCE_DATE_EPOCH, else the source commit date, else nothing (kernel uses the clock).
ts() { env -u SOURCE_DATE_EPOCH "$@" bash -c 'source "$1/scripts/lib.sh"; build_timestamp "$2"' _ "$ROOT" "$TMP/src"; }
mkdir -p "$TMP/src"
expect_rc 0 "no git tree" ts
if [[ -s "$TMP/.cmd-output" ]]; then echo "FAILED: no git tree gives no timestamp"; failures=$((failures + 1)); fi

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git -C "$TMP/src" init -q
GIT_COMMITTER_DATE="@1700000000 +0100" git -C "$TMP/src" -c user.name=t -c user.email=t@t \
    commit -q --allow-empty -m tag
expect_rc 0 "source commit date" ts
expect_out "^Tue Nov 14 22:13:20 UTC 2023$" "commit date in UTC, in the kernel's own date format"
expect_rc 0 "SOURCE_DATE_EPOCH wins" ts SOURCE_DATE_EPOCH=0
expect_out "^Thu Jan  1 00:00:00 UTC 1970$" "SOURCE_DATE_EPOCH"
finish
