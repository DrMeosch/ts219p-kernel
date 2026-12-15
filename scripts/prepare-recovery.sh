#!/usr/bin/env bash
# Build TFTP-bootable images of an installed kernel ON THE NAS and copy them here, so a
# serial console + TFTP server can boot the NAS even when flash holds a broken kernel.
# Usage: scripts/prepare-recovery.sh [kernelrelease]     (default: KNOWN_GOOD_KERNEL)
# Output: recovery/<release>/{uImage, initrd.img, README.txt}
# Status: the images match what flash-kernel writes; the U-Boot TFTP procedure in
#         docs/recovery.md is UNTESTED on this NAS (see PLAN.md).
source "$(dirname "$0")/lib.sh"
load_env
need_nas
k="${1:-$KNOWN_GOOD_KERNEL}"
[[ -n "$k" ]] || die "no kernel given and KNOWN_GOOD_KERNEL unknown"
dest="$REPO_ROOT/recovery/$k"
mkdir -p "$dest"

log "creating recovery images for $k on $(nas_target)"
nas_ssh "K='$k' DTB='$DTB_NAME' LOAD='$UIMAGE_LOAD_ADDR' sh -s" <<'REMOTE'
set -e
d=/root/ts219p-kernel/recovery/$K
mkdir -p "$d"
dtb="$(find "/usr/lib/linux-image-$K" -name "$DTB" | head -n1)"
[ -n "$dtb" ] || { echo "no $DTB for $K"; exit 1; }
cat "/boot/vmlinuz-$K" "$dtb" > "$d/zImage+dtb"
mkimage -A arm -O linux -T kernel -C none -a "$LOAD" -e "$LOAD" -n "recovery $K" -d "$d/zImage+dtb" "$d/uImage" >/dev/null
cp "/boot/initrd.img-$K" "$d/initrd.img"
rm -f "$d/zImage+dtb"
ls -l "$d"
REMOTE
nas_scp "$(nas_target):/root/ts219p-kernel/recovery/$k/uImage" "$(nas_target):/root/ts219p-kernel/recovery/$k/initrd.img" "$dest/"

isize="$(stat -c %s "$dest/initrd.img")"
cat > "$dest/README.txt" <<EOF
Recovery images for kernel $k (created $(timestamp)).
Copy uImage and initrd.img to your TFTP server root, then at the U-Boot prompt
(serial console, 115200 8N1) - see docs/recovery.md:

  setenv ipaddr <nas-ip>; setenv serverip <tftp-server-ip>
  tftpboot 0x800000 uImage
  tftpboot 0xb00000 initrd.img
  setenv bootargs console=ttyS0,115200 root=/dev/ram initrd=0xb00000,$(printf '0x%x' "$isize") ramdisk=34816 cmdlinepart.mtdparts=spi0.0:512k@0(uboot)ro,3M@0x100000(Kernel),12M@0x400000(RootFS1),2M@0x200000(Kernel_legacy),256k@0x80000(U-Boot_Config),256k@0xc0000(NAS_Config) mtdparts=spi0.0:512k@0(uboot)ro,3M@0x100000(Kernel),12M@0x400000(RootFS1),2M@0x200000(Kernel_legacy),256k@0x80000(U-Boot_Config),256k@0xc0000(NAS_Config)
  bootm 0x800000

Do NOT 'saveenv' after changing bootargs. Once booted: scripts/rollback.sh $k
EOF
ok "recovery images in $dest (keep a copy off the build host too)"
