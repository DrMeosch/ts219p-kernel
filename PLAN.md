# PLAN: open work

Items that could not be completed or verified when this repo was created (2026-12-15),
because they need the real NAS, its final config, or hardware access. Agents: pick the lowest
open number whose prerequisites are met, follow AGENTS.md, and update the item with what
you found (commands and output). Tick it only when its acceptance criteria are met.

Status legend: `[ ]` open · `[~]` in progress · `[x]` done.

## Verified when the repo was created
- [x] Offline tests and shellcheck (`make check`): all green.
- [x] Cross-build of v6.12.122 for armel on Ubuntu 24.04 (gcc 13 cross), `BASE_CONFIG=defconfig`:
      compiles in ~6 min on 2 cores; untrimmed uImage 3,654,294 bytes (too big, correctly
      rejected); trimmed (35-defconfig-extras) 2,948,830 bytes (fits, 196,898 free).
- [x] `bindeb-pkg` packaging and `check-modules.sh` against a sample lsmod list
      (see the bottom of this file for results).
- [x] flash-log parser against the real flash-kernel output from 2026-12-14.
- [x] Deploy decision flow with a fake NAS (tests/test_deploy_flow.sh): good flash recorded;
      failed flash → "DO NOT REBOOT" → rollback to the known-good kernel; tampered .deb refused.
- [x] NAS-side scripts parse under dash; preflight blocks on a non-NAS machine.

## P1 [x] Build with the NAS's own config (`BASE_CONFIG=nas`)
Needs: NAS on bookworm/trixie with `6.1.0-*-marvell` installed; SSH access.
1. `make nas-state` → `config/base/config-6.1.0-*-marvell`, `nas-state/lsmod.txt`. Commit both,
   with `nas-state/known-good-kernel.txt`; CI then builds from this base instead of defconfig.
2. `make source config build`. Read every `WARN:` from check-fragments.
3. If TOO BIG: `EXTRA_FRAGMENTS="90-trim"`, then docs/size-budget.md.
4. Update the table in docs/size-budget.md.
Acceptance: `OK: fits` with ≥ 64 KiB margin, module check OK, `required.list` OK.

Done 2026-12-15. NAS snapshot (trixie, known-good `6.1.0-50-marvell` held). Committed:
`config/base/config-6.1.0-50-marvell` (unchanged from Debian's package, source in
config/base/README.md), `nas-state/lsmod.txt` (79 lines), `nas-state/known-good-kernel.txt`.
- Build: `BASE_CONFIG=nas make source config build` (default tag v6.12.122, fragments 00–40,
  no `EXTRA_FRAGMENTS`), in the builder container on an amd64 docker host (2 cores):
  compile 71 min, 2,822 modules.
- `make config`: `OK: 48 required options satisfied`; no `WARN:` from check-fragments.
  olddefconfig rewrote four base values whose symbol type changed since 6.1, each to the same
  meaning: `BASE_SMALL=0` (int) → not set (bool), `FSCACHE=m` → `y` (now a bool inside the
  modular netfs), `CRYPTO_ARCH_HAVE_LIB_CHACHA/POLY1305=m` → `y` (hidden bools).
- Size: `zImage 2944432 + dtb 11558 -> uImage 2956054 bytes`; 93.9% used, **189,674 bytes
  free** (margin 65,536); `OK: fits` on the compiled and on the packaged kernel. No trimming needed.
- Module check: `OK: all 78 modules loaded on the NAS are available`. Two are listed in
  `config/modules-ignore.list`: `t10_pi` (built into the block layer in 6.12) and `multipath`
  (md-multipath, gone upstream in 6.12; unused, the NAS uses RAID1).
- Fixed on the way: `fetch-nas-state.sh` ignored held (`hi`) kernels and would have taken the
  older 5.10 kernel's config; bindeb-pkg labelled the packages `armhf` because Debian's config
  sets `CONFIG_VFP` (headers build failed on a missing `arm-linux-gnueabihf-gcc`, and dpkg on the
  armel NAS would refuse the image), so build.sh now sets `KBUILD_DEBARCH=armel`.
