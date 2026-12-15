#!/usr/bin/env bash
# Install the kernel hooks this repo needs on the NAS (idempotent).
# Usage: scripts/install-hooks.sh
source "$(dirname "$0")/lib.sh"
load_env
need_nas

log "installing kernel hooks on $(nas_target)"
nas_scp "$REPO_ROOT/nas/hooks/postinst.d-00-ts219-dtb" "$(nas_target):/tmp/postinst.d-00-ts219-dtb"
nas_scp "$REPO_ROOT/nas/hooks/postrm.d-00-ts219-dtb"   "$(nas_target):/tmp/postrm.d-00-ts219-dtb"
nas_ssh 'set -e
    install -D -m 0755 /tmp/postinst.d-00-ts219-dtb /etc/kernel/postinst.d/00-ts219-dtb
    install -D -m 0755 /tmp/postrm.d-00-ts219-dtb   /etc/kernel/postrm.d/00-ts219-dtb
    rm -f /tmp/postinst.d-00-ts219-dtb /tmp/postrm.d-00-ts219-dtb
    ls -l /etc/kernel/postinst.d/ /etc/kernel/postrm.d/'
ok "hooks installed"
