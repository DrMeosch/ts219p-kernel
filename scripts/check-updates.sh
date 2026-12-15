#!/usr/bin/env bash
# Report whether a newer stable tag exists than the newest kernel built in out/.
# Usage: scripts/check-updates.sh      Exit 0 = up to date, 10 = update available.
# Safe for cron/scheduled jobs: read-only, no NAS access.
source "$(dirname "$0")/lib.sh"
load_env
# shellcheck disable=SC2034  # read by resolve_tag in lib.sh
KERNEL_TAG=""                     # always ask upstream, ignore any pin
latest="$(resolve_tag)"
built="$(latest_built_release)"; built="${built%"$LOCALVERSION"}"
echo "newest upstream: $latest; newest built: ${built:-none}"
if [[ -z "$built" ]] || [[ "$(printf '%s\n%s\n' "${latest#v}" "$built" | sort -V | tail -n1)" != "$built" ]]; then
    echo "UPDATE AVAILABLE: $latest"
    exit 10
fi
echo "up to date"