- Package: `linux-image-6.12.122-kirkwood_6.12.122-1_armel.deb`, DTBs flat in
  `/usr/lib/linux-image-6.12.122-kirkwood/`, postinst runs `/etc/kernel/postinst.d`.

## P2 [ ] First hardware boot of a 6.12 kernel (L2 + L3)
Needs: P1, P3 and P4 done, the human present, serial adapter connected (strongly advised).
1. `make recovery` (P5 prepared), `make deploy`, reboot, `make verify`.
2. Check beyond verify.sh: `ethtool eth0` (1000 Mb/s), `hdparm -t` on both SATA disks,
   `cat /sys/class/thermal/thermal_zone0/temp`, `hwclock -r`, cpufreq governor,
   buttons/LEDs, power button and power-off (`qcontrol` talks to QNAP's PIC on ttyS1, see P11;
   the unit is fanless), and that `/usr/share/flash-kernel/dtb-probe/kirkwood-qnap` still
   prints `kirkwood-ts219-6282.dtb` under 6.12 (it probes the running kernel, see P3).
3. Let it run 24 h; check `dmesg` and `journalctl -p err`.
Acceptance: verify.sh without FAIL, all checks above OK, row in docs/kernel-history.md.

## P3 [x] Does the held flash-kernel find DTBs in `marvell/`?
Yes, and the 6.12.122 package installs them flat anyway (see results below). Answer: no DTB hook.
1. On the NAS: `grep -n "find\|dtb" /usr/share/flash-kernel/functions | head -50`.
2. Record which directories `find_dtb_file` searches, and whether it recurses.
Acceptance: answer recorded here and in ARCHITECTURE.md §4 ("No DTB hook" row).

Settled by the NAS snapshot (2026-12-15): flash-kernel 3.107's `functions` on the NAS is the
file from Debian's `flash-kernel_3.107` package. With the machine entry
(docs/nas-facts.md) it works like this:
- DTB name: `DTB-Id: !kirkwood-qnap` runs `dtb-probe/kirkwood-qnap`, which prints a bare
  `kirkwood-ts219-6282.dtb` from the *running* kernel's SoC bus ID, PCI bridge ID or PHY addresses.
- `find_dtb_file`: `find /etc/flash-kernel/dtbs -name <dtb>`, then
  `find /usr/lib/linux-image-<version> -name <dtb>`. **`find` recurses**, so a DTB in
  `marvell/` is found; the hook is not needed for that.
- `handle_dtb` copies it to `/boot/dtbs/<version>/` (plus `dtb-<version>` and `dtb` links), and
  `DTB-Append-From: 3.17-rc1` appends it to the zImage before `mkimage`.
- Removal: `handle_dtb` run from `/etc/kernel/postrm.d` removes `/boot/dtbs/<version>/<dtb>`
  and the `dtb-<version>` and `dtb` links that point at it.

Decided 2026-12-15: the `00-ts219-dtb` hook is removed (it was never installed on the NAS). Its
postinst copied `marvell/kirkwood-*.dtb` up one level, which the recursive `find` makes
unnecessary; its postrm only removed those copies again. Gone with it: `nas/hooks/`,
`scripts/install-hooks.sh`, `make install-hooks`, its test and the preflight check. If a later
flash-kernel or kernel series breaks the lookup, flash-kernel stops before flashing and
FLASH-CHECK fails before any reboot. ARCHITECTURE.md §4 records the decision. The probe under
6.12 is checked in P2 (later installs and rollbacks run it from 6.12).

## P4 [~] Confirm the rollback command on the held flash-kernel
`scripts/rollback.sh` runs `flash-kernel --force <version>`.
1. On the NAS: `flash-kernel --help`, `man flash-kernel`; confirm `--force` exists and flashes a
   non-newest version.
