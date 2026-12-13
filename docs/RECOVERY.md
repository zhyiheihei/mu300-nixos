# Recovering the device

Everything here was done once on this board and worked; nothing is a guess.
Read the whole page before starting: the first section says what state the
device is in and what not to touch.

## What not to touch

The cellular modem keeps its calibration in `prodnv`, `miscdata`,
`nr_fixnv1/2_a/b`, `nr_runtimenv1/2`, `nr_deltanv_a/b`, `nr_phy_a/b`,
`nr_modem_a/b`, `persist`, `ztecfg`, `ztepersist`, `calinv`, `isedata`,
`trustos_a/b`, `sml_a/b`, `uboot_a/b`, `pm_sys_a/b`, `ch_sys_a/b`,
`teecfg_a/b`, `boot_a`, `super`, `metadata`. A SIM can be bound to the modem's
identity; writing any of these can end it. Every image and script below writes
only `boot_b`, `misc`, the unpartitioned area after `userdata`, or `userdata`
itself.

## What the device looks like in each state

| USB ID | product string | meaning |
| --- | --- | --- |
| `0525:a4a1` | MU300 Linux USB Ethernet | the Linux system is running (gadget bound) |
| `1782:4d00`, `bcdDevice ff.ff` | `iWHALE2` | BROM, download mode: the only mode `spd_dump` can talk to |
| `1782:4d00` | `Sprd Gadget Serial` | U-Boot stuck: unplug, short again |
| `1782:4021` | Unisoc Phone, one interface ending in `MIDI function` | Android recovery; no AT, no BSL, nothing answers |
| `19d2:1353` | — | Android running |

`1782:4021` answers nothing: every class and vendor control request is
STALLed, and bulk writes on either interface (BSL hello, the kick packets,
plain `AT`, `AT+SPREF="AUTODLOADER"`, the same framed as USB MIDI) read back
zero bytes.

## Entering download mode: the test point

Short the 1.8 V test point from the photo
(`~/worktrees/mu300-nixos/docs/zte_f50_1v8_testpoint.png`, also in
`/mnt/share/backups/f50/assets/`) **to the pad the line in that photo leads
to** - the circle at the top-left corner of the middle copper shield, next to
the `M3WB` silkscreen. Shorting it to the shield's right-hand edge (ground)
does **not** work: the device boots normally.

1. Device unplugged (it has no battery, no power key: unplugging is power off).
2. Tweezers on the two pads, held.
3. USB-C into a **direct port on the host**, never through a hub - a Realtek
   hub two levels deep made `spd_dump` fail at `check baud` with
   `LIBUSB_ERROR_TIMEOUT`.
4. When `lsusb` shows `1782:4d00` with product `iWHALE2`, release the tweezers.

## The BROM session

BROM speaks BSL, not the diag protocol, so **no `--kickto`**: with it the
kick packet is sent and nothing answers.

```sh
cd ~/f50-work/bin
sudo <spd_dump> --wait 300 --verbose 1 \
  loadexec custom_exec_no_verify_65012f48.bin \
  fdl      fdl1-dl.bin 0x65000800 \
  fdl      fdl2-dl.bin 0xb4fffe00 \
  exec  timeout 5000 \
  partition_list /tmp/gpt.xml
```

`partition_list` writes `pgpt.bin` into the current directory - run it outside
`~/f50-work/bin`, or the stock copy there is overwritten.

## What to write, and in what order

1. **The boot image** (`boot_b`): `boot_b.img` built with the project's
   `boot/build-boot-image.py --append-ramdisk ramdisk-generic.lz4`, from the
   running system's own copy - the initramfs embeds the gadget setup and the
   root offset, so it is not reproducible offline. Write it as three pieces:
   the body at offset 0, the vbmeta blob at the offset in its footer, the
   footer at the last 64 bytes of the 64 MiB partition. Read each back and
   compare the sha256.
2. **The slot block**: 32 bytes at `misc` offset 2048, an AOSP
   `bootloader_control` (`BCAB` magic, 4 slot entries, CRC-32 of the first 28
   bytes). Writing slot b with `successful=1` makes LK boot it and never count
   it down, so it never falls back. `wof misc 2048 <block>` reads the
   partition, patches those bytes and writes it back.
3. **The BCB**: `misc` offset 0, the 32-byte `command` field. Android's
   recovery is entered because it holds `boot-recovery`; a normal Linux boot
   leaves it empty. Clearing it is `dd if=/dev/zero of=<misc> bs=1 count=32
   conv=notrunc` from any running system. Back up the 2048-byte
   `bootloader_message` first.

## Where the system lives

The initramfs looks for the SD card first (ext4, label `mu300sd`), then for an
ext4 in the unpartitioned tail of the eMMC, at the offset it computes itself
(`/run/mu300-root-dev`). Both want `<fs>/.mu300/boot-os` naming a directory in
`<fs>`, and that directory must contain an executable `sbin/init`.

`.mu300/boot-lock` makes a failed boot stay on Linux instead of restoring
Android's slot.

The eMMC region starts at 17536 MiB and is 12 GiB; it held a 8 GiB ext4
labelled `mu300root` whose system directories were `nixos`, `nixos2`,
`nixos3`. The remaining 4 GiB are the project's old 4 GiB area.

## Restoring Android

`userdata` was shrunk from 19.26 GiB to 11.27 GiB to make room for that region,
so the f2fs inside it no longer fits its partition and Android cannot mount
`/data` (it then boots to recovery with `--reason=init_user0_failed`). Two ways
back:

* Restore the original partition table: `gpt.head`/`gpt.tail` in
  `~/.cache/ai-agent/f50/` are the table before the resize, and the same table
  is in `~/f50-work/backup_2026-10-21_21-38-22/`. Then `userdata` and its
  filesystem agree again.
* Or rebuild `/data` with a factory reset (`make_f2fs` over `userdata`): Android
  then boots to first-run setup, and every file in `/data` - including Magisk's
  `su` - is gone.

## Artifacts on the host

| path | what |
| --- | --- |
| `~/f50-work/backup_2026-10-21_21-38-22/` | full dump of the 20 modem/NV partitions plus the stock images |
| `/mnt/share/backups/f50/2026-12-13/nvdump` | today's dump of the same 20 partitions, sha256 compared both ways |
| `~/.cache/ai-agent/f50/gpt.head`, `gpt.tail` | the partition table, and its backup copy |
| `~/.cache/ai-agent/f50/img/boot_b.body`, `.vbmeta`, `.footer` | the 7.3 boot image, as written |
| `~/.cache/ai-agent/f50/img/misc-bc-linux-locked.bin` | the slot block |
| `~/.cache/ai-agent/f50/srv/boot_b.img`, `misc.head`, `boot_a.head` | what the device held before any of this |
| `~/.cache/ai-agent/spd/w/` | `spd_dump` built for Linux, plus the patched builds |
