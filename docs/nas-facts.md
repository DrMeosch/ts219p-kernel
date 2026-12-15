# NAS facts

What is known about the target machine, as of 2026-12-15. Refresh with `make nas-state`;
update this file when the NAS changes (and say so in CHANGELOG.md).

## Hardware

| Item | Value |
|---|---|
| Model | QNAP TS-219P+ (device tree model "QNAP TS219 family") |
| SoC | Marvell Kirkwood 88F6282, Feroceon 88FR131 (ARMv5TE), 1.6 GHz (`cpuinfo_max_freq` 1600000) |
| RAM | 512 MB |
| DTB | `kirkwood-ts219-6282.dtb` (88F6282 variant, picked by flash-kernel's `kirkwood-qnap` probe) |
| Flash | 16 MiB SPI NOR on `spi0.0`, 4 KiB erase blocks |
| Serial console | internal header, 3.3 V TTL, 115200 8N1, `ttyS0` |
| Bays | 2 × SATA HDD, md0 RAID1 (`/data`, ext4) |
| Root disk | SD card in a USB card reader, `/dev/sda` |
| USB disks | no USB LVM volume group (the `storage` VG listed here before no longer exists) |
| Cooling | fanless; `qcontrol` runs with `has_fan = false`, which is correct for this unit |

## Software

| Item | Value |
|---|---|
| OS | Debian 13 trixie, armel (dpkg architecture `armel`) |
| Running kernel | the known-good kernel |
| Known-good kernel | `6.1.0-50-marvell` (Debian `6.1.176-1`, the last bookworm marvell kernel), held: dpkg status `hi` (`nas-state/known-good-kernel.txt`). Its config is `config/base/config-6.1.0-50-marvell` |
| Other kernels | `linux-image-marvell` (meta package) held; `5.10.0-32-marvell` still installed (`ii`, `/boot/vmlinuz.old`); two 4.19 kernels removed with config left (`rc`) |
| flash-kernel | 3.107 (bookworm), held; machine entry below |
| Other tools | u-boot-tools 2025.01, initramfs-tools 0.148.4, mtd-utils 2.3.0 (trixie) |
| Initramfs | initramfs-tools: `initramfs.conf` says `MODULES=most`, `COMPRESS=zstd`; `conf.d/` overrides them with `COMPRESS=xz`, `MODULES=dep`, `RESUME=none` |
| Root | `/dev/mapper/debian--vg-root` (ext4, VG `debian-vg`, LV `root`) on `/dev/sda5`; `/boot` = `/dev/sda1` (separate file system, about 234 MB) |
| `/boot` | `vmlinuz-<v>`, `initrd.img-<v>`, `dtbs/<v>/kirkwood-ts219-6282.dtb` with `dtb-<v>` and `dtb` symlinks (written by flash-kernel) |
| Swap | `/swapfile`, 1 GiB, `vm.swappiness=10` |

## Flash layout (resized with qnap_mtd_resize, 2026-12-14)

| mtd | Name | Offset | Size | Content |
|---|---|---|---|---|
| mtd0 | uboot (ro) | 0x000000 | 512 KiB | QNAP U-Boot |
| mtd4 | U-Boot_Config | 0x080000 | 256 KiB | U-Boot environment |
| mtd5 | NAS_Config | 0x0C0000 | 256 KiB | QNAP config (unused by Debian) |
| mtd1 | Kernel | 0x100000 | 3 MiB | uImage = zImage + DTB (flash-kernel) |
| mtd3 | Kernel_legacy | 0x200000 | 2 MiB | overlaps Kernel; window used by the old layout's fallback |
| mtd2 | RootFS1 | 0x400000 | 12 MiB | initramfs (flash-kernel) |

`/proc/mtd` sizes: Kernel `00300000`, RootFS1 `00c00000`.

U-Boot environment (do not change):

```
bootcmd=uart1 0x68;cp.l 0xf8100000 0x800000 0xc0000;cp.l 0xf8400000 0xb00000 0x300000;bootm 0x800000;echo Kernel_legacy layout fallback;bootm 0x900000
bootargs=console=ttyS0,115200 root=/dev/ram initrd=0xb00000,0xc00000 ramdisk=34816 cmdlinepart.mtdparts=spi0.0:512k@0(uboot)ro,3M@0x100000(Kernel),12M@0x400000(RootFS1),2M@0x200000(Kernel_legacy),256k@0x80000(U-Boot_Config),256k@0xc0000(NAS_Config) mtdparts=spi0.0:512k@0(uboot)ro,3M@0x100000(Kernel),12M@0x400000(RootFS1),2M@0x200000(Kernel_legacy),256k@0x80000(U-Boot_Config),256k@0xc0000(NAS_Config)
```

Original (pre-resize) values, for reference only:

```
bootcmd=uart1 0x68;cp.l 0xf8200000 0x800000 0x80000;cp.l 0xf8400000 0xa00000 0x240000;bootm 0x800000
bootargs=console=ttyS0,115200 root=/dev/ram initrd=0xa00000,0x900000 ramdisk=34816
```

`/etc/fw_env.config`: `/dev/mtd4 0x0000 0x1000 0x40000 1`.

## flash-kernel (3.107, held)

Machine entry used (from `/usr/share/flash-kernel/db/all.db`; there is no local `/etc/flash-kernel/db`):

```
Machine: QNAP TS219 family
Kernel-Flavors: kirkwood marvell
DTB-Id: !kirkwood-qnap
DTB-Append-From: 3.17-rc1
Machine-Id: 2139
Mtd-Kernel: Kernel
Mtd-Initrd: RootFS1
U-Boot-Kernel-Address: 0x00008000
Required-Packages: u-boot-tools
Bootloader-Sets-Incorrect-Root: yes
```

What that means for a kernel package (from `/usr/share/flash-kernel/functions` 3.107):
- **Release name**: only kernels whose release ends in `kirkwood` or `marvell` (`Kernel-Flavors`)
  are flashed; anything else is skipped with "does not match any of the expected flavors" and exit 0.
  This repo's `LOCALVERSION=-kirkwood` matches.
- **Which version**: the newest installed version (`linux-version list | sort`), unless
  `flash-kernel --force <version>` is used. A 6.12 kernel is newer than the known-good 6.1.
- **DTB name**: `DTB-Id: !kirkwood-qnap` runs the `dtb-probe/kirkwood-qnap` script, which reads
  the machine name from `/proc/device-tree/model` and the SoC variant from the *running* kernel
  (SoC bus ID, PCI bridge ID or Ethernet PHY addresses): `kirkwood-ts219-6282.dtb`.
- **DTB file**: `find /etc/flash-kernel/dtbs -name <dtb>`, then
  `find /usr/lib/linux-image-<version> -name <dtb>`. `find` recurses, so a DTB in a
  `marvell/` subdirectory is found as well.
- **Kernel partition**: `DTB-Append-From: 3.17-rc1` appends the DTB to the zImage for every
  newer kernel; `U-Boot-Kernel-Address` wraps it with `mkimage` (64-byte header); the result is
  written to the `Kernel` partition (`Mtd-Kernel`).
- **Initramfs partition**: `/boot/initrd.img-<version>` is written to `RootFS1` (`Mtd-Initrd`)
  as is, padded with zeros to the full 12 MiB (no U-Boot header), which is why it takes minutes.

Hooks installed on the NAS (stock Debian; this repo adds none, see PLAN.md P3):

| Directory | Scripts |
|---|---|
| `/etc/kernel/postinst.d` | `initramfs-tools`, `unattended-upgrades`, `zz-flash-kernel` |
| `/etc/kernel/postrm.d` | `initramfs-tools`, `zz-flash-kernel` |
| `/etc/initramfs/post-update.d` | `flash-kernel` |

## flash-kernel output format (real, 2026-12-14)

```
kirkwood-qnap: machine: QNAP TS219 family
Using DTB: kirkwood-ts219-6282.dtb
flash-kernel: installing version 4.19.0-21-marvell
flash-kernel: appending /usr/lib/linux-image-4.19.0-21-marvell/kirkwood-ts219-6282.dtb to kernel
Generating kernel u-boot image... done.
Flashing kernel (using 2067802/3145728 bytes)... done.
Flashing initramfs (using 5957616/12582912 bytes)... done.
```

Flashing the 12 MiB initramfs partition takes several minutes. Two hooks call flash-kernel:
`/etc/initramfs/post-update.d/flash-kernel` after every initramfs update and
`/etc/kernel/postinst.d/zz-flash-kernel` after a kernel install. Run by hand (`update-initramfs -u`,
`flash-kernel --force`), flash-kernel flashes at once. Called from a package's maintainer script,
as both hooks are during `dpkg -i`, 3.107 defers to its dpkg trigger ("deferring update (trigger
activated)") and flashes the newest kernel once when dpkg processes triggers. Whether a kernel
install really flashes once or twice is open (PLAN.md P10).

## Known issues on the NAS (not kernel related)

- `NetworkManager-wait-online.service` failed once after the bullseye upgrade (boot timeout; network works).
