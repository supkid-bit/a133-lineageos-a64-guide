#!/usr/bin/env bash
# Reference wrapper for Phase 5 of README.md: pack a tuned system image + the
# STOCK vendor image into a new dynamic `super`. Read your geometry first with
# `lpdump` on your stock super and adjust the numbers below to match your device.
set -euo pipefail

SYSTEM_IMG="${1:?usage: make-super.sh <system.img> <vendor.img> <out-super.img>}"
VENDOR_IMG="${2:?usage: make-super.sh <system.img> <vendor.img> <out-super.img>}"
OUT="${3:?usage: make-super.sh <system.img> <vendor.img> <out-super.img>}"

# Example geometry from one A133 board — confirm yours with: lpdump stock_super.img
SUPER_SIZE=2147483648
GROUP_SIZE=2139095040

lpmake \
  --metadata-size 65536 --metadata-slots 2 \
  --device super:"$SUPER_SIZE" \
  --group sb:"$GROUP_SIZE" \
  --partition system:readonly:"$(stat -c%s "$SYSTEM_IMG")":sb --image system="$SYSTEM_IMG" \
  --partition vendor:readonly:"$(stat -c%s "$VENDOR_IMG")":sb --image vendor="$VENDOR_IMG" \
  --output "$OUT"
echo "Built $OUT"
