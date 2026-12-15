# Kernel history of the NAS

Newest first. Add a row for every kernel flashed. Sizes come from the flash-kernel output
("using N/limit bytes"). Detailed logs are in `logs/` and `logs/deployments.tsv`.

| Date | Kernel | Source | uImage bytes | initramfs bytes | Result |
|---|---|---|---|---|---|
| 2026-12-14 | 6.1.0-xx-marvell | Debian bookworm (upgrade in progress) | | | to be filled in |
| 2026-12-14 | 5.10.0-32-marvell | Debian bullseye | | | booted, verified |
| 2026-12-14 | 4.19.0-21-marvell | Debian buster, first flash after resize | 2,067,802 | 5,957,616 | booted, verified |
