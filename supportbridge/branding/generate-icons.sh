#!/usr/bin/env bash
# Regenerate every SupportBridge icon from the SVG sources in this folder.
# Output goes to ./overlay/, laid out like the RustDesk source tree, so
# rebrand.sh can copy it straight over a RustDesk checkout.
# Needs: node + playwright (Chromium), python3 + Pillow.
# Only re-run this when the logo changes; the generated files are committed.
set -euo pipefail
cd "$(dirname "$0")"
OUT=overlay
rm -rf "$OUT" && mkdir -p "$OUT"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

jobs="["
add() { jobs+="{\"svg\":\"$1\",\"out\":\"$2\",\"size\":$3},"; }

# Desktop / shared
add icon.svg "$OUT/res/icon.png" 1024
add icon.svg "$OUT/res/mac-icon.png" 1024
add icon.svg "$OUT/res/32x32.png" 32
add icon.svg "$OUT/res/64x64.png" 64
add icon.svg "$OUT/res/128x128.png" 128
add icon.svg "$OUT/res/128x128@2x.png" 256
add icon.svg "$OUT/flutter/assets/icon.png" 512
for s in 16 20 24 32 40 48 64 96 128 256; do add icon.svg "$TMP/ico-$s.png" $s; done

# Android launcher icons per density
A=flutter/android/app/src/main/res
for d in mdpi:48:108:24 hdpi:72:162:36 xhdpi:96:216:48 xxhdpi:144:324:72 xxxhdpi:192:432:96; do
  IFS=: read -r name l fg st <<<"$d"
  add icon.svg            "$OUT/$A/mipmap-$name/ic_launcher.png" $l
  add icon-round.svg      "$OUT/$A/mipmap-$name/ic_launcher_round.png" $l
  add icon-foreground.svg "$OUT/$A/mipmap-$name/ic_launcher_foreground.png" $fg
  add icon-mono.svg       "$TMP/stat-$name.png" $st
done
jobs="${jobs%,}]"
echo "$jobs" > "$TMP/jobs.json"
node render.cjs "$TMP/jobs.json"

python3 - "$OUT" "$TMP" <<'PY'
import sys, os
from PIL import Image
out, tmp = sys.argv[1], sys.argv[2]
sizes = [16, 20, 24, 32, 40, 48, 64, 96, 128, 256]
imgs = [Image.open(f"{tmp}/ico-{s}.png").convert("RGBA") for s in sizes]
for p in ["res/icon.ico", "res/tray-icon.ico", "flutter/windows/runner/resources/app_icon.ico", "flutter/assets/icon.ico"]:
    os.makedirs(os.path.dirname(f"{out}/{p}"), exist_ok=True)
    imgs[-1].save(f"{out}/{p}", format="ICO", sizes=[(s, s) for s in sizes], append_images=imgs[:-1])
# Android notification icon: white silhouette, grayscale+alpha like the original
A = "flutter/android/app/src/main/res"
for name in ["mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi"]:
    im = Image.open(f"{tmp}/stat-{name}.png").convert("RGBA")
    a = im.split()[3]
    la = Image.merge("LA", (Image.new("L", im.size, 255), a))
    la.save(f"{out}/{A}/mipmap-{name}/ic_stat_logo.png")
PY
cp icon.svg "$OUT/flutter/assets/icon.svg"
echo "Generated $(find "$OUT" -type f | wc -l) files in $OUT/"
