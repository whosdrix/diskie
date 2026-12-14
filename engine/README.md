# Diskie engine

The Rust engine behind Diskie's scans. It does the work that touches the
disk; SwiftUI only shows the results.

| Area | Rust | Swift caller |
| --- | --- | --- |
| Disk walk, sizes, categories, hard links | `src/scan.rs`, `src/tree.rs` | `Scanner.scan` → `Engine.scan` |
| Size of one item (Cleanup Tray) | `scan::measure` | `CleanupTray.measure` → `Engine.measure` |
| Duplicate search | `src/hash.rs` | `DuplicateFinder.find` → `Engine.duplicates` |
| Smart finds: rebuildable folders, installers, forgotten files | `src/finds.rs` | collected during the scan, used by `InsightEngine.run` |
| What changed | `src/diff.rs` | `HistoryStore.diff` → `Engine.diff` |

Hidden and purgeable space stay in Swift (`ScanSession.addHiddenSpace`): they
come from the volume's "available for important usage" figure, which only
Foundation exposes, and are one subtraction.

The C interface, with ownership rules and every type, is in
[`include/diskie_engine.h`](include/diskie_engine.h). Swift imports it as the
`CDiskieEngine` module; `Sources/Diskie/Model/Engine.swift` wraps it and turns
results into `FileNode` trees and the existing model types, so views do not
change.

## How the walk is fast

- Each folder is listed with `getattrlistbulk(2)`: names, types, allocated
  sizes, dates and inode numbers for a whole batch of entries in one system
  call, with no `stat` per file.
- Subfolders are walked in parallel on a rayon pool. Listing is bound by the
  kernel, so the pool is capped at 8 threads (`DISKIE_SCAN_THREADS` overrides
  it); more threads only add system time.
- Totals are folded upward as each folder finishes, and the tree is handed to
  Swift as flat arrays: breadth first, each folder's children contiguous and
  already sorted largest first. Swift builds its `FileNode`s in one pass.
- Duplicates are hashed with CommonCrypto SHA-256 (hardware accelerated), many
  files at once, with the page cache bypassed for full-file reads. A file is
  treated as fully read by its head only when the read reached its end, since
  scan sizes are allocated bytes and compressed files can be longer than that.

Counting matches the fts(3) scanner it replaces. That scanner is still in
`Scanner.scanFTS` and runs instead when the app starts with `DISKIE_FTS=1`.

## Build

```bash
scripts/build-engine.sh   # engine/lib/libdiskie_engine.a, universal when both Rust targets are installed
scripts/build-app.sh      # runs build-engine.sh first
```

For a universal app both Rust targets are needed:

```bash
rustup target add aarch64-apple-darwin x86_64-apple-darwin
```

## Test and benchmark

```bash
cd engine && cargo test --release
scripts/bench-engine.sh ~/Desktop 3
```

`bench-engine.sh` times the engine (through the same Swift import the app
uses), the old fts scanner and `du`, then checks that the engine and the fts
scanner build the same tree node for node.
