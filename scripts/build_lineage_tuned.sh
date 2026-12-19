#!/usr/bin/env bash
# Build tuned LineageOS 20 a64 system image:
#   LineageOS base + heap tuning + Vik Vizuals boot animation, shrunk to fit super.
# Run INSIDE the 'uboot' distrobox container.
set -uo pipefail
export PATH="$PATH:/usr/sbin:/sbin"

BUILD="$HOME/winsing/build"
BASE_GZ="$HOME/Downloads/lineage-20-a64.img.gz"
BOOTANIM="$HOME/winsing/bootanim/bootanimation.zip"
OUT="$BUILD/system_lineage.img"
GROW_MB=2000          # temporary working size; final image is shrunk to minimum

cd "$BUILD"
[ -f "$BASE_GZ" ]  || { echo "MISSING $BASE_GZ"; exit 1; }
[ -f "$BOOTANIM" ] || { echo "MISSING $BOOTANIM"; exit 1; }

echo "[1] fresh extract from pristine .gz"
rm -f "$OUT"
gunzip -c "$BASE_GZ" > "$OUT"
echo "  extracted bytes=$(stat -c %s "$OUT")"

echo "[2] grow to ${GROW_MB}M (headroom for unshare)"
truncate -s ${GROW_MB}M "$OUT"
e2fsck -fy "$OUT" >/dev/null 2>&1 || true
resize2fs "$OUT" ${GROW_MB}M
echo "  $(dumpe2fs -h "$OUT" 2>/dev/null | awk -F: '/Block count/{gsub(/ /,"");print "blocks="$2} /Free blocks/{gsub(/ /,"");print "free="$2}')"

echo "[3] unshare blocks"
e2fsck -fy -E unshare_blocks "$OUT" >/tmp/los_unshare.log 2>&1 || true
if dumpe2fs -h "$OUT" 2>/dev/null | grep -q shared_blocks; then
  echo "ERROR: shared_blocks still set"; tail -3 /tmp/los_unshare.log; exit 1
fi
echo "  cleared; $(dumpe2fs -h "$OUT" 2>/dev/null | awk -F: '/Free blocks/{gsub(/ /,"");print "free="$2}')"

echo "[4] build tuned build.prop (heap tuning; NO low_ram)"
debugfs -R "dump /system/build.prop /tmp/los_bp" "$OUT" 2>/dev/null
cat >> /tmp/los_bp <<'PROPS'

# --- Vik heap tuning ---
dalvik.vm.heapstartsize=8m
dalvik.vm.heapgrowthlimit=96m
dalvik.vm.heapsize=256m
dalvik.vm.heaptargetutilization=0.75
dalvik.vm.heapminfree=512k
dalvik.vm.heapmaxfree=8m
PROPS
printf 'u:object_r:system_file:s0\0' > /tmp/los_ctx

echo "[5] inject build.prop + boot animation (delete dark variant)"
cat > /tmp/los_inj.txt <<INJ
rm /system/build.prop
write /tmp/los_bp /system/build.prop
sif /system/build.prop mode 0100600
ea_set -f /tmp/los_ctx /system/build.prop security.selinux
rm /system/product/media/bootanimation-dark.zip
rm /system/product/media/bootanimation.zip
write $BOOTANIM /system/product/media/bootanimation.zip
sif /system/product/media/bootanimation.zip mode 0100644
ea_set -f /tmp/los_ctx /system/product/media/bootanimation.zip security.selinux
INJ
debugfs -w -f /tmp/los_inj.txt "$OUT" 2>&1 | grep -iE 'Allocated|error|not found' || true

echo "[6] fsck + shrink filesystem to minimum, truncate file"
e2fsck -fy "$OUT" >/dev/null 2>&1 || true
resize2fs -M "$OUT" >/tmp/los_shrink.log 2>&1 || true
BC=$(dumpe2fs -h "$OUT" 2>/dev/null | awk -F: '/Block count/{gsub(/ /,"");print $2}')
truncate -s $((BC*4096)) "$OUT"
e2fsck -fy "$OUT" >/tmp/los_fsck.log 2>&1; echo "  final fsck exit=$?"

echo "===== VERIFY ====="
echo "FINAL_SYSTEM_BYTES=$(stat -c %s "$OUT")"
dumpe2fs -h "$OUT" 2>/dev/null | grep -iE 'Block count|Free blocks|Filesystem state|Filesystem features'
echo "build.prop: size=$(debugfs -R "stat /system/build.prop" "$OUT" 2>/dev/null | awk '/Size:/{print $NF; exit}') label=$(debugfs -R "ea_get /system/build.prop security.selinux" "$OUT" 2>/dev/null | tr -d '\n')"
echo "bootanim:   size=$(debugfs -R "stat /system/product/media/bootanimation.zip" "$OUT" 2>/dev/null | awk '/Size:/{print $NF; exit}') label=$(debugfs -R "ea_get /system/product/media/bootanimation.zip security.selinux" "$OUT" 2>/dev/null | tr -d '\n')"
echo "props tail:"; debugfs -R "dump /system/build.prop /tmp/los_bpck" "$OUT" 2>/dev/null; tail -8 /tmp/los_bpck
echo "===== DONE — give me the FINAL_SYSTEM_BYTES value for the lpmake step ====="