2. While everything works, do one real rollback cycle: `make rollback` (known-good), reboot,
   `make verify RELEASE=<known-good>`, then re-flash the newest with
   `make rollback RELEASE=<newest>`.
Acceptance: transcript recorded here; adjust rollback.sh if the option differs.

Settled from flash-kernel 3.107 (code and man page) and the snapshot:
- `flash-kernel [--supported] [--force] [kvers]`: `--force` exists. Without it only the newest
  installed version (`linux-version list | sort`) is flashed; with it, an older one is flashed
  ("forcing install of <kvers> instead of <newest>").
- The forced kernel stays in flash only until the next kernel or initramfs update: both hooks
  call flash-kernel again, which flashes the newest installed kernel, i.e. the 6.12 one that was
  rolled back from. To keep a rollback, remove that package (its postrm flashes the newest
  remaining kernel). rollback.sh now says so.
- Found on the way and fixed: rollback.sh and preflight.sh accepted only dpkg status
  `install ok installed`; held packages (the known-good kernel, flash-kernel) report
  `hold ok installed`, so on this NAS preflight would have blocked every deploy and rollback
  would have refused the known-good kernel.
Left: step 2 (a real rollback cycle).

## P5 [ ] Test the serial + TFTP recovery path
Needs: USB-TTL adapter (3.3 V), TFTP server, `make recovery`.
1. Follow docs/recovery.md while the NAS is healthy (boot the known-good kernel over TFTP, don't flash).
2. Confirm: U-Boot has `tftpboot`; which env vars it needs; whether `initrd=` needs the exact
   size or 0xc00000 works.
Acceptance: docs/recovery.md updated with a working transcript; "untested" note removed.

## P6 [x] bindeb-pkg maintainer scripts call `/etc/kernel/postinst.d`
Checked on the 6.12.122 test package (see results at the bottom). Re-check when changing kernel series.

## P7 [ ] Optional: build from Debian's trixie `linux` source instead of kernel.org
Gives exactly Debian's patch set and security backports.
1. Add `SOURCE=debian` to fetch-source.sh: `apt-get source linux=<trixie version>` (needs
   trixie deb-src on the build host or in the container), unpack, use the tree with our `.config`.
2. Same configure/build path (`bindeb-pkg` works in Debian's tree).
Acceptance: a package built both ways boots (L3); docs updated.

## P8 [~] Automate update detection (no automatic deploy)
A daily GitHub Actions workflow (`.github/workflows/update-check.yml`, docs/procedure.md
section G) instead of the timer on the build host planned first: the repo has CI and GitHub
Releases now, so the check needs no build host that stays up, the notification is an issue
with the next steps, and it compares with the Releases, which are what the NAS installs.
1. Daily: newest upstream v6.12.N (`scripts/check-updates.sh --against <version>`, exit 10 =
   newer) vs. the newest kernel of `KERNEL_SERIES` among the GitHub Releases (none = update available).
2. Newer: open the issue "Kernel v6.12.N is available" once (exact title), close older update
   issues with a pointer; on that run only, build the tag with the CI build (`build.yml`) and
   comment size, free bytes, module check and the run URL on the issue.
3. Never tag, release, push or deploy. Re-enable its own workflow on every run so GitHub's
   60-day inactivity rule does not stop the schedule.
Acceptance: dry runs against kernel.org and the Releases API (done, see below), then one real
scheduled or manual run that opens an issue and comments a green build.

Dry runs 2026-12-15 (`scripts/ci.sh update-check --dry-run`, real kernel.org and Releases API,
no release published yet):
- As is: `newest upstream: v6.12.122; compared with: none` → would open "Kernel v6.12.122 is
  available" with the tag commands for `v6.12.122-1` and the install steps; wrote nothing.
- `--pretend-released 6.12.100`: the same issue, "newest release: v6.12.100 (pretended ...)".
- `--pretend-released 6.12.122`: `up to date; nothing to do`.
Left: the first real run after the merge.

## P9 [x] Test the container build
`make container-build` (podman or docker) on the real build host.
Acceptance: identical uImage size to a host build of the same tag and config.

Done 2026-12-15 on an amd64 docker host (2 cores), v6.12.122 (default tag: newest v6.12.N),
`BASE_CONFIG=defconfig` (no NAS config yet, P1), both with Debian trixie's gcc 14.2.0:
- Container: image from `container/Containerfile`, `make source config build` with the docker flags
  of `scripts/container.sh` (calling user's uid, no terminal, `BASE_CONFIG` from the environment).
- Acceptance run, from a clean checkout of this branch without config/nas.env, against a remote
  docker daemon over TLS on an amd64 host (2 cores); the builder image was built by `scripts/container.sh`:
  `DOCKER_HOST=tcp://<amd64 host>:2376 DOCKER_TLS=1 DOCKER_CERT_PATH=<client certs> CONTAINER_ENGINE=docker BASE_CONFIG=defconfig make container-build TAG=v6.12.122`
  - Exit 0 in 21 min 52 s (source clone, config, build, packaging). The repo was copied into the
    per-checkout volume, built as the image's builder user, and out/, logs/ and build/configs/ came
    back; the helper container and volume were gone afterwards.
  - `OK: 48 required options satisfied`; `zImage 2947168 + dtb 11558 -> uImage 2958790 bytes`;
    `partition 3145728 bytes: 94.0% used, 186938 bytes free (margin required: 65536)`; `OK: fits`
    (early and packaged check agree). out/6.12.122-kirkwood/ holds the linux-image and linux-headers
    .debs, SHA256SUMS, build-info.txt, the config and uImage-check.txt.
  - Module check: SKIPPED (`WARN: no nas-state/lsmod.txt; skipping module comparison`), as in all
    runs: there was no NAS lsmod snapshot yet (added by P1).
  - Against the host build of the same tag and config (plain `debian:trixie`, `make deps`,
    `make source config build`): uImage 2,958,790 bytes on both. The packaged vmlinuz and the kernel
    config are identical; the linux-image .debs (142 modules) differ only in `changelog.Debian.gz`.
- Host: plain `debian:trixie`, `make deps`, then `make source config build`.
- First round: uImage 2,959,518 (container) vs 2,959,582 (host) bytes. Same config and compiler;
  every differing byte came from the build time (version string, built-in initramfs mtimes,
  build ID). Fixed: `kmake` now sets `KBUILD_BUILD_TIMESTAMP` (SOURCE_DATE_EPOCH or the source
  commit date) and `KBUILD_BUILD_VERSION` (DEB_REVISION).
- After the fix: uImage **2,958,790 bytes on both** (186,938 free), the early and the packaged size
  check agree, `arch/arm/boot/Image` and the packaged vmlinuz are byte-identical, and both
  linux-image .debs hold the same 341 files (142 modules) with identical content except the
  packaging date in `changelog.Debian.gz` (written by the kernel's mkdebian).
- Found and fixed on the way: `make deps` lacked ca-certificates (git could not clone over
  https on a minimal Debian); container.sh always passed `-it` (fails without a terminal), ran
  docker as uid 1000 regardless of the calling user, sent the whole repo as build context and
  dropped TAG and settings from the environment; settings in the environment were overwritten by
  config/nas.env, so `EXTRA_FRAGMENTS="90-trim" make config build` did nothing.
- Added by the acceptance work: remote engine support (repo copied into a volume instead of a bind
  mount, results copied back; detected via docker context / podman connection), forwarding of
  SOURCE_DATE_EPOCH, KBUILD_BUILD_TIMESTAMP and KBUILD_BUILD_VERSION, and a fix for the remote copy
  archiving files under nas-state/ and patches/ twice (tar stores the second copy as a hard link to
  itself, which docker's extractor rejects with `Could not find the file /work in container ...`).

## P10 [~] Optional: avoid the double flash during `dpkg -i`
A kernel install flashes twice (initramfs post-update hook, then `zz-flash-kernel`), costing
several extra minutes. Investigate a safe way to flash once; keep it if unsure.

What the snapshot shows (stock Debian hooks, flash-kernel 3.107): the kernel package's postinst
runs `/etc/kernel/postinst.d/initramfs-tools` (`update-initramfs -c`, whose
`/etc/initramfs/post-update.d/flash-kernel` calls `flash-kernel <version>`), then
`zz-flash-kernel` (`flash-kernel <version>` again). Those are the two calls. But inside a
maintainer script (`DPKG_MAINTSCRIPT_PACKAGE` set) 3.107 does not flash: it activates its
`flash-kernel` dpkg trigger ("deferring update (trigger activated)"), and the trigger runs
`flash-kernel` once for the newest kernel. By the code, `dpkg -i` should flash once.
Next: count the `Flashing kernel` lines in the first real deploy log (`logs/deploy-*.log`).
If it is one, close this item; if two, find out why the trigger is bypassed.

## P11 [ ] QNAP PIC (buttons, power-off) under the new kernel
The TS-219P+ power button and power-off go through a PIC on ttyS1 (`qcontrol` package on Debian).
The unit is fanless: `qcontrol` is installed and runs with `has_fan = false`, which is correct
(NAS snapshot, 2026-12-15), so there is no fan control to test.
1. Test the power button and `qcontrol` power-off on 6.1, then 6.12 (needs ttyS1 under 6.12).
Acceptance: power button and power-off behave the same on both kernels.

## P12 [ ] Lifecycle
- 6.12 LTS projected EOL: Dec 2028 (kernel.org). Trixie support ends around 2028 as well.
- Before then: decide the next step (6.18 LTS if Kirkwood/ARMv5 still builds and fits,
  or retire the hardware). Track mainline discussions about removing ARMv5/Kirkwood support.
Acceptance: decision recorded here by mid-2028.

---

## Results from the creation session (2026-12-15)

Filled in below by the session that created the repo.

### Test build: v6.12.122, `BASE_CONFIG=defconfig`, Ubuntu 24.04 host, gcc 13.3 cross, 2 cores
- `make config`: 48 required options satisfied; no fragment values dropped after fixing
  `ARM_KIRKWOOD_CPUFREQ` (bool, not tristate) and leaving `EXT4_FS` to the base config.
- Untrimmed defconfig: uImage 3,654,294 bytes, rejected by check-size (−508,566 free). Biggest
  built-in parts: net/mac80211 + net/wireless (~770 KB), drivers/hid (~280 KB), sound (~310 KB),
  net/dsa + drivers/net/dsa (~180 KB), MMC, ext2/FAT/cramfs.
- Trimmed (now in 35-defconfig-extras): uImage 2,950,118 bytes from the packaged vmlinuz, 195,610 free.
- Compile time: ~6 min full, <1 min incremental (2 cores).
- `bindeb-pkg` needs `DPKG_FLAGS=-d` when cross-building (build-dep check wants armel libssl-dev).
- Package: `postinst`/`postrm` run `run-parts /etc/kernel/postinst.d` / `postrm.d` with
  `<release> /boot/vmlinuz-<release>` (P6 done). DTBs are installed **flat**:
  `/usr/lib/linux-image-6.12.122-kirkwood/kirkwood-ts219-6282.dtb`. 142 modules.
- Packaging relinks vmlinux (build number +1), so the zImage grew by ~100–600 bytes between the
  early and the packaged check; build.sh now checks the packaged files.
- Module check against a sample 17-module lsmod list: all available. The real list comes with P1.

