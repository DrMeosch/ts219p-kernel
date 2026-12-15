# Size budget: the 3 MiB kernel partition

`uImage = 64-byte U-Boot header + zImage + appended DTB` must be ≤ 3,145,728 bytes, and
`scripts/check-size.sh` also demands `SIZE_MARGIN_BYTES` (64 KiB) free. Only **built-in** code
counts; modules live on the root filesystem and their size doesn't matter for flash.

## Reference points

| Kernel | Config | Compression | uImage bytes | Free |
|---|---|---|---|---|
| 4.19.0-21-marvell (Debian buster) | Debian marvell | Debian default | 2,067,802 | 1,077,926 |
| 6.1.0-9-marvell (Debian bookworm) | Debian marvell | Debian default | ~2,678,784 (vmlinuz, per qnap_mtd_resize README) | ~465,000 |
| 6.1.0-50-marvell (Debian bookworm, the NAS's known-good kernel) | Debian marvell | xz | 2,654,946 (vmlinuz 2,643,304 + DTB 11,578 + 64, from Debian's package) | 490,782 |
| 6.12.122-kirkwood (this repo, test build 2026-12-15) | `mvebu_v5_defconfig` + fragments 00–40 + 35 (untrimmed) | xz | 3,654,294 | **−508,566 (too big)** |
| 6.12.122-kirkwood (this repo, test build 2026-12-15) | same + trimming in 35-defconfig-extras, checked on the packaged vmlinuz | xz | 2,950,118 | 195,610 |
| 6.12.122-kirkwood (container and host build, 2026-12-15, PLAN.md P9) | same; Debian trixie gcc 14.2.0 (rows above: Ubuntu 24.04 gcc 13.3) | xz | 2,958,790 | 186,938 |
| 6.12.122-kirkwood (container build, 2026-12-15, PLAN.md P1) | `BASE_CONFIG=nas`: Debian `config-6.1.0-50-marvell` + fragments 00–40, no 90-trim; Debian trixie gcc 14.2.0 | xz | 2,956,054 | 189,674 |

## How to trim

1. `make size-report`: per-directory built-in size and the largest symbols. Large *data*
   symbols that are mostly zeros (e.g. `_printk_rb_static_infos`) compress to almost nothing; look at code.
2. Try `EXTRA_FRAGMENTS="90-trim" make config build`.
3. Still too big: add targeted lines to `config/fragments/90-trim.config` (or a new
   `9x-*.config`), preferring `=m` over off. Candidates in order of safety:
   wireless, sound, HID, DSA, MMC, DRM/FB/VT, other filesystems (`EXT2_FS`, `FAT_FS`,
   `CRAMFS`, `JFFS2_FS`, `UBIFS_FS`), other SoCs (`ARCH_ORION5X`, `ARCH_DOVE`, `ARCH_MV78XX0`),
   tracing (`FUNCTION_TRACER`, `KPROBES`), `IO_URING`, `BPF_SYSCALL` (systemd uses it for
   cgroup firewalling; dropping it only loses that feature), then `CC_OPTIMIZE_FOR_SIZE`.
4. Never touch anything in `config/required.list`.
5. Record the before/after uImage size in the table above.
