# nas-state

Written by `make nas-state` (read-only snapshot of the NAS):
- `state.txt`: latest snapshot, plus `state-<timestamp>.txt` history. Both are git-ignored: they
  contain the NAS hostname, mounts, disks and package versions
- `lsmod.txt`: modules loaded on the NAS; `make build` checks they all exist in a new kernel
- `known-good-kernel.txt`: the Debian kernel kept as the fallback
