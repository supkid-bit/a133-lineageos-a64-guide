#!/usr/bin/env bash
# Reference wrapper for Phase 6 of README.md: flash a rebuilt `super` over the
# U-Boot UMS gadget. Put the device in FEL, load your write-enabled UMS loader,
# confirm the eMMC enumerates (lsblk), then run this with the right block device.
#
# A system-only change (e.g. a new build.prop or boot animation) does NOT require
# wiping userdata — pass WIPE=1 only for a clean OS install.
set -euo pipefail

SUPER_IMG="${1:?usage: flash.sh <super.img> <block-dev-for-super e.g. /dev/sda4>}"
SUPER_DEV="${2:?usage: flash.sh <super.img> <block-dev-for-super e.g. /dev/sda4>}"
WIPE="${WIPE:-0}"
# Set these to YOUR partition nodes (read the GPT / lpdump — layouts vary):
MISC_DEV="${MISC_DEV:-}"
METADATA_DEV="${METADATA_DEV:-}"
UDISK_DEV="${UDISK_DEV:-}"

echo ">> Flashing super -> $SUPER_DEV"
dd if="$SUPER_IMG" of="$SUPER_DEV" bs=4M status=progress conv=fsync

if [ "$WIPE" = "1" ]; then
  echo ">> Clean install: wiping misc / metadata / userdata"
  [ -n "$MISC_DEV" ]     && dd if=/dev/zero of="$MISC_DEV"     bs=512 count=16
  [ -n "$METADATA_DEV" ] && dd if=/dev/zero of="$METADATA_DEV" bs=512 count=16
  [ -n "$UDISK_DEV" ]    && dd if=/dev/zero of="$UDISK_DEV"    bs=4M  count=64
fi

sync
echo ">> Done. Power the device off fully, then boot."
