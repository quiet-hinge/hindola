#!/bin/sh
# Renders every brand asset from the SVG masters in brand/.
# Needs rsvg-convert (brew install librsvg).
set -eu
cd "$(dirname "$0")"
OUT=export
mkdir -p "$OUT"

# App icon (asset catalog)
SET=../Resources/Assets.xcassets/AppIcon.appiconset
for px in 16 32 64 128 256 512 1024; do rsvg-convert -w $px -h $px icon.svg -o "$SET/icon_$px.png"; done

# Menu bar glyph (template image)
MB=../Resources/Assets.xcassets/MenuBarIcon.imageset
mkdir -p "$MB"
cp menubar.svg "$MB/menubar.svg"
cat > "$MB/Contents.json" <<JSON
{
  "images" : [ { "filename" : "menubar.svg", "idiom" : "universal" } ],
  "info" : { "author" : "xcode", "version" : 1 },
  "properties" : { "preserves-vector-representation" : true, "template-rendering-intent" : "template" }
}
JSON

# Web: favicon.svg, favicon.ico (16/32/48), apple-touch-icon, manifest icons
cp favicon.svg "$OUT/favicon.svg"
for px in 16 32 48 192 512; do rsvg-convert -w $px -h $px favicon.svg -o "$OUT/favicon-$px.png"; done
# Apple rounds touch icons itself, so this one is full bleed.
sed 's/rx="14" //' favicon.svg | rsvg-convert -w 180 -h 180 -o "$OUT/apple-touch-icon.png"
python3 -I - "$OUT" <<'PY'
import struct, sys, pathlib
out = pathlib.Path(sys.argv[1])
pngs = [(s, (out / f"favicon-{s}.png").read_bytes()) for s in (16, 32, 48)]
header = struct.pack("<HHH", 0, 1, len(pngs))
offset = 6 + 16 * len(pngs)
entries, data = b"", b""
for size, png in pngs:
    entries += struct.pack("<BBBBHHII", size, size, 0, 0, 1, 32, len(png), offset + len(data))
    data += png
(out / "favicon.ico").write_bytes(header + entries + data)
PY
rm "$OUT/favicon-16.png" "$OUT/favicon-48.png"

# Logo lockups and the full app icon
for v in light dark; do
  cp logo-$v.svg "$OUT/"
  rsvg-convert -w 1120 logo-$v.svg -o "$OUT/logo-$v.png"
done
rsvg-convert -w 1024 icon.svg -o "$OUT/icon-1024.png"
echo "Brand assets written to brand/$OUT and Resources/Assets.xcassets"
