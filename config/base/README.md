# config/base

`make nas-state` copies the known-good Debian kernel config from the NAS here as
`config-<release>` (e.g. `config-6.1.0-44-marvell`). With `BASE_CONFIG=nas` (the default),
`make config` starts from that file. Commit it; never edit it by hand: put changes in
`config/fragments/`.

## Current base

`config-6.1.0-50-marvell`: the config of the NAS's running, held, known-good kernel
(`nas-state/known-good-kernel.txt`), unchanged. It is `boot/config-6.1.0-50-marvell` from
Debian's package, the file that package installs as `/boot/config-6.1.0-50-marvell` on the NAS:

| | |
|---|---|
| Package | `linux-image-6.1.0-50-marvell` 6.1.176-1, armel (Debian bookworm, main) |
| URL | https://deb.debian.org/debian/pool/main/l/linux/linux-image-6.1.0-50-marvell_6.1.176-1_armel.deb |
| SHA256 of the .deb | `262211ec3b50ef2b2600c8f6496dd1c63146ff38b58bb77e92a5e5bed2207de2` (matches bookworm's `Packages` index) |

To check it: download the .deb, `dpkg-deb -x <deb> x`, `cmp x/boot/config-6.1.0-50-marvell config/base/config-6.1.0-50-marvell`.
