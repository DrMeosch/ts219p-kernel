#!/bin/sh
# Runs ON THE NAS (via `ssh nas sh -s`). Read-only: prints everything the build side needs.
# Sections start with "### <name>" so they can be split later.
section() { echo; echo "### $1"; }
run() { "$@" 2>&1 || echo "(exit $?)"; }

section date;            run date -u
section uname;           run uname -a
section os-release;      run cat /etc/os-release
section debian_version;  run cat /etc/debian_version
section dpkg-arch;       run dpkg --print-architecture
section model;           run cat /proc/device-tree/model; echo
section cpuinfo;         run cat /proc/cpuinfo
section cpufreq-max;     run cat /sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq
section mtd;             run cat /proc/mtd
section cmdline;         run cat /proc/cmdline
section uboot-env;       run fw_printenv bootcmd bootargs
section kernel-packages; run dpkg-query -W -f '${db:Status-Abbrev} ${Package} ${Version}\n' 'linux-image-*' flash-kernel u-boot-tools initramfs-tools mtd-utils
section holds;           run apt-mark showhold
section flash-kernel-db; run sh -c "awk 'BEGIN{RS=\"\"} /TS219/' /usr/share/flash-kernel/db/all.db"
section flash-kernel-etc; run sh -c 'ls -la /etc/flash-kernel/ 2>&1; for f in /etc/flash-kernel/machine /etc/flash-kernel/db; do [ -f "$f" ] && { echo "--- $f"; cat "$f"; }; done; true'
section kernel-hooks;    run sh -c 'ls -la /etc/kernel/postinst.d /etc/kernel/postrm.d /etc/initramfs/post-update.d 2>&1'
section initramfs-conf;  run sh -c 'for f in /etc/initramfs-tools/initramfs.conf /etc/initramfs-tools/conf.d/*; do [ -f "$f" ] && { echo "--- $f"; grep -v "^#" "$f" | grep -v "^$"; }; done; true'
section boot;            run ls -la /boot
section disk;            run df -h / /boot
section memory;          run free -h
section mdstat;          run cat /proc/mdstat
section lsblk;           run lsblk -o NAME,TRAN,SIZE,TYPE,MOUNTPOINT,MODEL
section mounts;          run findmnt -rno TARGET,SOURCE,FSTYPE
section failed-units;    run systemctl --failed --no-legend
section lsmod;           run lsmod
