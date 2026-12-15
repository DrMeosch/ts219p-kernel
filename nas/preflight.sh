#!/bin/sh
# Runs ON THE NAS before a kernel is installed. Read-only.
# Usage: sh preflight.sh <known-good-kernel> [kernel-bytes] [initrd-bytes]
# Exit 0 = safe to install, 1 = blocking problem found.
KG="${1:?usage: preflight.sh <known-good-kernel> [kernel-bytes] [initrd-bytes]}"
KBYTES="${2:-3145728}"
IBYTES="${3:-12582912}"
fail=0
bad()  { echo "PREFLIGHT FAIL: $*"; fail=1; }
warn() { echo "PREFLIGHT WARN: $*"; }
good() { echo "PREFLIGHT ok:   $*"; }

[ "$(id -u)" = 0 ] || bad "must run as root"
arch="$(dpkg --print-architecture)"
[ "$arch" = armel ] && good "architecture armel" || bad "architecture is $arch, expected armel"

model="$(tr -d '\0' < /proc/device-tree/model 2>/dev/null)"
case "$model" in *TS219*) good "model: $model" ;; *) bad "unexpected model: $model" ;; esac

hexk="$(printf '%08x' "$KBYTES")"; hexi="$(printf '%08x' "$IBYTES")"
if grep -q "^mtd1: $hexk [0-9a-f]* \"Kernel\"" /proc/mtd; then good "mtd1 Kernel is $KBYTES bytes"; else bad "mtd1 is not a $KBYTES-byte \"Kernel\" partition: $(grep '^mtd1' /proc/mtd)"; fi
if grep -q "^mtd2: $hexi [0-9a-f]* \"RootFS1\"" /proc/mtd; then good "mtd2 RootFS1 is $IBYTES bytes"; else bad "mtd2 is not a $IBYTES-byte \"RootFS1\" partition: $(grep '^mtd2' /proc/mtd)"; fi
[ -c /dev/mtd1 ] && [ -c /dev/mtd2 ] && good "/dev/mtd1 and /dev/mtd2 exist" || bad "/dev/mtd1 or /dev/mtd2 missing: the running kernel cannot write flash"

if command -v fw_printenv >/dev/null 2>&1; then
    bootcmd="$(fw_printenv -n bootcmd 2>/dev/null)"
    case "$bootcmd" in *0xf8100000*) good "U-Boot bootcmd uses the resized layout" ;; *) bad "U-Boot bootcmd is not the resized layout: $bootcmd" ;; esac
else
    warn "fw_printenv not available; cannot check U-Boot env"
fi

# dpkg Status is "install ok installed", or "hold ok installed" for a held package.
installed() { dpkg-query -W -f '${Status}\n' "$1" 2>/dev/null | grep -qE '^(install|hold) ok installed$'; }

installed flash-kernel \
    && good "flash-kernel installed ($(dpkg-query -W -f '${Version}' flash-kernel))" || bad "flash-kernel not installed"
apt-mark showhold | grep -qx flash-kernel && good "flash-kernel is held" || warn "flash-kernel is not held (trixie has no QNAP-tested version)"

installed "linux-image-$KG" \
    && good "known-good kernel linux-image-$KG installed" || bad "known-good kernel linux-image-$KG is not installed"
[ -d "/lib/modules/$KG" ] && good "/lib/modules/$KG present" || bad "/lib/modules/$KG missing"
apt-mark showhold | grep -qx "linux-image-$KG" && good "known-good kernel is held" || warn "linux-image-$KG is not held"

# 6.12 packages install DTBs flat, so the hook is only a safety net for other series.
[ -x /etc/kernel/postinst.d/00-ts219-dtb ] && good "DTB hook installed" || warn "/etc/kernel/postinst.d/00-ts219-dtb missing (safety net; make install-hooks)"

free_kb="$(df -Pk /boot | awk 'NR==2{print $4}')"
[ "$free_kb" -ge 40960 ] && good "/boot has $((free_kb / 1024)) MiB free" || bad "/boot has only $((free_kb / 1024)) MiB free (need 40)"

audit="$(dpkg --audit 2>&1)"
[ -z "$audit" ] && good "dpkg --audit clean" || bad "dpkg --audit reports problems: $audit"
if pgrep -x apt >/dev/null || pgrep -x apt-get >/dev/null || pgrep -x dpkg >/dev/null || pgrep -x unattended-upgr >/dev/null; then
    bad "apt/dpkg is running"
else
    good "no apt/dpkg running"
fi

grep -q '^/' /proc/swaps && good "swap active" || warn "no swap: initramfs xz compression may run out of memory"

if [ $fail -eq 0 ]; then echo "PREFLIGHT RESULT: OK"; else echo "PREFLIGHT RESULT: BLOCKED"; fi
exit $fail
