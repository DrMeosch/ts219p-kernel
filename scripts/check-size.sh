#!/usr/bin/env bash
# Build the uImage the way flash-kernel does for QNAP Kirkwood (zImage + appended DTB,
# uncompressed U-Boot header) and check it fits the "Kernel" flash partition.
# Usage: scripts/check-size.sh <zImage> <dtb> [limit_bytes] [margin_bytes]
# Exit 0 = fits with margin, 1 = too big, 2 = usage error.
set -euo pipefail

zimage="${1:-}"; dtb="${2:-}"
limit="${3:-${MTD_KERNEL_BYTES:-3145728}}"
margin="${4:-${SIZE_MARGIN_BYTES:-65536}}"
load="${UIMAGE_LOAD_ADDR:-0x00008000}"
[[ -f "$zimage" && -f "$dtb" ]] || { echo "usage: check-size.sh <zImage> <dtb> [limit] [margin]" >&2; exit 2; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
cat "$zimage" "$dtb" > "$tmp/kernel+dtb"
if command -v mkimage >/dev/null 2>&1; then
    mkimage -A arm -O linux -T kernel -C none -a "$load" -e "$load" \
        -n "size check" -d "$tmp/kernel+dtb" "$tmp/uImage" >/dev/null
    size="$(stat -c %s "$tmp/uImage")"
    how="mkimage"
else
    size=$(( $(stat -c %s "$tmp/kernel+dtb") + 64 ))
    how="estimate (no mkimage)"
fi

zsize="$(stat -c %s "$zimage")"; dsize="$(stat -c %s "$dtb")"
free=$(( limit - size ))
pct=$(( size * 1000 / limit ))
printf 'zImage %d + dtb %d -> uImage %d bytes [%s]\n' "$zsize" "$dsize" "$size" "$how"
printf 'partition %d bytes: %d.%d%% used, %d bytes free (margin required: %d)\n' \
    "$limit" $((pct / 10)) $((pct % 10)) "$free" "$margin"

if (( free < margin )); then
    echo "TOO BIG: shrink the kernel (EXTRA_FRAGMENTS=\"90-trim\", see docs/size-budget.md)" >&2
    exit 1
fi
echo "OK: fits"
