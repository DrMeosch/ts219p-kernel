# Patches

`scripts/fetch-source.sh` applies, in file-name order:

1. `patches/common/*.patch`: for every kernel series
2. `patches/<KERNEL_SERIES>/*.patch`: e.g. `patches/6.12/`

Rules:
- Name: `NNNN-short-description.patch` (git format-patch style). Apply with `git apply`.
- Header must say **why**, where it came from (upstream commit / mailing-list link) and when it
  can be dropped (e.g. "drop once 6.12.130 includes commit abc123").
- A patch that no longer applies stops `make source`. Drop it if the fix is upstream; otherwise rebase it.
- Bump `DEB_REVISION` in `config/nas.env` when you rebuild the same tag with a new patch set.
