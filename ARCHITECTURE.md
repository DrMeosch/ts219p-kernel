# Architecture

This repo produces Debian packages of a mainline LTS kernel for a QNAP TS-219P+ and installs
them so the NAS's existing tools (initramfs-tools, flash-kernel) write them to flash.
The build runs on another machine; the NAS (1.6 GHz ARMv5, 512 MB RAM) only installs.

## 1. The machine and how it boots

```mermaid
flowchart LR
    A[Power on] --> B["U-Boot (QNAP, mtd0)<br/>reads bootcmd/bootargs from mtd4"]
    B -->|"cp.l 3 MiB from 0xf8100000"| C["uImage in RAM @0x800000<br/>(zImage + appended DTB)"]
    B -->|"cp.l 12 MiB from 0xf8400000"| D["initramfs in RAM @0xb00000"]
    C --> E["Linux: DTB from appended blob,<br/>cmdline + memory from ATAGs<br/>(mtdparts= defines flash partitions)"]
    D --> E
    E --> F["initramfs-tools: loads USB storage,<br/>dm, md; activates LVM"]
    F --> G["root = /dev/debian-vg/root<br/>on SD card in USB reader"]
    G --> H["systemd: md0 RAID1 -> /data"]
```

Key consequences:
- U-Boot can't pass a device tree, so **the DTB is appended** to the zImage and the kernel
  needs `ARM_APPENDED_DTB` + `ARM_ATAG_DTB_COMPAT`.
- The flash partitions are defined **only** by `mtdparts=` in U-Boot's bootargs (resized layout,
  see docs/nas-facts.md). The kernel must take the command line from the bootloader
  (`ARM_ATAG_DTB_COMPAT_CMDLINE_FROM_BOOTLOADER`), otherwise it would use the DTB's
  partitions and flash-kernel would write to the wrong offsets.
- The kernel partition is **3 MiB**. That is the main constraint on the kernel config.
- The initramfs partition is 12 MiB; xz-compressed initramfs is about 6 MiB.

## 2. Pipeline

```mermaid
flowchart TD
    subgraph host["Build host (container or Debian/Ubuntu)"]
        S1["make nas-state<br/>(read-only snapshot, base config,<br/>lsmod, known-good kernel)"] --> S2
        S2["make source<br/>(stable tag + patches/)"] --> S3
        S3["make config<br/>(base + fragments, olddefconfig,<br/>check-fragments, check-config)"] --> S4
        S4["make build<br/>(zImage, modules, dtbs)"] --> S5{"check-size<br/>fits 3 MiB?"}
        S5 -- no --> X1["trim config<br/>(docs/size-budget.md)"] --> S3
        S5 -- yes --> S6["check-modules vs NAS lsmod"] --> S7["bindeb-pkg -> out/release/"]
    end
    subgraph nas["NAS (human approval)"]
        S7 --> D1["make deploy: preflight.sh"]
        D1 --> D2["dpkg -i linux-image-*.deb"]
        D2 --> H2["initramfs-tools -> update-initramfs<br/>-> flash-kernel (held, bookworm)"]
        H2 --> D3{"FLASH-CHECK<br/>kernel+initramfs done?"}
        D3 -- no --> R1["make rollback<br/>(flash-kernel --force known-good)"]
        D3 -- yes --> D4[reboot] --> D5{"make verify"}
        D5 -- FAIL --> R1
        D5 -- ok --> D6["record in docs/kernel-history.md"]
    end
```

## 3. Components

| Path | Role |
|---|---|
| `config/nas.env` | All settings (host, series, tag pin, base config, board constants). Template: `nas.env.example` |
| `config/base/config-<kg>` | The NAS's known-good Debian kernel config, fetched by `make nas-state`. Default starting point |
| `config/fragments/*.config` | Ordered overrides merged with `merge_config.sh`. `00`–`40` always applied; `35` only for `BASE_CONFIG=defconfig`; `90-trim` opt-in |
| `config/required.list` | Machine-checked list of options that must be y or y/m |
| `config/modules-ignore.list` | Modules on the NAS that a new kernel may lack (with reasons) |
| `scripts/lib.sh` | Env loading, `kmake` (cross make with `LOCALVERSION=`), SSH helpers, `confirm` |
| `scripts/fetch-nas-state.sh` + `nas/collect-state.sh` | Read-only NAS snapshot |
| `scripts/fetch-source.sh` | Shallow clone of a stable tag, applies `patches/` |
| `scripts/configure.sh` | Base + fragments → `.config`; runs both config checks |
| `scripts/build.sh` | Compile, size check, module check, `bindeb-pkg`, checksums, build-info |
| `scripts/check-*.sh` | Pure checks (config, fragments, size, modules); unit-tested |
| `scripts/deploy.sh` + `nas/preflight.sh` | Preflight on the NAS, `dpkg -i`, flash-log check, optional reboot |
| `scripts/lib-flash.sh` | Parses flash-kernel output (`check_flash_log`) |
| `scripts/verify.sh` | Post-boot health check |
| `scripts/rollback.sh` | `flash-kernel --force <known-good>` |
| `scripts/prepare-recovery.sh` | TFTP-bootable images for serial-console recovery |
| `scripts/prune.sh` | Remove old custom kernels (keeps 2 + known-good + running + held) |
| `container/Containerfile` | Debian trixie build environment |
| `.github/workflows/ci.yml` + `scripts/ci.sh` | GitHub Actions: `make check`, the build (reusable `build.yml`: `make container-build`, package checks, job summary, artifact); GitHub Release on a `v<version>-<revision>` tag |
| `.github/workflows/update-check.yml` | Daily: is upstream 6.12.y newer than the newest GitHub Release? Opens one issue per version, builds it with `build.yml`, comments the result. Never tags, releases or deploys |
| `tests/` | Offline tests; `make check` |

