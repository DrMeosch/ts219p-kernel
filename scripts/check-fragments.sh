#!/usr/bin/env bash
# Warn about fragment settings that did not survive olddefconfig
# (typo, symbol renamed in this kernel series, or unmet dependency).
# Usage: scripts/check-fragments.sh <.config> <fragment>...
# Exit 0 = every fragment value is in the final config, 1 = some were dropped.
set -euo pipefail

cfg="${1:?usage: check-fragments.sh <.config> <fragment>...}"; shift
dropped=0
for frag in "$@"; do
    while IFS= read -r line; do
        case "$line" in
            CONFIG_*=*)
                sym="${line%%=*}"
                want="$line"
                ;;
            "# CONFIG_"*" is not set")
                sym="${line#\# }"; sym="${sym%% *}"
                want="$line"
                ;;
            *) continue ;;
        esac
        have="$(grep -E "^(${sym}=|# ${sym} is not set)" "$cfg" | tail -n1 || true)"
        # An unset symbol, or an empty string, may be absent entirely when its menu is
        # disabled (e.g. SYSTEM_REVOCATION_KEYS without a keyring); that's fine.
        if [[ -z "$have" && ( "$want" == "# "* || "$want" == *'=""' ) ]]; then continue; fi
        if [[ "$have" != "$want" ]]; then
            printf 'WARN: %s: wanted "%s", got "%s"\n' "$(basename "$frag")" "$want" "${have:-<absent>}" >&2
            dropped=1
        fi
    done < "$frag"
done
exit $dropped
