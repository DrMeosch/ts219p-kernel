# config/base

`make nas-state` copies the known-good Debian kernel config from the NAS here as
`config-<release>` (e.g. `config-6.1.0-44-marvell`). With `BASE_CONFIG=nas` (the default),
`make config` starts from that file. Commit it; never edit it by hand: put changes in
`config/fragments/`.
