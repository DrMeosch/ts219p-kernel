#!/usr/bin/env bash
# Remove old custom kernels from the NAS, keeping the newest KEEP (default 2),
# the running kernel, the known-good Debian kernel and every held kernel.
# Usage: scripts/prune.sh [keep]
source "$(dirname "$0")/lib.sh"
load_env
need_nas
keep="${1:-2}"
[[ -n "$KNOWN_GOOD_KERNEL" ]] || die "KNOWN_GOOD_KERNEL unknown; run: make nas-state"

running="$(nas_ssh uname -r)"
# ${db:Status-Abbrev}: desired action, then package state. Installed = state "i"; a held package
# has action "h", so dpkg shows a held kernel as "hi", not "ii" ("rc" = removed, config files left).
# A held kernel counts as installed (towards the kept ones) but is never removed.
# dpkg-query exits 1 when no package matches; a failed ssh still fails here.
pkgs="$(nas_ssh "dpkg-query -W -f '\${db:Status-Abbrev} \${Package}\n' 'linux-image-*${LOCALVERSION}' 2>/dev/null || true")" \
    || die "cannot list the kernel packages on the NAS"
mapfile -t custom < <(awk 'substr($1, 2, 1) == "i" { sub("^linux-image-", "", $2); print $2 }' <<<"$pkgs" | sort -V)
mapfile -t held < <(awk '$1 ~ /^hi/ { sub("^linux-image-", "", $2); print $2 }' <<<"$pkgs" | sort -V)
log "running: $running; known-good: $KNOWN_GOOD_KERNEL; custom installed: ${custom[*]:-none}; held: ${held[*]:-none}"

remove=()
n=${#custom[@]}
for ((i = 0; i < n - keep; i++)); do
    k="${custom[$i]}"
    [[ "$k" == "$running" || "$k" == "$KNOWN_GOOD_KERNEL" ]] && continue
    [[ " ${held[*]} " == *" $k "* ]] && continue
    remove+=("linux-image-$k")
done
[[ ${#remove[@]} -gt 0 ]] || { ok "nothing to remove"; exit 0; }

# flash-kernel's postrm hook may re-flash the newest remaining kernel while this runs
# (slow, harmless). Never interrupt it.
confirm "Purge ${remove[*]} on the NAS?" || die "aborted"
nas_ssh "dpkg --purge ${remove[*]}"
ok "removed ${remove[*]}"
