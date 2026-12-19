#!/usr/bin/env bash
# Remove the 'ro.config.low_ram' line from the tuned system image's build.prop.
# Keeps the dalvik-heap tuning and the boot animation. Run INSIDE 'uboot' container.
# Pairs with build_tuned_system.sh (operates on its output, system_tuned.img).
set -uo pipefail
export PATH="$PATH:/usr/sbin:/sbin"
cd "$HOME/winsing/build"
IMG=system_tuned.img

[ -f "$IMG" ] || { echo "MISSING $IMG"; exit 1; }

echo "[1] dump build.prop + strip low_ram"
debugfs -R "dump /system/build.prop /tmp/bp.old" "$IMG" 2>/dev/null
grep -v '^ro\.config\.low_ram=' /tmp/bp.old > /tmp/bp.new
echo "  old lines=$(wc -l </tmp/bp.old)  new lines=$(wc -l </tmp/bp.new)"

printf 'u:object_r:system_file:s0\0' > /tmp/ctx

echo "[2] rewrite build.prop (same label + mode)"
cat > /tmp/inj2.txt <<INJ
rm /system/build.prop
write /tmp/bp.new /system/build.prop
sif /system/build.prop mode 0100600
ea_set -f /tmp/ctx /system/build.prop security.selinux
INJ
debugfs -w -f /tmp/inj2.txt "$IMG" 2>&1 | grep -iE 'Allocated|error|not found' || true

echo "[3] fsck"
e2fsck -fy "$IMG" >/tmp/fsck3.log 2>&1; echo "  fsck exit=$?"; tail -2 /tmp/fsck3.log

echo "===== VERIFY ====="
debugfs -R "dump /system/build.prop /tmp/bpck" "$IMG" 2>/dev/null
echo "low_ram lines remaining: $(grep -c '^ro\.config\.low_ram=' /tmp/bpck)"
echo "label: $(debugfs -R "ea_get /system/build.prop security.selinux" "$IMG" 2>/dev/null | tr -d '\n')"
echo "--- build.prop tail ---"; tail -9 /tmp/bpck
echo "===== DONE ====="
