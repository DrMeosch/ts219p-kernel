#!/usr/bin/env bash
# Show what makes the kernel image big, to decide what to trim (see docs/size-budget.md).
# Usage: scripts/size-report.sh [count]
source "$(dirname "$0")/lib.sh"
load_env
src="$(current_src)"
count="${1:-25}"
[[ -f "$src/vmlinux" ]] || die "no vmlinux; run: make build"

log "built-in code+data per top-level directory (bytes, from built-in.a)"
for d in "$src"/*/; do
    a="$d/built-in.a"
    [[ -f "$a" ]] || continue
    "${CROSS_COMPILE}size" -t "$a" 2>/dev/null | tail -n1 | awk -v d="$(basename "$d")" '{print $4, d}'
done | sort -rn | head -n "$count"

log "largest $count symbols in vmlinux"
"${CROSS_COMPILE}nm" --size-sort -S -r -t d "$src/vmlinux" | head -n "$count" \
    | awk '{printf "%8d %s %s\n", $2, $3, $4}'

log "drivers/ subdirectories"
for d in "$src"/drivers/*/; do
    a="$d/built-in.a"
    [[ -f "$a" ]] || continue
    "${CROSS_COMPILE}size" -t "$a" 2>/dev/null | tail -n1 | awk -v d="drivers/$(basename "$d")" '{print $4, d}'
done | sort -rn | head -n "$count"
