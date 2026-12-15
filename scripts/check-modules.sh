#!/usr/bin/env bash
# Compare modules loaded on the NAS (lsmod output) with what a kernel build provides.
# Usage: scripts/check-modules.sh <kernel-src> <lsmod.txt> [ignore-list]
# Exit 0 = everything available (as module or built in), 1 = something is missing.
set -euo pipefail

src="${1:?usage: check-modules.sh <kernel-src> <lsmod.txt> [ignore-list]}"
lsmod_file="${2:?usage: check-modules.sh <kernel-src> <lsmod.txt> [ignore-list]}"
ignore="${3:-$(dirname "$0")/../config/modules-ignore.list}"

norm() { sed -E 's#.*/##; s/\.(ko|o)$//; s/-/_/g'; }

available="$(mktemp)"; trap 'rm -f "$available"' EXIT
{
    [[ -f "$src/modules.order" ]]   && norm < "$src/modules.order"
    [[ -f "$src/modules.builtin" ]] && norm < "$src/modules.builtin"
} | sort -u > "$available"
[[ -s "$available" ]] || { echo "ERROR: no modules.order/modules.builtin in $src (build first)" >&2; exit 2; }

missing=0; total=0
while read -r name _; do
    [[ -z "$name" || "$name" == Module ]] && continue
    total=$((total + 1))
    name="${name//-/_}"
    if [[ -f "$ignore" ]] && grep -qxF "$name" <(grep -v '^#' "$ignore" | tr -d ' '); then
        continue
    fi
    if ! grep -qxF "$name" "$available"; then
        echo "MISSING: $name"
        missing=1
    fi
done < "$lsmod_file"

if [[ $missing -eq 0 ]]; then
    echo "OK: all $total modules loaded on the NAS are available"
fi
exit $missing
