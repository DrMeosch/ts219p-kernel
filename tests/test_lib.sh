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

finish
