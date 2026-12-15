# Procedure: kernel updates for the TS-219P+

Copy-and-paste runbook. Commands run on the **build host** unless marked **NAS**.

## A. One-time setup

Prerequisite: the NAS is on Debian trixie with the bookworm `6.1.0-*-marvell` kernel and
`flash-kernel` held ([debian-upgrade.md](debian-upgrade.md), Phase 5).

1. Build host dependencies (Debian/Ubuntu), or use the container (step 1b):
   ```bash
   make deps
   ```
   1b. Container alternative (podman or docker, local or remote engine): `make container-build` runs source + config + build
       (`make container-build TAG=v6.12.N` pins the release; exported settings such as
       `EXTRA_FRAGMENTS` are passed into the container). With a remote engine (its endpoint, from `DOCKER_HOST`, a docker context, `CONTAINER_HOST` or a podman connection, is not a
       local `unix://` socket) the repo is copied into a volume and `out/`, `logs/` and `build/configs/` are copied back.
2. Settings:
   ```bash
   cp config/nas.env.example config/nas.env
   $EDITOR config/nas.env        # NAS_HOST, NAS_SSH_OPTS
   ```
3. Passwordless SSH to root on the NAS (scripts use `BatchMode=yes`):
   ```bash
   ssh-copy-id root@<nas>        # or put your key into /root/.ssh/authorized_keys
   ssh root@<nas> true && echo ok
   ```
4. Snapshot the NAS and fetch the known-good config:
   ```bash
   make nas-state
   cat nas-state/known-good-kernel.txt     # e.g. 6.1.0-44-marvell
   ls config/base/
   git add config/base nas-state/known-good-kernel.txt && git commit -m "config: base from NAS"
   ```
5. **NAS**: make sure the known-good kernel and flash-kernel are held:
   ```bash
   apt-mark showhold      # linux-image-marvell, linux-image-6.1.0-xx-marvell, flash-kernel
   ```
6. Install the DTB hook on the NAS (needed for Linux ≥ 6.5 packages):
   ```bash
   make install-hooks
   ```
7. Recovery preparation (docs/recovery.md): serial adapter, then
   ```bash
   make recovery
   ```
8. Offline checks: `make check`.

## B. Every update

1. Build:
   ```bash
   make source            # newest v6.12.N; pin with: make source TAG=v6.12.N
   make config            # must end with "OK: N required options satisfied"
   make build             # must print "OK: fits" and "OK: all N modules ..."
   cat out/*/uImage-check.txt
   ```
2. Install and flash (asks for confirmation; takes several minutes; **don't interrupt**):
   ```bash
   make deploy
   ```
   The script runs the NAS preflight, installs the package, and checks flash-kernel's output.
   If it says **DO NOT REBOOT**, run the rollback it offers.
3. Reboot and check:
   ```bash
   ssh root@<nas> reboot
   scripts/verify.sh --wait
   ```
   (`make deploy-reboot` does steps 2 and 3 with confirmations.)
4. Record it: add a row to `docs/kernel-history.md`; commit.
5. Occasionally: `make prune` (keeps the 2 newest custom kernels, the running one and the known-good one).

## C. Rollback

```bash
make rollback                         # known-good Debian kernel
make rollback RELEASE=6.12.121-kirkwood   # or a previous custom kernel that is still installed
ssh root@<nas> reboot
scripts/verify.sh --wait <that-release>
```

## D. When `make build` says TOO BIG

See [size-budget.md](size-budget.md). Quick path:
```bash
make size-report
EXTRA_FRAGMENTS="90-trim" make config build
```

## E. How often

- New 6.12.y releases appear about weekly. Security-relevant ones: watch the Debian trixie
  kernel security advisories (DSA for `linux`); they name the 6.12.y version with the fix.
- Rebuild after any change in `config/` or `patches/` (bump `DEB_REVISION` for the same tag).
