#!/usr/bin/env bash
# Check a kernel .config against config/required.list.
# Usage: scripts/check-config.sh <.config> [required.list]
# Exit 0 = all requirements met, 1 = at least one violation.
set -euo pipefail

cfg="${1:?usage: check-config.sh <.config> [required.list]}"
list="${2:-$(dirname "$0")/../config/required.list}"
[[ -f "$cfg" ]]  || { echo "ERROR: no such config: $cfg" >&2; exit 2; }
[[ -f "$list" ]] || { echo "ERROR: no such list: $list" >&2; exit 2; }

value_of() {
    # Prints y, m, n, or the raw value for string/int options.
    local sym="CONFIG_$1" line
    line="$(grep -E "^(${sym}=|# ${sym} is not set)" "$cfg" | tail -n1 || true)"
    case "$line" in
        "${sym}="*) printf '%s\n' "${line#*=}" ;;
        *)          printf 'n\n' ;;
    esac
}

fail=0
checked=0
while read -r sym allowed _; do
    [[ -z "${sym:-}" || "$sym" == \#* ]] && continue
    checked=$((checked + 1))
    val="$(value_of "$sym")"
    if [[ "|$allowed|" != *"|$val|"* ]]; then
        printf 'FAIL: CONFIG_%s=%s (required: %s)\n' "$sym" "$val" "$allowed" >&2
        fail=1
    fi
done < "$list"

if [[ $fail -eq 0 ]]; then
    printf 'OK: %d required options satisfied\n' "$checked" >&2
fi
exit $fail
