# ts219p-kernel

Build, install and roll back mainline LTS kernels (6.12.y) for a **QNAP TS-219P+** NAS
running **Debian 13 trixie (armel)**, after Debian stopped shipping Kirkwood kernels.

The build runs on another machine (Debian/Ubuntu host or the included container) and produces
real `.deb` packages. On the NAS, `dpkg -i` hands them to the NAS's own initramfs-tools and the
held flash-kernel, which write them into the 3 MiB / 12 MiB flash partitions.

```
make nas-state                 # read-only snapshot of the NAS + its known-good kernel config
make source config build       # newest v6.12.N -> out/<release>/linux-image-*.deb
make deploy                    # preflight, install, flash (asks first; no reboot)
ssh root@nas reboot; scripts/verify.sh --wait
make rollback                  # flash the known-good Debian 6.1 kernel back if needed
```

## Start here

| You are | Read |
|---|---|
| doing an update | [docs/procedure.md](docs/procedure.md) |
| an AI agent | [AGENTS.md](AGENTS.md), then [ARCHITECTURE.md](ARCHITECTURE.md) and [PLAN.md](PLAN.md) |
| in trouble | [docs/recovery.md](docs/recovery.md) |
| fighting the size limit | [docs/size-budget.md](docs/size-budget.md) |
| looking for machine details | [docs/nas-facts.md](docs/nas-facts.md) |
| still on an older Debian | [docs/debian-upgrade.md](docs/debian-upgrade.md) |

## Status (2026-12-15)

| Part | State |
|---|---|
| Scripts, checks, offline tests | done; `make check` green |
| Cross-build + packaging of 6.12.122 (upstream defconfig base) | done on a test host; 2,950,118-byte uImage fits (195 KB free) |
| Container build (`make container-build`) | tested (remote docker daemon); same uImage as a host build (PLAN.md P9) |
| GitHub CI (`make check`, container build, .deb artifacts, release on a `v<version>-<revision>` tag) | set up; see [docs/procedure.md](docs/procedure.md) section F |
| Build from the NAS's own Debian config | done: 6.12.122 from the known-good 6.1.0-50-marvell config, 2,956,054-byte uImage fits (189 KB free), all NAS modules available (PLAN.md P1); CI builds from it |
| Update detection (daily GitHub Actions check: an issue and a build for each new 6.12.y) | set up; see [docs/procedure.md](docs/procedure.md) section G (PLAN.md P8) |
| First boot on the NAS | not yet (PLAN.md P2) |
| Serial/TFTP recovery | documented, untested (PLAN.md P5) |

## Requirements

- NAS: Debian trixie, resized flash (Kernel 3 MiB, RootFS1 12 MiB), bookworm
  `linux-image-6.1.0-*-marvell` and `flash-kernel` installed and **held**, root SSH with a key.
  [docs/debian-upgrade.md](docs/debian-upgrade.md) gets a NAS there from Debian 10 buster.
- Build host: Debian/Ubuntu (amd64 or arm64) with `make deps`, or podman/docker for
  `make container-build`. About 3 GB of disk per kernel tree.
- Strongly recommended: a 3.3 V USB-TTL serial adapter for the NAS console.

## Layout

```
config/       nas.env(.example), base/ (NAS config), fragments/, required.list
scripts/      build-side and NAS-side drivers (see ARCHITECTURE.md §3)
nas/          scripts that run on the NAS + kernel hooks installed into /etc/kernel/
patches/      common/ and <series>/ patches applied by `make source`
tests/        offline tests (`make test`), fixtures
docs/         procedure, Debian upgrade, recovery, size budget, NAS facts, kernel history
container/    Debian trixie build container
.github/      CI workflows (checks, packages, releases, daily update check)
```

## License

GPL-2.0-only. See [LICENSE](LICENSE) for the full text of the GNU General Public License,
version 2.
