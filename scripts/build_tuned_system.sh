#!/usr/bin/env bash
# Build the tuned Android 13 system image:
#   vanilla GSI + Go/low-RAM props + custom bootanimation
# Run INSIDE the 'uboot' distrobox container.
#
# SUPERSEDED: this is the earlier TrebleDroid-vanilla path. The project moved to
# LineageOS 20 (see build_lineage_tuned.sh) because TrebleDroid vanilla lacked
# microG signature spoofing. Kept for reference/history.
#
# WARNING: step 5 sets `ro.config.low_ram=true`. On this 2GB device that broke
# the launcher and the Settings app. The LineageOS build OMITS it; drop_lowram.sh
# removes it from an already-built image. Don't ship low_ram on a daily driver.
set -uo pipefail
export PATH="$PATH:/usr/sbin:/sbin"

BUILD="$HOME/winsing/build"
VANILLA="$HOME/Downloads/system-td-arm32_binder64-ab-vanilla.img"
BOOTANIM="$HOME/winsing/bootanim/bootanimation.zip"
OUT="$BUILD/system_tuned.img"
SIZE_MB=1800

cd "$BUILD"

echo "[0] checks"
[ -f "$VANILLA" ]  || { echo "MISSING vanilla: $VANILLA"; exit 1; }
[ -f "$BOOTANIM" ] || { echo "MISSING bootanim: $BOOTANIM"; exit 1; }
echo "  vanilla:  $(stat -c %s "$VANILLA") bytes"
echo "  bootanim: $(stat -c %s "$BOOTANIM") bytes"

echo "[1] fresh copy"
rm -f "$OUT"
cp "$VANILLA" "$OUT"

echo "[2] grow file to ${SIZE_MB}M"
truncate -s ${SIZE_MB}M "$OUT"

echo "[3] fsck + resize (grow)"
e2fsck -fy "$OUT" >/dev/null 2>&1 || true
resize2fs "$OUT" ${SIZE_MB}M
echo "  after resize: $(dumpe2fs -h "$OUT" 2>/dev/null | awk -F: '/Block count/{print "blocks="$2} /Free blocks/{print "free="$2}')"

echo "[4] unshare blocks (needs the headroom from step 3)"
e2fsck -fy -E unshare_blocks "$OUT" >/tmp/unshare.log 2>&1 || true
if dumpe2fs -h "$OUT" 2>/dev/null | grep -q shared_blocks; then
  echo "ERROR: shared_blocks STILL set after unshare"; tail -3 /tmp/unshare.log; exit 1
fi
echo "  shared_blocks cleared; $(dumpe2fs -h "$OUT" 2>/dev/null | awk -F: '/Free blocks/{print "free="$2}')"

echo "[5] build tuned build.prop"
debugfs -R "dump /system/build.prop /tmp/bp.new" "$OUT" 2>/dev/null
cat >> /tmp/bp.new <<'PROPS'

# --- Vik low-RAM / Go tuning ---
ro.config.low_ram=true
dalvik.vm.heapstartsize=8m
dalvik.vm.heapgrowthlimit=96m
dalvik.vm.heapsize=256m
dalvik.vm.heaptargetutilization=0.75
dalvik.vm.heapminfree=512k
dalvik.vm.heapmaxfree=8m
PROPS

# exact 26-byte SELinux label: string + trailing NUL
printf 'u:object_r:system_file:s0\0' > /tmp/ctx

echo "[6] debugfs inject (bootanim + build.prop)"
cat > /tmp/inject.txt <<INJ
write $BOOTANIM /system/product/media/bootanimation.zip
sif /system/product/media/bootanimation.zip mode 0100644
ea_set -f /tmp/ctx /system/product/media/bootanimation.zip security.selinux
rm /system/build.prop
write /tmp/bp.new /system/build.prop
sif /system/build.prop mode 0100600
ea_set -f /tmp/ctx /system/build.prop security.selinux
INJ
debugfs -w -f /tmp/inject.txt "$OUT" 2>&1 | grep -iE 'Allocated|error|not found' || true

echo "[7] final fsck"
e2fsck -fy "$OUT" >/tmp/fsck2.log 2>&1
echo "  fsck exit=$?"
tail -2 /tmp/fsck2.log

echo "===== VERIFY ====="
echo "file bytes: $(stat -c %s "$OUT")   (expect ~1887436800)"
dumpe2fs -h "$OUT" 2>/dev/null | grep -iE 'Block count|Free blocks|Filesystem state|Filesystem features'
echo "bootanim:   $(debugfs -R "stat /system/product/media/bootanimation.zip" "$OUT" 2>/dev/null | awk '/Size:/{print $NF; exit}')  label=$(debugfs -R "ea_get /system/product/media/bootanimation.zip security.selinux" "$OUT" 2>/dev/null | tr -d '\n')"
echo "build.prop: $(debugfs -R "stat /system/build.prop" "$OUT" 2>/dev/null | awk '/Size:/{print $NF; exit}')  label=$(debugfs -R "ea_get /system/build.prop security.selinux" "$OUT" 2>/dev/null | tr -d '\n')"
echo "props tail:"; debugfs -R "dump /system/build.prop /tmp/bpcheck" "$OUT" 2>/dev/null; tail -9 /tmp/bpcheck
echo "===== DONE ====="
