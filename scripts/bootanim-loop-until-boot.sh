#!/usr/bin/env bash
# Make the Vik Vizuals boot animation LOOP until the tablet finishes booting.
# Sets the final animation part's play-count to 0 (= loop until BOOT_COMPLETED).
# Safe: backs up the original, prints desc.txt before/after, repackages as a
# STORED (uncompressed) zip with desc.txt first (both required by Android).
set -euo pipefail

ZIP="$HOME/winsing/bootanim/bootanimation.zip"
[ -f "$ZIP" ] || { echo "Not found: $ZIP"; exit 1; }

BAK="$ZIP.bak.$(date +%Y%m%d-%H%M%S)"
cp "$ZIP" "$BAK"
echo "Backup saved: $BAK"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"
unzip -o "$ZIP" >/dev/null

echo "=== current desc.txt ==="
cat desc.txt
echo "========================"

# Line format: line 1 is "WIDTH HEIGHT FPS"; part lines start with p or c:
#   p COUNT PAUSE FOLDER
# Set COUNT to 0 (loop until boot) on the LAST part line only; leave any
# earlier intro part(s) untouched so they still play once first.
awk '
  { lines[NR]=$0; if ($1=="p" || $1=="c") last=NR }
  END {
    for (i=1; i<=NR; i++) {
      if (i==last) { $0=lines[i]; $2=0; print }
      else         { print lines[i] }
    }
  }
' desc.txt > desc.new && mv desc.new desc.txt

echo "=== new desc.txt ==="
cat desc.txt
echo "===================="

# Repackage: STORED (-0), desc.txt first, then everything else.
rm -f "$ZIP"
zip -0 -X  "$ZIP" desc.txt       >/dev/null
zip -0 -rX "$ZIP" . -x desc.txt  >/dev/null

echo "Rebuilt (stored, desc.txt first): $ZIP"
echo "If anything looks wrong, restore with:  cp \"$BAK\" \"$ZIP\""
