#!/usr/bin/env bash
# Remove old custom kernels from the NAS, keeping the newest KEEP (default 2),
# the running kernel and the known-good Debian kernel.
# Usage: scripts/prune.sh [keep]
source "$(dirname "$0")/lib.sh"
load_env
need_nas
keep="${1:-2}"
[[ -n "$KNOWN_GOOD_KERNEL" ]] || die "KNOWN_GOOD_KERNEL unknown; run: make nas-state"

running="$(nas_ssh uname -r)"
mapfile -t custom < <(nas_ssh "dpkg-query -W -f '\${db:Status-Abbrev} \${Package}\n' 'linux-image-*${LOCALVERSION}'" \
    | awk '$1=="ii"{sub("linux-image-","",$2); print $2}' | sort -V)
log "running: $running; known-good: $KNOWN_GOOD_KERNEL; custom installed: ${custom[*]:-none}"

remove=()
n=${#custom[@]}
for ((i = 0; i < n - keep; i++)); do
    k="${custom[$i]}"
    [[ "$k" == "$running" || "$k" == "$KNOWN_GOOD_KERNEL" ]] && continue
    remove+=("linux-image-$k")
done
[[ ${#remove[@]} -gt 0 ]] || { ok "nothing to remove"; exit 0; }

# flash-kernel's postrm hook may re-flash the newest remaining kernel while this runs
# (slow, harmless). Never interrupt it.
confirm "Purge ${remove[*]} on the NAS?" || die "aborted"
nas_ssh "dpkg --purge ${remove[*]}"
ok "removed ${remove[*]}"
