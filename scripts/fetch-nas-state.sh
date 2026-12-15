#!/usr/bin/env bash
# Collect the NAS's current state (read-only) and the known-good kernel's config.
# Usage: scripts/fetch-nas-state.sh
# Writes: nas-state/state-<timestamp>.txt, nas-state/state.txt (latest), nas-state/lsmod.txt,
#         nas-state/known-good-kernel.txt, config/base/config-<known-good-kernel>
source "$(dirname "$0")/lib.sh"
load_env
need_nas
mkdir -p "$STATE_DIR" "$BASE_DIR"

log "collecting state from $(nas_target)"
snap="$STATE_DIR/state-$(timestamp).txt"
nas_ssh 'sh -s' < "$REPO_ROOT/nas/collect-state.sh" > "$snap"
cp "$snap" "$STATE_DIR/state.txt"
nas_ssh lsmod > "$STATE_DIR/lsmod.txt"

model="$(awk '/^### model/{getline; print; exit}' "$snap")"
[[ "$model" == *TS219* ]] || warn "unexpected model: '$model' (this repo is for the QNAP TS219 family)"

if [[ -z "$KNOWN_GOOD_KERNEL" ]]; then
    # Newest installed Debian "marvell" kernel = the last official kernel for this box.
    KNOWN_GOOD_KERNEL="$(awk '/^### kernel-packages/{f=1;next} /^### /{f=0} f && $1=="ii" && $2 ~ /^linux-image-[0-9].*-marvell$/ {sub("linux-image-","",$2); print $2}' "$snap" | sort -V | tail -n1)"
    [[ -n "$KNOWN_GOOD_KERNEL" ]] || die "no installed linux-image-*-marvell found; set KNOWN_GOOD_KERNEL in config/nas.env"
fi
printf '%s\n' "$KNOWN_GOOD_KERNEL" > "$STATE_DIR/known-good-kernel.txt"
log "known-good kernel: $KNOWN_GOOD_KERNEL"

nas_scp "$(nas_target):/boot/config-$KNOWN_GOOD_KERNEL" "$BASE_DIR/config-$KNOWN_GOOD_KERNEL"
ok "saved config/base/config-$KNOWN_GOOD_KERNEL and $snap"

# Show the facts that the rest of the pipeline relies on.
awk '/^### (mtd|uboot-env|holds)$/{print; f=1; next} /^### /{f=0} f' "$snap"
