# Recovery

Pick the first row that applies.

| Situation | What to do |
|---|---|
| `make deploy` reported FLASH-CHECK failure, NAS **not rebooted** | `make rollback` (flashes the known-good kernel), then reboot |
| New kernel booted, `make verify` shows FAIL, but `/dev/mtd1` exists | `make rollback`, reboot, `make verify RELEASE=<known-good>` |
| New kernel booted but has no `/dev/mtd1`/`/dev/mtd2` | Linux can't write flash: use the serial + TFTP procedure below, then `make rollback` |
| NAS doesn't come back after reboot | Serial console first, to see where it stops; then serial + TFTP |
| U-Boot itself broken (no output on serial) | QNAP recovery mode / JTAG, outside this repo: see cyrius.com links below |

## Prepare before you need it

1. **USB-TTL serial adapter (3.3 V!)** connected to the TS-219P+'s internal serial header,
   115200 8N1. Pinout and photos: https://www.cyrius.com/debian/kirkwood/qnap/ts-219/serial/
2. **Recovery images** of the known-good kernel: `make recovery` → `recovery/<kernel>/`
   (`uImage`, `initrd.img`, `README.txt` with the exact U-Boot commands). Re-run after the
   known-good kernel changes. Keep a copy off the build host.
3. A **TFTP server** on the LAN (e.g. `dnsmasq --enable-tftp --tftp-root=/srv/tftp`) with those two files.
4. Your **MTD backups** from before the resize (kept off the NAS as well). They are only
   useful with the *old* layout; don't `flashcp` them onto the resized layout.

## Serial + TFTP boot of the known-good kernel

> Status: the commands follow from the known U-Boot environment and flash-kernel's image
> format, but have **not yet been tested on this NAS** (PLAN.md P5). Test them once while
> everything works, so you know they do before you need them.

1. Open the console: `picocom -b 115200 /dev/ttyUSB0` (or `screen /dev/ttyUSB0 115200`).
2. Power on and press a key when U-Boot counts down.
3. Enter the commands from `recovery/<kernel>/README.txt`. In short:
   ```
   setenv ipaddr <nas-ip>; setenv serverip <tftp-server-ip>
   tftpboot 0x800000 uImage
   tftpboot 0xb00000 initrd.img
   setenv bootargs console=ttyS0,115200 root=/dev/ram initrd=0xb00000,<initrd size in hex> ramdisk=34816 <both mtdparts= strings from docs/nas-facts.md>
   bootm 0x800000
   ```
   **Never run `saveenv`.** These settings must only live for this one boot.
4. Once Debian is up on the known-good kernel: `make rollback` writes it back to flash, then reboot.

## Last resort

- Debian on QNAP recovery notes: https://www.cyrius.com/debian/kirkwood/qnap/ts-219/recovery/
- qnap_mtd_resize recovery: https://github.com/amouiche/qnap_mtd_resize_for_bullseye/blob/master/Recovery.md
