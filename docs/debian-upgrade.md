# QNAP TS-219P+ runbook: bigger root stick and Debian upgrade

> One-time prerequisite for this repository, done by hand: it takes a TS-219P+ from Debian 10
> buster to Debian 13 trixie with the resized flash layout described in [nas-facts.md](nas-facts.md).
> Phase 2 rewrites the flash and the U-Boot environment. **Agents: never run any of it**
> (see [AGENTS.md](../AGENTS.md), section 1).

## Overview

End state: Debian 13 (trixie) with root on a 128 GB SD card, booting the last Debian 12 Kirkwood kernel (6.1-marvell) from resized flash. Trixie is the only Debian release that still gets security updates for armel. The kernel itself is frozen and gets none; this repository's mainline LTS kernels (6.12.y) are the next step after Phase 5 (see the [README](../README.md) and [procedure.md](procedure.md)).

| Release | armel status, Dec 2026 |
| --- | --- |
| Debian 13 trixie | Last armel release; userspace security support expected until \~2028; no Kirkwood kernel |
| Debian 12 bookworm | LTS excludes armel, so no security updates since July 2026; has the 6.1-marvell kernel |
| Debian 11 bullseye | End of life; armel only on archive.debian.org |
| Debian 10 buster (starting point) | End of life; archive only |

The path goes through every release, because Debian only supports upgrading one release at a time:

- [ ] Phase 0: checks and backups (about 15 min)
- [ ] Phase 1: move root to the 128 GB SD card (about 1 h, fully reversible)
- [ ] Phase 2: resize the flash partitions (about 15 min, the only step that can brick the box)
- [ ] Phase 3: buster to bullseye (a few hours on this CPU)
- [ ] Phase 4: bullseye to bookworm (a few hours)
- [ ] Phase 5: bookworm to trixie, keeping the 6.1 kernel (a few hours)

Rules for every phase:

- Run everything as root inside `screen`, so a dropped SSH session doesn't kill an upgrade.
- Reboot only after the step's check passes, especially the `flash-kernel` output.
- Run `apt autoremove` only after the new kernel has booted.
- A 3.3 V USB-TTL serial adapter on the board's console header (115200 baud) makes boot problems much easier to diagnose. It's optional, but worth having before Phase 2.

## Phase 0: checks and backups

The goal is a clean package state and a full copy of the flash chip and configs, stored off the NAS.

1. Start a persistent session:

```bash
apt install -y screen
screen -S upgrade        # reattach later with: screen -r upgrade
```

2. Check the current state. `dpkg --audit` must print nothing.

```bash
dpkg --audit
apt-mark showhold
df -h / /boot
cat /proc/mdstat
vgs; lvs
```

3. Back up flash, configs and the package list to the RAID. Pick a directory on the data RAID (not on the root card); it is written as `<backup-dir>` below:

```bash
mkdir -p <backup-dir> && cd <backup-dir>
for i in 0 1 2 3 4 5; do cat /dev/mtd$i > mtd$i.backup; done
cp /proc/mtd mtd-layout-before.txt
cat /proc/cmdline > cmdline-before.txt
fw_printenv > uboot-env-before.txt 2>/dev/null
tar czf etc-buster.tgz /etc
dpkg --get-selections > packages-buster.txt
cp /etc/apt/sources.list sources.list.buster
ls -l
```

4. Copy the backup off the NAS. Run this on your PC:

```bash
scp -r root@<nas-ip>:<backup-dir> ~/qnap-backup
```

Check: there are six `mtd*.backup` files on your PC. mtd0 is 512 KB and mtd2 is 9 MB.

## Phase 1: move root to the 128 GB SD card

Clone the 2 GB SD card 1:1, then grow the partitions and LVM on the NAS itself. UUIDs and the `debian-vg` name stay the same, so fstab and the initramfs need no changes. Keep the old card untouched as a fallback.

1. Shut down the NAS and unplug the USB card reader with the root SD card in it:

```bash
poweroff
```

