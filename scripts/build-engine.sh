#!/bin/bash
# Builds the Rust engine into engine/lib/libdiskie_engine.a for SwiftPM to link.
# Universal (arm64 + x86_64) when both Rust targets are installed, else native.
# Usage: scripts/build-engine.sh
set -euo pipefail
cd "$(dirname "$0")/../engine"

OUT=lib
mkdir -p "$OUT"
export MACOSX_DEPLOYMENT_TARGET=14.0
installed="$(rustup target list --installed 2>/dev/null || true)"
slices=()
for t in aarch64-apple-darwin x86_64-apple-darwin; do
  if grep -qx "$t" <<<"$installed"; then
    cargo build --release --lib --target "$t"
    slices+=("target/$t/release/libdiskie_engine.a")
  fi
done
if [[ ${#slices[@]} -eq 0 ]]; then
  cargo build --release --lib
  slices=(target/release/libdiskie_engine.a)
fi
if [[ ${#slices[@]} -gt 1 ]]; then
  lipo -create "${slices[@]}" -output "$OUT/libdiskie_engine.a"
else
  cp "${slices[0]}" "$OUT/libdiskie_engine.a"
fi
echo "Built engine/$OUT/libdiskie_engine.a ($(lipo -archs "$OUT/libdiskie_engine.a"))"
