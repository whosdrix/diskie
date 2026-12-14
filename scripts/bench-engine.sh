#!/bin/bash
# Times the Rust engine against the original Swift fts(3) scanner and du.
# Usage: scripts/bench-engine.sh <folder> [runs]
set -euo pipefail
cd "$(dirname "$0")/.."
DIR="${1:?usage: scripts/bench-engine.sh <folder> [runs]}"
RUNS="${2:-3}"
scripts/build-engine.sh >/dev/null
mkdir -p build
M=Sources/Diskie/Model
swiftc -O -o build/diskie-bench-swift \
  -I engine/include -L engine/lib -ldiskie_engine \
  $M/Scanner.swift $M/FileNode.swift $M/FileCategory.swift $M/Engine.swift \
  $M/Duplicates.swift $M/History.swift scripts/bench/main.swift 2>&1 | grep -v warning || true
(cd engine && cargo build --release --offline -q --bin diskie-bench 2>/dev/null || cargo build --release -q --bin diskie-bench)

echo "== $DIR"
build/diskie-bench-swift "$DIR" "$RUNS"
for _ in $(seq "$RUNS"); do
  engine/target/release/diskie-bench "$DIR" --runs 1 | sed 's/^/engine-raw /'
done
for _ in $(seq "$RUNS"); do
  /usr/bin/time -p du -sk "$DIR" 2>&1 >/dev/null | awk '/real/{printf "du     %.3fs\n", $2}'
done
