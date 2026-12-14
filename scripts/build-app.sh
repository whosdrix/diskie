#!/bin/bash
# Builds Diskie.app into ./build. Usage: scripts/build-app.sh [--open]
set -euo pipefail
cd "$(dirname "$0")/.."

# The Rust scan engine, linked into the Swift binary.
scripts/build-engine.sh

# Universal build when both slices compile; otherwise native only.
# The bin path must be queried with the same flags that produced the binary.
FLAGS=(-c release --arch arm64 --arch x86_64)
if ! swift build "${FLAGS[@]}"; then
  FLAGS=(-c release)
  swift build "${FLAGS[@]}"
fi
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/Diskie"

APP=build/Diskie.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Diskie"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# App icon from the 1024px master.
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) Resources/AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# Ad-hoc signature so macOS will launch it locally.
codesign --force --deep --sign - "$APP" >/dev/null
echo "Built $APP"
[[ "${1:-}" == "--open" ]] && open "$APP"
exit 0
