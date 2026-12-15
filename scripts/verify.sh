#!/usr/bin/env bash
# Check the NAS after booting a kernel. Read-only.
# Usage: scripts/verify.sh [--wait] [expected-kernelrelease]
#   --wait  wait up to REBOOT_WAIT_SECONDS for SSH to come back first
# Exit 0 = healthy, 1 = a hard check failed.
source "$(dirname "$0")/lib.sh"
load_env
need_cmds ssh scp

wait_for_ssh=0; expected=""
for a in "$@"; do
    case "$a" in
        --wait) wait_for_ssh=1 ;;
        -*) die "unknown option $a" ;;
        *) expected="$a" ;;
    esac
done
if [[ -z "$expected" ]]; then
    expected="$(latest_built_release)"
fi

if [[ $wait_for_ssh -eq 1 ]]; then
    log "waiting up to ${REBOOT_WAIT_SECONDS}s for $(nas_target)"
    sleep 30
    deadline=$((SECONDS + REBOOT_WAIT_SECONDS))
    until nas_ssh true 2>/dev/null; do
        (( SECONDS < deadline )) || die "NAS did not come back within ${REBOOT_WAIT_SECONDS}s. Use the serial console: docs/recovery.md"
        sleep 10
    done
fi

mkdir -p "$LOG_DIR"
vlog="$LOG_DIR/verify-$(timestamp).log"
log "verifying $(nas_target) (expected kernel: ${expected:-any})"

# Remote checks print "FAIL:", "WARN:" or "ok:" lines; FAIL lines make the run fail.
nas_ssh "EXPECTED='$expected' REQUIRED_MOUNTS='$REQUIRED_MOUNTS' sh -s" > "$vlog" 2>&1 <<'REMOTE' || true
r="$(uname -r)"
if [ -n "$EXPECTED" ] && [ "$r" != "$EXPECTED" ]; then echo "FAIL: running $r, expected $EXPECTED"; else echo "ok: running kernel $r"; fi
for m in $REQUIRED_MOUNTS; do
    findmnt -rn "$m" >/dev/null && echo "ok: $m mounted" || echo "FAIL: $m not mounted"
done
if grep -q '^md' /proc/mdstat; then
    if grep -E '\[[U_]+\]' /proc/mdstat | grep -q '_'; then echo "FAIL: degraded md array: $(grep -E '\[[U_]+\]' /proc/mdstat)"; else echo "ok: md arrays complete"; fi
fi
for n in 1 2; do [ -c /dev/mtd$n ] && echo "ok: /dev/mtd$n present" || echo "FAIL: /dev/mtd$n missing: this kernel cannot flash a successor or roll back"; done
grep -q '"Kernel"' /proc/mtd && grep -q '"RootFS1"' /proc/mtd && echo "ok: MTD partition names" || echo "FAIL: MTD partitions not named Kernel/RootFS1: $(cat /proc/mtd)"
ip route show default | grep -q . && echo "ok: default route present" || echo "WARN: no default route"
state="$(systemctl is-system-running 2>/dev/null)"
case "$state" in running) echo "ok: systemd $state" ;; *) echo "WARN: systemd $state: $(systemctl --failed --no-legend | awk '{print $2}' | tr '\n' ' ')" ;; esac
errs="$(dmesg -l emerg,alert,crit,err 2>/dev/null | wc -l)"
[ "$errs" -eq 0 ] && echo "ok: no kernel errors in dmesg" || { echo "WARN: $errs kernel error line(s):"; dmesg -l emerg,alert,crit,err | tail -n 15 | sed 's/^/    /'; }
y="$(date +%Y)"; [ "$y" -ge 2025 ] && echo "ok: clock $(date -u +%FT%TZ)" || echo "WARN: clock looks wrong ($(date)); RTC driver?"
for mod in mv643xx_eth sata_mv; do
    if lsmod | grep -q "^$mod " || [ -d "/sys/module/$mod" ]; then echo "ok: $mod active"; else echo "WARN: $mod not loaded"; fi
done
REMOTE

cat "$vlog"
if grep -q '^FAIL:' "$vlog"; then
    printf '%s\t%s\t%s\n' "$(timestamp)" "${expected:-?}" "verify-FAILED" >> "$LOG_DIR/deployments.tsv"
    die "verification failed (log: $vlog). Rollback: scripts/rollback.sh"
fi
printf '%s\t%s\t%s\n' "$(timestamp)" "${expected:-?}" "verified" >> "$LOG_DIR/deployments.tsv"
ok "NAS healthy on ${expected:-current kernel} (log: $vlog)"
