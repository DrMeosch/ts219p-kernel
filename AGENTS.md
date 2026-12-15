# AGENTS.md: rules for AI agents working on this repo

This repo builds Linux kernels for **one physical machine**: a QNAP TS-219P+ NAS running
Debian trixie (armel). A bad kernel in its flash can leave it unbootable, and the only way
back is a serial console. Work carefully: correctness and safety come before speed.

Read [ARCHITECTURE.md](ARCHITECTURE.md) before changing anything. Open work is in [PLAN.md](PLAN.md).
Facts about the machine are in [docs/nas-facts.md](docs/nas-facts.md).

## 1. Hard invariants (never break, never "temporarily" disable)

1. **Flash size.** The uImage (zImage + appended DTB + 64-byte header) must fit
   `MTD_KERNEL_BYTES` (3,145,728) with at least `SIZE_MARGIN_BYTES` free. `scripts/check-size.sh`
   enforces this in `build.sh`. Never raise the limit or lower the margin to make a build pass.
2. **Boot-critical options** in `config/required.list` must hold. Most important:
   `ARM_APPENDED_DTB`, `ARM_ATAG_DTB_COMPAT`, `ARM_ATAG_DTB_COMPAT_CMDLINE_FROM_BOOTLOADER`
   (U-Boot passes `mtdparts=` through ATAGs), `KERNEL_XZ`, `RD_XZ`, serial console.
3. **A new kernel must be able to write flash.** MTD + SPI NOR + `SPI_ORION` + cmdline partitions
   must be available (y or m). Without them the NAS can neither update nor roll back.
4. **Keep the known-good Debian kernel** (`KNOWN_GOOD_KERNEL`, e.g. `6.1.0-xx-marvell`) installed and
   held on the NAS. Never purge it, never `apt-mark unhold` it or `flash-kernel`.
5. **Never touch U-Boot.** No `fw_setenv`, no writes to mtd0/mtd4/mtd5, no changes to the flash
   layout. The layout is documented in docs/nas-facts.md and treated as fixed.
6. **Never install `linux-libc-dev`** from bindeb-pkg on the NAS (it would replace Debian's).
7. **Don't touch the NAS's data**: md RAID1 `/data`, the `storage` LVM VG.
   No `vgreduce`, `mdadm --grow`, `fsck` or the like.

## 2. Human gates

You may run anything on the **build host** (`make source config build test lint size-report`).
These need **explicit approval from the human in the current conversation**, every time:

| Action | Why |
|---|---|
| `make deploy` / `scripts/deploy.sh` | writes SPI flash on the NAS |
| rebooting the NAS (`deploy-reboot`, `ssh ... reboot`) | a bad kernel may not come back |
| `make rollback` | writes SPI flash |
| `make prune` | removes packages on the NAS |
| `make install-hooks` | changes /etc on the NAS |
| any other command that writes on the NAS | |

`make nas-state`, `make verify` and `make recovery` are read-only on the NAS apart from
`/root/ts219p-kernel/` and may be run without asking, but say that you ran them.
Never set `ASSUME_YES=1` yourself.

## 3. Workflows

### 3.1 Routine update to a new 6.12.y release
1. `make source` (resolves the newest `v6.12.N`; or `make source TAG=v6.12.N`).
2. `make config`: must end with `OK: N required options satisfied`. Read every `WARN:` from
   check-fragments; a dropped fragment value means a renamed symbol or a dependency change.
3. `make build`: must print `OK: fits` and the module check must pass.
4. Report to the human: release, uImage size and free bytes, config warnings, anything unusual
   in the build log. Ask for approval to deploy.
5. After approval: `make deploy`. If FLASH-CHECK fails, **stop** and follow the script's rollback advice.
6. Human reboots (or approves `make deploy-reboot`), then `make verify`.
7. Record the result in `docs/kernel-history.md` and `CHANGELOG.md`.

### 3.2 Fixing a kernel bug
1. Reproduce or pin down the issue from `make verify` output, `logs/`, or what the human reports.
2. Prefer, in order: (a) a newer 6.12.y that contains the fix; (b) a config change in
   `config/fragments/` with a comment explaining it; (c) a patch in `patches/6.12/` or
   `patches/common/` (see patches/README.md).
3. Bump `DEB_REVISION` when rebuilding the same tag with different config or patches.
4. Same build/report/approval steps as 3.1.

### 3.3 Changing configuration
- Edit **fragments**, never `config/base/*` (that is the NAS's Debian config, refreshed by `make nas-state`).
- Prefer `=m` over `=y`: modules don't count against the 3 MiB flash limit.
- Only boot-critical code belongs built in (see `required.list`). If you add a requirement,
  add it to `config/required.list` with the reason in the commit message.
- After any change: `make config build` and compare the uImage size with the previous build.

### 3.4 Size problems
Follow docs/size-budget.md: `make size-report`, then `EXTRA_FRAGMENTS="90-trim"`, then targeted
`# CONFIG_X is not set` lines in a fragment. Never drop items from `required.list` to save space.

### 3.5 Moving to another kernel series
Allowed series: an LTS kernel that still supports Kirkwood (`MACH_KIRKWOOD`) and ARMv5.
`KERNEL_SERIES=6.1` is the conservative fallback (Debian's own config base, EOL Dec 2027).
A series change is a project: add a PLAN.md entry, run the full test ladder (section 4) and
keep the previous series' newest .deb in `out/` until the new one has passed L3.

## 4. Test ladder

| Level | What | Who | Pass criteria |
|---|---|---|---|
| L0 | `make check` (shellcheck + tests/) | agent | all green |
| L1 | `make config build` | agent | required options OK, `OK: fits`, module check OK, .debs in out/ |
| L2 | `make deploy` (install + flash, no reboot) | agent with approval | preflight OK, FLASH-CHECK OK |
| L3 | reboot + `make verify` | human + agent | no FAIL lines; WARNs explained |

A change is **done** only at the highest level it can affect: script or doc changes need L0,
config/patch/kernel changes need L3 before they count as released.
Every new script function gets an offline test in `tests/` (fixtures in `tests/fixtures/`).

## 5. Code conventions

- Bash with `set -euo pipefail` via `scripts/lib.sh`; NAS-side scripts are POSIX `sh`
  (busybox-safe, no bashisms) because they run on the NAS.
- All settings come from `config/nas.env` (template `config/nas.env.example`). No hardcoded hosts.
- Scripts are idempotent and print `==>` / `OK:` / `WARN:` / `ERROR:` lines via lib.sh helpers.
- Anything that writes to the NAS goes through `confirm`.
- Logs go to `logs/`; the deployment record is `logs/deployments.tsv`.
- Keep `make lint` clean (`shellcheck -S warning`). Keep scripts executable.
- Commit messages: `area: what changed` with a line on why (areas: build, config, deploy,
  nas, docs, tests, patches).

## 6. When you are unsure

Stop and ask the human. Write down what you found in PLAN.md under the relevant item, with
the exact command output. Do not guess about anything that writes flash.
