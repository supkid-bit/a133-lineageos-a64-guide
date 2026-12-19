# Unbrick + Modernize an Allwinner A133 Tablet: FEL Recovery + LineageOS 20 (a64) GSI

[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)
![SoC: Allwinner A133 / sun50iw10](https://img.shields.io/badge/SoC-Allwinner%20A133%20%C2%B7%20sun50iw10-blue)
![ROM: LineageOS 20 / Android 13](https://img.shields.io/badge/ROM-LineageOS%2020%20%C2%B7%20Android%2013-orange)
![ABI: arm32_binder64 / a64](https://img.shields.io/badge/ABI-arm32__binder64%20%C2%B7%20a64-lightgrey)

A field-tested guide for taking a bricked/bootlooping **Allwinner A133** (`sun50iw10p1`)
Android 10 (Go edition) tablet and turning it into a patched, de-Googled **LineageOS 20
(Android 13)** tablet with **working microG** — using only open tooling, no vendor flash
utility, and a fully reversible pipeline.

Written up from a real recovery of a **Winsing WSTB10M**, but the method applies to most
A133 (`sun50iw10`) tablets — the chip is sold under many budget brands, so match on the
**chipset, not the brand name**.

## Does this apply to my tablet?

Yes, if any of these match:

- Chipset reported as **Allwinner A133**, **sun50iw10**, or **sun50iw10p1** (FEL SoC ID `0x1855`)
- Ships with **Android 10 (Go edition)**, 32-bit userspace
- **Stuck in a bootloop at the charging / boot animation**, or you just want off stock Android 10
- Wi-Fi/BT chip is an Allwinner **XR829** or **AW859A**

## Contents

- [Read this first](#read-this-first) — warnings
- [What this gets you](#what-this-gets-you)
- [Why A13, and the GSI variant choices](#why-a13-and-the-gsi-variant-choices)
- [Tools you'll need](#tools-youll-need)
- [Scripts in this repo](#scripts-in-this-repo)
- [Phase 0 — Full backup via FEL + UMS](#phase-0--full-backup-via-fel--u-boot-ums)
- [Phase 1 — Unlock the bootloader](#phase-1--unlock-the-bootloader)
- [Phase 2 — Disable AVB / vbmeta](#phase-2--disable-avb--vbmeta-verification)
- [Phase 3 — Get the GSI](#phase-3--get-the-gsi)
- [Phase 4 — Prepare the system image](#phase-4--prepare-the-system-image-grow-un-share-inject-shrink)
- [Phase 5 — Rebuild the super partition](#phase-5--rebuild-the-super-partition)
- [Phase 6 — Flash and wipe](#phase-6--flash-and-wipe)
- [Partition map reference](#partition-map-reference-winsing-wstb10m-a133--yours-may-differ)
- [Gotchas learned the hard way](#gotchas-learned-the-hard-way)
- [Credits](#credits)

---

## Read this first

- ⚠️ **This can brick your device if you deviate.** You do it at your own risk.
- **Make the full backup in Phase 0 before anything else.** It is your only way back.
- **Do NOT re-lock the bootloader after disabling vbmeta.** A locked bootloader + disabled
  verification = hard brick. Leave it unlocked (orange state).
- Values like partition sizes, the `super` geometry, and the stock-image hash are
  **device-specific**. Read *your* device's values with the tools shown; don't copy mine blind.
- The `private`/KEYS partition holds per-device secrets. **Never overwrite it.**

---

## What this gets you

- A byte-perfect stock backup you can restore at any time.
- LineageOS 20 (Android 13) running as a GSI, with **built-in microG signature spoofing**
  (LineageOS has shipped this since 2024-02-26, locked to microg.org-signed apps), so Play-
  dependent apps work **without** GApps or Magisk.
- A current-ish security patch level on the system/framework side (far newer than stock A10).

## Why A13, and the GSI variant choices

This is the part most guides get wrong, so spend a minute here:

- **ABI = `a64` (arm32_binder64).** The A133 runs a 32-bit userspace with a 64-bit binder.
  You need the GSI variant commonly labeled **`a64`** (phh naming) — *not* `arm64`, *not*
  `x86_64`. Google's official AOSP GSIs no longer publish a 32-bit-binder target at all, so
  your source will be a community maintainer (Andy Yan's SourceForge is the most current for
  LineageOS `a64`; /e/OS also builds `a64`).
- **A/B-style, system-as-root (`b` in the naming).** Boots on this device.
- **Full, NOT vndklite.** The stock vendor is Android 10 and relies on bundled VNDK compat
  apexes (v28–v32). The vndklite (writable-system) variant strips those and won't satisfy the
  A10 vendor. Use the **full** build and inject via `debugfs` (Phase 4) instead.
- **Android 13 is the ceiling.** The vendor partition is Android 10. A13-on-A10 is a
  3-generation Treble stretch that works. A14-on-A10 is 4 generations — past the supported
  window, with real risk of broken camera/Wi-Fi/sensors/USB-OTG HALs and little security
  upside (the system patches that matter still land on A13 via LineageOS backports). Stay on
  A13 unless you can source a newer A133 **vendor+kernel+dtbo** to port.

---

## Tools you'll need

On a Linux host:

- [`sunxi-tools`](https://github.com/linux-sunxi/sunxi-tools) (for `sunxi-fel`)
- A mainline **U-Boot** for the A133 with ATF, built as a **UMS (USB mass storage) loader**
- `lpmake` / `lpdump` / `lpunpack` (from `android-tools` / AOSP `make_f2fs`+`lptools`)
- `e2fsprogs` (`e2fsck`, `resize2fs`, `debugfs`, `dumpe2fs`) — note: on some distros these
  live in `/usr/sbin`/`/sbin`, so `export PATH=$PATH:/usr/sbin:/sbin`
- `android-sdk-libsparse-utils` (`simg2img`/`img2simg`), `file`, `attr`
- `gunzip`, `dd`

> **Heads-up for hardened/immutable hosts (secureblue, Fedora Atomic, etc.):** loop-mounting
> ext4 images is often blocked, and root actions may need interactive polkit auth. This guide
> uses **`debugfs`** for all image injection specifically so you never need to loop-mount.

---

## Scripts in this repo

Convenience wrappers for the steps below. **Review before running** — paths and sizes are
examples; set them for your own device.

- [`scripts/build_lineage_tuned.sh`](scripts/build_lineage_tuned.sh) — the real, tested build:
  pristine LineageOS 20 a64 → un-share → inject tuned `build.prop` + boot animation → shrink to fit.
- [`scripts/make-super.sh`](scripts/make-super.sh) — pack the tuned system + stock vendor into a
  new dynamic `super` with `lpmake`.
- [`scripts/flash.sh`](scripts/flash.sh) — flash `super` over the UMS gadget (optional clean-wipe).
- [`scripts/bootanim-loop-until-boot.sh`](scripts/bootanim-loop-until-boot.sh) — set a custom boot
  animation to loop until boot completes.
- [`scripts/build_tuned_system.sh`](scripts/build_tuned_system.sh) +
  [`scripts/drop_lowram.sh`](scripts/drop_lowram.sh) — the earlier **TrebleDroid** path, kept for
  reference (note the `low_ram` warning inside — it broke the launcher on this 2GB device).

---

## Phase 0 — Full backup via FEL + U-Boot UMS

The A133's BROM FEL mode lets you run a U-Boot payload from RAM without touching eMMC.

1. Put the device in **FEL mode** (power off; hold the FEL key combo for your board, or short
   the FEL test point; plug in USB). Confirm:

   ```
   sunxi-fel ver
   # expect: AWUSBFEX soc=00001855(A133) ...
   ```

2. Load a **write-enabled UMS loader** (a U-Boot whose `bootcmd` is `ums 0 mmc 1`). This
   exposes the raw eMMC to your host as a block device (e.g. `/dev/sda`):

   ```
   sunxi-fel -p uboot loader-rw.bin
   ```

   The device should now enumerate as USB mass storage. Verify with `lsblk` — you'll see the
   eMMC and its partitions (`sda1`..`sdaN`).

3. **Dump the whole system area** (everything up to, but not including, userdata, so the
   backup stays a sane size). Then record its hash:

   ```
   sudo dd if=/dev/sda of=emmc-system-area.img bs=4M status=progress
   sha256sum emmc-system-area.img      # write this down — it's your restore checksum
   ```

   Restoring later is the same `dd` the other direction. Verify byte-for-byte after any
   restore.

---

## Phase 1 — Unlock the bootloader

Boot to fastboot (or `fastboot reboot bootloader` from adb), then:

```
fastboot oem unlock
```

On the A133 this returns `OKAY` quickly; confirm the device shows the **orange "can't be
checked for corruption"** state on next boot. (Many A133 bootloaders report `getvar unlocked`
as "not supported" — the orange banner is your real confirmation.)

---

## Phase 2 — Disable AVB / vbmeta verification

GSIs aren't signed with your device's keys, so you must disable verified boot. Pull your
`vbmeta` partition image, flip the AVB flags to `3` (disable verification + disable
verification error), and write it back.

The AVB flags live at a fixed offset in the vbmeta header. For the standard AVB footer, the
`flags` field is a big-endian `uint32` at **offset 120 (0x78)**:

```
# read current flags
xxd -s 120 -l 4 vbmeta.img

# set flags = 0x00000003
printf '\x00\x00\x00\x03' | dd of=vbmeta.img bs=1 seek=120 count=4 conv=notrunc
```

Flash the patched `vbmeta` back to its partition (see the partition map below). This persists
across GSI reflashes, so you only do it once.

---

## Phase 3 — Get the GSI

Download the **`a64`**, **full (non-vndklite)**, A/B LineageOS 20 image. From Andy Yan's
SourceForge `lineage-20-td` folder, that's the file named like:

```
lineage-20.0-<date>-UNOFFICIAL-a64_bvN.img.gz
```

(`a64` = arm32_binder64, `b` = A/B system-as-root, `vN` = vanilla/no-GApps. The vanilla build
is correct — microG spoofing is built in.)

```
gunzip -k lineage-20-a64.img.gz     # -> lineage-20-a64.img  (raw ext4)
```

---

## Phase 4 — Prepare the system image (grow, un-share, inject, shrink)

GSI ext4 images ship **deduplicated and read-only** (the `shared_blocks` feature). You can't
edit them in place and you can't `resize2fs -M` them while shared. The sequence that works on
a locked-down host (no loop mount) is:

```bash
set -e
export PATH=$PATH:/usr/sbin:/sbin

SRC=lineage-20-a64.img            # pristine extracted image
OUT=system_lineage.img
cp "$SRC" "$OUT"

# 1) grow the file first (shared_blocks blocks SHRINK, not grow)
truncate -s 2000M "$OUT"
resize2fs "$OUT"

# 2) un-share (de-duplicate) so blocks become writable
e2fsck -fy -E unshare_blocks "$OUT" || true

# 3) inject edits with debugfs (no loop mount needed)
#    SELinux context for system files is: u:object_r:system_file:s0\000  (26 bytes incl NUL)
printf 'u:object_r:system_file:s0\0' > /tmp/sys_ctx

# example: replace build.prop (mode 0600, system_file context)
debugfs -w -R "rm /system/build.prop" "$OUT"
debugfs -w -R "write /tmp/build.prop /system/build.prop" "$OUT"
debugfs -w -R "sif /system/build.prop mode 0100600" "$OUT"
debugfs -w -R "ea_set -f /tmp/sys_ctx /system/build.prop security.selinux" "$OUT"

# example: swap the boot animation (mode 0644)
debugfs -w -R "rm /system/product/media/bootanimation-dark.zip" "$OUT" || true
debugfs -w -R "rm /system/product/media/bootanimation.zip" "$OUT" || true
debugfs -w -R "write /tmp/bootanimation.zip /system/product/media/bootanimation.zip" "$OUT"
debugfs -w -R "sif /system/product/media/bootanimation.zip mode 0100644" "$OUT"
debugfs -w -R "ea_set -f /tmp/sys_ctx /system/product/media/bootanimation.zip security.selinux" "$OUT"

# 4) shrink to fit and verify
resize2fs -M "$OUT"
e2fsck -fy "$OUT"
```

**For low-RAM tablets (2GB):** don't set `ro.config.low_ram=true` (it cripples the launcher
and breaks some Settings screens). Instead append sane Dalvik heap props to `build.prop`
before injecting, e.g.:

```
dalvik.vm.heapstartsize=8m
dalvik.vm.heapgrowthlimit=96m
dalvik.vm.heapsize=256m
dalvik.vm.heaptargetutilization=0.75
dalvik.vm.heapminfree=512k
dalvik.vm.heapmaxfree=8m
```

---

## Phase 5 — Rebuild the `super` partition

A133 uses dynamic partitions. Read your geometry first:

```
lpdump /path/to/stock_super.img      # note: device size, group size, metadata-size, slots
```

Then build a new `super` containing your tuned system + the **stock vendor** (keep the A10
vendor — it matches your hardware):

```
lpmake \
  --metadata-size 65536 --metadata-slots 2 \
  --device super:2147483648 \
  --group sb:2139095040 \
  --partition system:readonly:<system_size>:sb --image system=system_lineage.img \
  --partition vendor:readonly:<vendor_size>:sb --image vendor=vendor.img \
  --output super_tuned.img
```

(`<system_size>` = exact byte size of `system_lineage.img`; `<vendor_size>` = exact byte size
of your extracted stock `vendor.img`. The geometry numbers above are an example from one A133
board — use *yours* from `lpdump`.)

---

## Phase 6 — Flash and wipe

Back into FEL + UMS loader (as in Phase 0), then:

```
sudo dd if=super_tuned.img of=/dev/sdaX bs=4M status=progress conv=fsync   # sdaX = super

# wipe misc, metadata, and userdata so first boot is clean
sudo dd if=/dev/zero of=/dev/sda<misc>     bs=512 count=16
sudo dd if=/dev/zero of=/dev/sda<metadata> bs=512 count=16
sudo dd if=/dev/zero of=/dev/sda<udisk>    bs=4M  count=64
```

Unplug, power off fully, boot. First boot rebuilds the ART cache and can take several minutes.

> **Tip:** a system-only change (new `build.prop`, new boot animation) only needs the `super`
> re-flash — skip the misc/metadata/userdata wipe and your apps and settings survive.

---

## Partition map reference (Winsing WSTB10M, A133 — yours may differ)

Read your own with `lpdump` and by inspecting the GPT; this is a reference for a typical A133
layout:

| Node   | Partition      | Notes |
|--------|----------------|-------|
| sda1   | bootloader     | |
| sda2   | env            | |
| sda3   | boot           | |
| sda4   | super (2 GB)   | system + vendor (dynamic) |
| sda5   | misc           | wipe on clean flash |
| sda6   | recovery       | |
| sda7   | cache (768 MB) | |
| sda8   | vbmeta         | AVB flags patched here |
| sda9   | vbmeta_system  | |
| sda10  | vbmeta_vendor  | |
| sda11  | metadata       | wipe on clean flash |
| sda12  | private (KEYS) | **NEVER touch** |
| sda13  | frp            | |
| sda14  | (empty)        | |
| sda15  | dtbo           | |
| sda16  | media_data     | |
| sda17  | UDISK          | userdata — wipe on clean flash |

---

## Gotchas learned the hard way

- **Allwinner's IMAGEWTY / OpenixCLI sprite-flash path can fail** on secured boot (U-Boot FES
  timeout). The FEL → UMS loader → `dd` method sidesteps it entirely and is far more robust.
- **`e2fsck -E unshare_blocks` in place can run out of space and corrupt the copy.** Grow the
  file *first* (`truncate` + `resize2fs`), *then* un-share.
- **Loop-mounting is blocked on hardened hosts.** `debugfs` does everything you need without it.
- **Don't paste giant heredocs into a terminal** — they get mangled. Put scripts in a file and
  run them.
- **The system patch level is capped by what you flash.** There's no OTA for these GSIs —
  "updating" = re-flashing a newer image. The vendor/kernel patch level stays at stock A10 no
  matter what; that's inherent to GSI-on-abandoned-hardware, not fixable by ROM choice.

---

## Credits

- **Andy Yan** — the `a64` LineageOS GSI builds this relies on.
- **phhusson** & the TrebleDroid project — the GSI ecosystem and `a64` target.
- **LineageOS** — the ROM and the built-in microG signature spoofing.
- **linux-sunxi** community & **sunxi-tools** — FEL tooling and A133 knowledge.

Contributions and corrections welcome — open an issue or PR. Licensed under [MIT](LICENSE).

---

<sub>Keywords: Allwinner A133, sun50iw10, sun50iw10p1, unbrick, bootloop, charging animation
loop, FEL mode, sunxi-fel, U-Boot UMS, GSI, arm32_binder64, a64, LineageOS 20, Android 13,
Treble, microG, no GApps, no Magisk, debugfs, lpmake, dynamic partitions, vbmeta, Winsing
WSTB10M.</sub>
