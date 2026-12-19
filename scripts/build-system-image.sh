#!/usr/bin/env bash
# Reference wrapper for Phase 4 of README.md: take a pristine LineageOS a64 GSI
# ext4 image, un-share its blocks, inject edits with debugfs (no loop mount),
# and shrink to fit. Review before running — paths are examples, set for your box.
set -euo pipefail
export PATH="$PATH:/usr/sbin:/sbin"

SRC="${1:?usage: build-system-image.sh <pristine-gsi.img> <out.img>}"   # extracted GSI
OUT="${2:?usage: build-system-image.sh <pristine-gsi.img> <out.img>}"
BUILD_PROP="${BUILD_PROP:-}"          # optional: path to a replacement /system/build.prop
BOOTANIM="${BOOTANIM:-}"              # optional: path to a replacement bootanimation.zip

cp "$SRC" "$OUT"

# 1) grow first (shared_blocks blocks SHRINK, not grow), then un-share
truncate -s 2000M "$OUT"
resize2fs "$OUT"
e2fsck -fy -E unshare_blocks "$OUT" || true

# SELinux context for system files (26 bytes incl trailing NUL)
printf 'u:object_r:system_file:s0\0' > /tmp/sys_ctx

if [ -n "$BUILD_PROP" ]; then
  debugfs -w -R "rm /system/build.prop" "$OUT" || true
  debugfs -w -R "write $BUILD_PROP /system/build.prop" "$OUT"
  debugfs -w -R "sif /system/build.prop mode 0100600" "$OUT"
  debugfs -w -R "ea_set -f /tmp/sys_ctx /system/build.prop security.selinux" "$OUT"
fi

if [ -n "$BOOTANIM" ]; then
  debugfs -w -R "rm /system/product/media/bootanimation-dark.zip" "$OUT" || true
  debugfs -w -R "rm /system/product/media/bootanimation.zip" "$OUT" || true
  debugfs -w -R "write $BOOTANIM /system/product/media/bootanimation.zip" "$OUT"
  debugfs -w -R "sif /system/product/media/bootanimation.zip mode 0100644" "$OUT"
  debugfs -w -R "ea_set -f /tmp/sys_ctx /system/product/media/bootanimation.zip security.selinux" "$OUT"
fi

# 2) shrink to fit and verify
resize2fs -M "$OUT"
e2fsck -fy "$OUT"
echo "Built $OUT ($(stat -c%s "$OUT") bytes)"
