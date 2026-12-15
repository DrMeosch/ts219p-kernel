# NAS facts

What is known about the target machine, as of 2026-12-15. Refresh with `make nas-state`;
update this file when the NAS changes (and say so in CHANGELOG.md).

## Hardware

| Item | Value |
|---|---|
| Model | QNAP TS-219P+ (device tree model "QNAP TS219 family") |
| SoC | Marvell Kirkwood 88F6282, Feroceon 88FR131 (ARMv5TE), 1.6 GHz (`cpuinfo_max_freq` 1600000) |
| RAM | 512 MB |
| DTB | `kirkwood-ts219-6282.dtb` |
| Flash | 16 MiB SPI NOR on `spi0.0`, 4 KiB erase blocks |
| Serial console | internal header, 3.3 V TTL, 115200 8N1, `ttyS0` |
| Bays | 2 × SATA HDD, md0 RAID1 (`/data`, ext4) |
| Root disk | SD card in a USB card reader, `/dev/sda` |
| USB disks | USB disks in LVM VG `storage` |

## Software

| Item | Value |
|---|---|
| Target OS | Debian 13 trixie, armel |
| Known-good kernel | last Debian bookworm `linux-image-6.1.0-*-marvell`, held (exact version: `nas-state/known-good-kernel.txt`) |
| flash-kernel | bookworm version, held |
| Initramfs | initramfs-tools, `COMPRESS=xz`, `RESUME=none` |
| Root | `/dev/mapper/debian--vg-root` (ext4) on `/dev/sda5`; `/boot` = `/dev/sda1` (243 MB, ext2/ext4) |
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

Flashing the 12 MiB initramfs partition takes several minutes. `update-initramfs -u` already
calls flash-kernel through `/etc/initramfs/post-update.d/flash-kernel`; a kernel package install
flashes twice (initramfs hook + `zz-flash-kernel`).

## Known issues on the NAS (not kernel related)

- LVM VG `storage` is incomplete (a PV is missing), so one of its LVs is not activated at boot.
  Unrelated to the kernel. **Agents: do not touch.**
- `NetworkManager-wait-online.service` failed once after the bullseye upgrade (boot timeout; network works).