2. On a Linux PC, copy the old card to an image file, then write the image to the new card. Use the NAS's own card reader for this, so the write also proves the reader can handle a 128 GB SDXC card. Check `lsblk` each time: the old card is about 1.9 GB, the new one about 119 GB.

```bash
lsblk -o NAME,SIZE,MODEL,TRAN            # old card in the reader
dd if=/dev/OLD of=~/qnap-root.img bs=4M status=progress
# swap in the new card
lsblk -o NAME,SIZE,MODEL,TRAN            # new card must show ~119G
umount /dev/NEW?* 2>/dev/null            # in case the desktop auto-mounted it
dd if=~/qnap-root.img of=/dev/NEW bs=4M status=progress conv=fsync
sync
```

Always write to the whole device (`/dev/sdX`, or `/dev/mmcblk0` in a built-in slot), never to a partition. If the new card shows 0 B or doesn't appear, the reader only supports cards up to 32 GB. In that case, use a current SDXC-capable USB reader for both the PC and the NAS. If the PC's own LVM also uses `debian-vg`, ignore the duplicate-VG warnings and don't activate anything.

3. Plug the reader with only the NEW card back into the NAS and boot. It still appears as /dev/sda. Check:

```bash
lsblk -o NAME,TRAN,SIZE,MODEL     # the usb root disk is now ~119G
findmnt /                          # /dev/mapper/debian--vg-root
```

4. Grow the extended partition (2) and the LVM partition (5). The commands below assume the card is `/dev/sda`; change `DISK` if lsblk shows something else.

```bash
DISK=/dev/sda
sfdisk -d $DISK > <backup-dir>/ptable-before.txt
echo ', +' | sfdisk -N 2 --no-reread $DISK
echo ', +' | sfdisk -N 5 --no-reread $DISK
reboot
```

5. After the reboot, grow LVM and the filesystem:

```bash
lsblk /dev/sda                     # sda5 is now ~118G
pvresize /dev/sda5
lvextend -r -l +100%FREE /dev/debian-vg/root
df -h /
```

6. Add 1 GB of swap. With 512 MB of RAM, the bookworm and trixie upgrades can otherwise run out of memory.

```bash
fallocate -l 1G /swapfile
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab
echo 'vm.swappiness=10' > /etc/sysctl.d/99-swappiness.conf
free -h
```

Check: `df -h /` shows about 115 GB, and `free -h` shows 1.0 Gi of swap.

## Phase 2: resize the flash partitions

The Kernel flash partition grows from 2 MB to 3 MB, and RootFS1 (initramfs) from 9 MB to 12 MB. That's enough for the bullseye and bookworm kernels. The system keeps booting buster's 4.19 kernel afterwards.

1. Reboot so the MTD boot messages are back in dmesg; the script reads them. Then check:

```bash
dmesg | grep -i -E 'mtd|spi'      # must list the 6 partitions
```

2. Run the dry run and keep its log:

```bash
cd /root
wget https://raw.githubusercontent.com/amouiche/qnap_mtd_resize_for_bullseye/master/qnap_mtd_resize.py
chmod +x qnap_mtd_resize.py
./qnap_mtd_resize.py --dry-run 2>&1 | tee <backup-dir>/mtd-resize-dryrun.log
```

