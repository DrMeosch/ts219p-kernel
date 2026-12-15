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
   git add config/base nas-state/known-good-kernel.txt nas-state/lsmod.txt && git commit -m "config: base from NAS"
   ```
5. **NAS**: make sure the known-good kernel and flash-kernel are held:
   ```bash
   apt-mark showhold      # linux-image-marvell, linux-image-6.1.0-xx-marvell, flash-kernel
   ```
6. Install the DTB hook on the NAS (a safety net; flash-kernel 3.107 finds DTBs in subdirectories too, PLAN.md P3):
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

- New 6.12.y releases appear about weekly. The daily update check on GitHub (section G) opens
  an issue for each one. Security-relevant ones: watch the Debian trixie kernel security
  advisories (DSA for `linux`); they name the 6.12.y version with the fix.
- Rebuild after any change in `config/` or `patches/` (bump `DEB_REVISION` for the same tag).

## F. CI builds and releases (GitHub Actions)

`.github/workflows/ci.yml` runs on every pull request, every push to `main`, on demand
(`workflow_dispatch`) and on release tags. Its build job is the reusable
`.github/workflows/build.yml`, which the update check (section G) uses as well:

| Job | What | Fails when |
|---|---|---|
| `make check` | shellcheck + offline tests | any lint or test failure |
| Kernel packages | `make container-build` with docker on the runner, then `scripts/ci.sh collect` | config check, compile, module check (NAS base only; needs `nas-state/lsmod.txt`) or **flash size check** fails; a package, `SHA256SUMS`, `uImage-check.txt` or `build-info.txt` is missing; checksums don't verify; `linux-libc-dev` would be shipped |
| GitHub Release | tag runs only: attach the packages to the release for the tag | the packages don't match the tag |

- **Base config**: CI builds from the NAS's config (`BASE_CONFIG=nas`) as soon as
  `config/base/config-<known-good>`, `nas-state/known-good-kernel.txt` and `nas-state/lsmod.txt` are committed
  (step A.4), and from `mvebu_v5_defconfig` (`BASE_CONFIG=defconfig`) until then.
  `build-info.txt` and the job summary say which one was used.
- **Kernel version**: untagged runs build `KERNEL_TAG` from `config/nas.env.example` (empty =
  newest `v6.12.N`) with its `DEB_REVISION`.
- **Artifact**: one per run, named after the kernel release (e.g. `6.12.122-kirkwood`):
  `linux-image-*.deb`, `linux-headers-*.deb`, `SHA256SUMS`, `uImage-check.txt`,
  `build-info.txt` and the kernel config. The job summary shows the uImage size and the free
  bytes; on failure the build logs are kept as the `build-logs` artifact.

Use a CI build on the NAS the same way as a local one (the deploy steps in B still apply):
```bash
gh run download <run-id> -n 6.12.N-kirkwood -D out/6.12.N-kirkwood
(cd out/6.12.N-kirkwood && sha256sum -c SHA256SUMS)
make deploy RELEASE=6.12.N-kirkwood
```

### Release

A tag `v<kernel version>-<DEB_REVISION>` (digits only after the dash, e.g. `v6.12.122-1`) builds
exactly that kernel tag and revision, whatever `KERNEL_TAG` and `DEB_REVISION` say, and attaches
the same files to a GitHub Release for the tag. A `v*` tag in any other form fails the build.
Pushing a tag is the human release action:

1. Start from `main` with green CI and the config you want released. To re-release the same
   kernel version with other config or patches, use the next revision in the tag.
2. Tag and push:
   ```bash
   git tag -a v6.12.N-R -m "6.12.N-kirkwood, revision R"
   git push origin v6.12.N-R
   ```
3. Wait for the workflow run of the tag; the release appears when all three jobs are green.
   Re-running the workflow replaces the release's files and notes.
4. Install from the release:
   ```bash
   gh release download v6.12.N-R -D out/6.12.N-kirkwood
   (cd out/6.12.N-kirkwood && sha256sum -c SHA256SUMS)
   make deploy RELEASE=6.12.N-kirkwood
   ```

## G. Update detection (GitHub Actions)

`.github/workflows/update-check.yml` runs daily (04:37 UTC) and on demand. It never creates a
tag, a release or a push and never touches the NAS; releasing (section F) and installing
(section B) stay manual.

1. **Check**: `scripts/ci.sh update-check` compares the newest upstream `v6.12.N` tag
   (`scripts/check-updates.sh --against <version>`, the same lookup as `make check-updates`)
   with the newest kernel of the same series (`KERNEL_SERIES`) among this repository's GitHub
   Releases (tags `v<version>-<revision>`; drafts and other series don't count). No release yet counts as "update available".
2. **Issue**: when upstream is newer, it opens the issue **"Kernel v6.12.N is available"** with
   the next steps: the tag commands of section F (Release) and the install commands of
   sections B and F. While an issue in any state has exactly that title, later runs leave it alone, so
   the daily runs never duplicate it. Closing an update issue, with or without a release, skips
   that version; reopening it does not trigger a build by itself. Open update issues for older
   versions are closed with a pointer to the new one (a failed close is only a warning). Close
   the issue yourself once the kernel runs on the NAS.
3. **Build**: only the run that opens the issue builds the packages for that tag, with the CI
   build (`build.yml`; the tag with `DEB_REVISION` from `config/nas.env.example`), and comments
   on the issue: build result, uImage size, free bytes against the flash partition, module
   check and the run URL (a failed build comments too). The packages are the run's artifact;
   the release still comes from the tag. "Re-run failed jobs" in that run rebuilds the same
   commit, so it only helps for transient failures (runner or network); a fix pushed to `main`
   is checked by the push build of `ci.yml`.

Manual runs (Actions → Kernel update check → Run workflow, or `gh workflow run update-check.yml`):
- `dry_run`: prints the decision and the issue it would open, in the log and the job summary;
  opens, closes, comments and builds nothing.
- `pretend_released` (dry run only): treat this kernel version as the newest release, e.g.
  `-f dry_run=true -f pretend_released=6.12.100`, to see the issue a newer release would open.
- The same check from a shell with `gh` logged in: `scripts/ci.sh update-check --dry-run`
  (optionally `--pretend-released 6.12.100`).

**The schedule must not stop silently.** GitHub disables the scheduled workflows of a public
repository after 60 days without repository activity, and a disabled workflow does not run at
all. Every scheduled run therefore re-enables its own workflow through the Actions API (job
"Keep the schedule enabled", `scripts/ci.sh keepalive`, token permission `actions: write`), so
the 60 days never run out while it runs daily. If it is disabled anyway (by hand, or because
runs stopped for another reason), Actions shows "This scheduled workflow is disabled"; then:
```bash
gh workflow enable update-check.yml     # or: Actions -> Kernel update check -> Enable workflow
gh workflow run update-check.yml        # check right away
```
