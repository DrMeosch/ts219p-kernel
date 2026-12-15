#!/usr/bin/env bash
# Report whether a newer stable tag exists than a given kernel version.
# Usage: scripts/check-updates.sh                      compare with the newest kernel built in out/
#        scripts/check-updates.sh --against <version>  compare with <version> (e.g. 6.12.122 or
#                                                      v6.12.122); an empty <version> means none
# Exit 0 = up to date, 10 = update available ("UPDATE AVAILABLE: v<series>.N" on stdout).
# Safe for cron/scheduled jobs: read-only, no NAS access.
source "$(dirname "$0")/lib.sh"

case "${1:-}" in
    "")        against=; label="newest built" ;;
    --against) [[ $# -eq 2 ]] || die "usage: check-updates.sh [--against <version>]"
               against="${2#v}"; label="compared with" ;;
    *)         die "usage: check-updates.sh [--against <version>]" ;;
esac
[[ -z "$against" || "$against" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] \
    || die "'$against' is not a kernel version (e.g. 6.12.122)"

load_env
# shellcheck disable=SC2034  # read by resolve_tag in lib.sh
KERNEL_TAG=""                     # always ask upstream, ignore any pin
latest="$(resolve_tag)"
if [[ "$label" == "newest built" ]]; then
    against="$(latest_built_release)"; against="${against%"$LOCALVERSION"}"
fi
echo "newest upstream: $latest; $label: ${against:-none}"
if [[ -z "$against" ]] || version_newer "${latest#v}" "$against"; then
    echo "UPDATE AVAILABLE: $latest"
    exit 10
fi
echo "up to date"