Check before going on: the log says `QNAP TS219 family` and `kirkwood-ts219-6282.dtb`, and it contains no `Failed`. If it reports an e2fsck error on NAS Config, rerun with `--drop-nas-config` added (Debian doesn't use that partition).

3. Flash for real. Don't interrupt it and don't cut the power.

```bash
./qnap_mtd_resize.py 2>&1 | tee <backup-dir>/mtd-resize.log
reboot
```

4. Verify the new layout:

```bash
cat /proc/mtd      # Kernel = 00300000 (3 MB), RootFS1 = 00c00000 (12 MB)
uname -r           # still 4.19.0-21-marvell
```

5. Switch the initramfs to xz compression so it fits comfortably, turn off the resume-device lookup (the NAS never hibernates, and the swap file is no resume device), then test flash-kernel:

```bash
apt install -y xz-utils
echo 'COMPRESS=xz' > /etc/initramfs-tools/conf.d/compress
echo 'RESUME=none' > /etc/initramfs-tools/conf.d/resume
update-initramfs -u
flash-kernel
```

Check: the output shows `Using DTB: kirkwood-ts219-6282.dtb`, no `Not enough space`, and ends with the kernel and ramdisk being flashed. Reboot once more to confirm buster still comes up. Copy the two logs to your PC as well.

## Phase 3: buster to bullseye

Bullseye is only a stepping stone here. Its armel packages exist only on archive.debian.org, and there is no armel security repository for it.

1. Disable any third-party repositories, then point apt at bullseye:

```bash
ls /etc/apt/sources.list.d/        # rename any *.list here to *.list.disabled
cat > /etc/apt/sources.list <<'EOF'
deb http://archive.debian.org/debian bullseye main contrib non-free
deb http://archive.debian.org/debian bullseye-updates main contrib non-free
EOF
apt -o Acquire::Check-Valid-Until=false update
```

2. Upgrade in two steps. At config-file prompts, keep your local version (N) for files you changed yourself, such as `mdadm.conf`, `sshd_config` and Samba/NFS configs.

```bash
apt upgrade --without-new-pkgs
apt full-upgrade
```

3. Check before rebooting:

```bash
dpkg --audit                                  # prints nothing
dpkg -l 'linux-image-*-marvell' | grep ^ii    # 5.10.0-xx-marvell installed
flash-kernel                                  # 6282 DTB, no 'Not enough space'
```

4. Reboot and verify:

```bash
reboot
uname -r                 # 5.10.0-xx-marvell
cat /etc/debian_version  # 11.x
cat /proc/mdstat; df -h /data
systemctl --failed
```

5. Only now clean up the old kernel and obsolete packages:

```bash
apt --purge autoremove
```

Check: the box booted 5.10, `/data` is mounted, and `md0` shows `[UU]`.

## Phase 4: bullseye to bookworm

Bookworm brings the 6.1-marvell kernel. This is the last Debian kernel for this box, and you'll keep it in Phase 5.

1. Point apt at bookworm:

```bash
cat > /etc/apt/sources.list <<'EOF'
deb http://deb.debian.org/debian bookworm main contrib non-free non-free-firmware
deb http://deb.debian.org/debian bookworm-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security bookworm-security main contrib non-free non-free-firmware
EOF
apt update
```

If `apt update` says the armel files are missing on deb.debian.org, armel has already been moved to the archive. In that case use `http://archive.debian.org/debian` for the first two lines and delete the security line.

2. Upgrade:

```bash
apt upgrade --without-new-pkgs
apt full-upgrade
```

3. Check before rebooting:

```bash
dpkg --audit
dpkg -l 'linux-image-*-marvell' | grep ^ii    # 6.1.0-xx-marvell installed
flash-kernel                                  # 6282 DTB, no 'Not enough space'
```

4. Reboot and verify:

```bash
reboot
uname -r                 # 6.1.0-xx-marvell
cat /etc/debian_version  # 12.x
cat /proc/mdstat; systemctl --failed
apt --purge autoremove
```

5. Freeze the kernel and flash-kernel so the trixie upgrade can't touch them. Trixie ships no Kirkwood kernel.

```bash
apt-mark manual linux-image-marvell "linux-image-$(uname -r)" flash-kernel
apt-mark hold   linux-image-marvell "linux-image-$(uname -r)" flash-kernel
apt-mark showhold
```

You can stop here if you're happy with bookworm. It's a stable, modern system, but it gets no more armel security updates. Phase 5 is what restores userspace security updates.

## Phase 5: bookworm to trixie, keeping the 6.1 kernel

Trixie userspace runs fine on the held bookworm kernel. It gets regular security updates through trixie-security until trixie's end of life, expected around 2028. After that, Debian has no newer release for armel.

1. Confirm the holds from Phase 4, then point apt at trixie:

```bash
apt-mark showhold      # linux-image-marvell, linux-image-6.1.0-xx-marvell, flash-kernel
cat > /etc/apt/sources.list <<'EOF'
deb http://deb.debian.org/debian trixie main contrib non-free non-free-firmware
deb http://deb.debian.org/debian trixie-updates main contrib non-free non-free-firmware
deb http://security.debian.org/debian-security trixie-security main contrib non-free non-free-firmware
EOF
apt update
```

2. Upgrade. If apt proposes removing any held package, answer no and stop here.

```bash
apt upgrade --without-new-pkgs
apt full-upgrade
```

3. Before rebooting, rebuild the initramfs for the running kernel with trixie's tools and flash it:

```bash
dpkg -l | grep -E 'linux-image|flash-kernel'   # both 'hi' (held, installed)
ls /lib/modules/                               # 6.1.0-xx-marvell still there
update-initramfs -u -k "$(uname -r)"           # ends with flash-kernel writing to flash
```

4. Optional: trixie mounts `/tmp` as a RAM disk. With 512 MB of RAM, it's better to keep `/tmp` on the card:

```bash
systemctl mask tmp.mount
```

5. Reboot and verify:

```bash
reboot
cat /etc/debian_version  # 13.x
uname -r                 # still 6.1.0-xx-marvell
systemctl --failed
cat /proc/mdstat; df -h /data
apt --purge autoremove   # the held kernel stays
```

Day to day, keep the box current with `apt update && apt upgrade`. Never `apt-mark unhold` the kernel or flash-kernel: trixie has no replacement for them. Newer kernels come from this repository instead: continue with [procedure.md](procedure.md), which installs them next to the held 6.1 kernel and keeps it as the fallback.

## Recovery and rollback

Your data is safe throughout. `/data` (md RAID1) and the `storage` LVM VG on the USB disks are only reassembled, never rewritten, and both can be read on any Linux PC with mdadm and LVM.

| Where it went wrong | Way back |
| --- | --- |
| Phase 1 | Put the old 2 GB card back in the reader; nothing else has changed |
| Phase 2, before the first new kernel is flashed | Old card still works: buster's 4.19 kernel is in the resized flash |
| Phase 3 or later, box doesn't boot | Serial console (115200 baud) to see where it stops; then follow Recovery.md in the qnap\_mtd\_resize repo, which covers reinstalling or restoring the QNAP firmware. Once the NAS runs this repository's kernels, start with [recovery.md](recovery.md) instead |
| Flash completely broken | QNAP recovery mode (hold reset while powering on) reflashes QNAP firmware; then reinstall Debian per the cyrius.com recovery page |

Don't write the old `mtd*.backup` files back with `flashcp` after Phase 2. The partition boundaries have moved, so they no longer line up.

## Sources

- [Debian on QNAP TS-21x/TS-22x: upgrade options](https://www.cyrius.com/debian/kirkwood/qnap/ts-219/upgrade) (Martin Michlmayr)
- [qnap\_mtd\_resize\_for\_bullseye](https://github.com/amouiche/qnap_mtd_resize_for_bullseye) (Arnaud Mouiche): flash resize script, Recovery.md, bookworm reports
- [Recovery mode of QNAP TS-21x/TS-22x](https://www.cyrius.com/debian/kirkwood/qnap/ts-219/recovery/)
- [Debian 13 release notes: last release for armel](https://www.debian.org/releases/trixie/release-notes/issues.html)
- [Debian bookworm release information: LTS architectures](https://www.debian.org/releases/bookworm/)
- [debian-user: armel security support in trixie](https://lists.debian.org/debian-user/2025/09/msg00150.html)
- [debian-user: bullseye armel only on archive.debian.org](https://lists.debian.org/debian-user/2025/08/msg00425.html)
- [Debian 11 LTS end of life](https://www.debian.org/news/2026/20260831)
- [Buster to bookworm upgrade walkthrough](https://kingtam.eu.org/posts/buster2bookworm/) (generic arm64 guide; source of the apt sequence)
