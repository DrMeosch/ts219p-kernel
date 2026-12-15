# Changelog

## 2026-12-15: initial version
- Build pipeline for 6.12.y LTS (`fetch-source`, `configure`, `build`) with flash size check,
  required-option check, fragment drift check and module comparison against the NAS.
- NAS side: read-only state collection, preflight, DTB hook, deploy with flash-log
  verification, verify, rollback, prune, TFTP recovery images.
- Config: fragments 00–40, defconfig profile (35) trimmed to fit 3 MiB, optional 90-trim.
- Offline tests and shellcheck (`make check`).
- Docs: AGENTS.md, ARCHITECTURE.md, PLAN.md, procedure, recovery, size budget, NAS facts.