## 4. Design decisions

| Decision | Why | Alternative kept in reserve |
|---|---|---|
| Mainline **6.12.y LTS** | Same series as Debian trixie; upstream EOL Dec 2028 (same as trixie's lifetime). Kirkwood DT support is still in mainline | `KERNEL_SERIES=6.1` (EOL Dec 2027): closest to the Debian config, smallest size risk |
| Base config = **NAS's Debian 6.1 marvell config** | Known to boot this exact machine with Debian userspace; same driver set | `BASE_CONFIG=defconfig` (`mvebu_v5_defconfig` + fragments): smaller, used for the test builds in this repo |
| **`make bindeb-pkg`** packaging | Produces real Debian packages whose maintainer scripts run `/etc/kernel/postinst.d`, so the NAS's initramfs-tools and flash-kernel do the flashing exactly like for Debian kernels | Debian `linux` source packaging (PLAN.md item P7) |
| **Held bookworm flash-kernel** | The only flash-kernel version known to work with this board; trixie ships no Kirkwood kernel to test against | none needed while held |
| **No DTB hook**: the held flash-kernel finds the DTB itself | flash-kernel 3.107 looks for the probed `kirkwood-ts219-6282.dtb` with `find /etc/flash-kernel/dtbs`, then `find /usr/lib/linux-image-<v>`; `find` recurses, so it finds the DTB flat (where `bindeb-pkg` installs it for 6.12.122) and in `marvell/` alike. Its own postrm removes the `/boot/dtbs/<v>/` copy. A hook that copied DTBs out of `marvell/` and removed those copies again covered nothing beyond that and was dropped before it was ever installed (PLAN.md P3). If the lookup fails, flash-kernel stops before flashing and FLASH-CHECK fails | A per-version `/etc/kernel/postinst.d` hook, if a future flash-kernel stops recursing; not the `/etc/flash-kernel/dtbs/` override (global: would also affect a rollback to 6.1) |
| **xz** for kernel and initramfs | Smallest images; boot cost ~1–2 s | gzip if xz ever breaks |
| **Reproducible kernel image** (`kmake` fixes build user, host, date and version) | The same tag, config and toolchain give a byte-identical image on any host or in the container, so a size or content change always has a real cause. Date = SOURCE_DATE_EPOCH or the source commit, version = DEB_REVISION | the clock time (kernel default) |
| **CI builds through `make container-build`** (GitHub-hosted runner, docker) | CI and a build host build the same way, in the same container; the size check in build.sh fails the job. Base config chosen by what is committed (NAS snapshot, else defconfig); a release tag fixes tag and revision. No build caches: a fresh source clone and container image cost a few minutes, and nothing stale can change the output | Local `make container-build` only |
| **Update detection on GitHub Actions** (daily scheduled workflow, one issue per version) | Needs no build host that stays up; the issue is the notification and carries the next steps; the build on the opening run shows at once whether the new version still fits. Compares with the GitHub Releases, which are what the NAS installs. Releasing stays a manual tag | A timer on the build host (`make check-updates` exits 10) |
| **No automatic reboot** | Reboot is the irreversible moment; a human decides | `make deploy-reboot` with two confirmations |
| **Known-good Debian kernel stays installed** | `flash-kernel --force` can restore it without the network or a serial console, as long as the running kernel can write flash | TFTP recovery images (`make recovery`) |

## 5. Failure modes

| Failure | Detected by | Effect | Recovery |
|---|---|---|---|
| Kernel too big | `check-size.sh` at build | nothing installed | trim config |
| Required option lost (renamed symbol) | `check-config.sh` / `check-fragments.sh` | build blocked | fix fragment |
| Module used on NAS missing | `check-modules.sh` | build blocked (nas base) | config or `modules-ignore.list` |
| flash-kernel can't find DTB | FLASH-CHECK (`Using DTB` or `Flashing kernel` missing) | flash not written or partial | `make rollback`; check where the package installs the DTB (PLAN.md P3) |
| Flash write interrupted | FLASH-CHECK | flash holds a partial image | `make rollback` **before rebooting** |
| New kernel doesn't boot | no SSH after reboot | NAS down | serial console + `make recovery` images (docs/recovery.md) |
| New kernel boots but lacks MTD | `verify.sh` FAIL on /dev/mtd1 | can't update or roll back from Linux | serial + TFTP recovery; fix config |
| Degraded RAID / missing mount | `verify.sh` | data unavailable | rollback; investigate driver |
