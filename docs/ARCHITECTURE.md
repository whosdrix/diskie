# Architecture

Diskie has two halves: a Rust engine that touches the disk, and a SwiftUI app that shows the results and owns every decision the user makes. They meet at a small C interface.

```
SwiftUI views ──▶ AppModel / ScanSession ──▶ Engine.swift ──▶ C interface ──▶ Rust engine
   (Views/)            (Model/)              (Model/)     diskie_engine.h      (engine/src)
```

## A scan, start to finish

1. `AppModel.scan` creates a `ScanSession` for the chosen disk or folder and starts it on a background task.
2. `Scanner.scan` calls `Engine.scan`, which starts the engine (`dk_scan_start`) and polls its progress every 40 ms for the scanning screen. Cancelling calls `dk_scan_cancel`.
3. The engine walks the tree in parallel (`engine/src/scan.rs`). Each folder is listed with `getattrlistbulk(2)`, so one system call returns names, types, allocated sizes, dates and inode numbers for a batch of entries. Hard-linked files count once. Other devices are skipped, except for the startup disk, which reaches its Data volume through firmlinks; every other mounted volume is pruned by path.
4. The finished tree comes back as flat arrays (`engine/src/tree.rs`): breadth first, each folder's children contiguous and sorted largest first. `TreeImport` in `Engine.swift` builds the `FileNode` tree in one pass.
5. For a whole volume, `ScanSession.addHiddenSpace` adds *Purgeable space* and *Hidden space* nodes, so the map adds up to what the volume reports as used.
6. When the scan finishes, `AppModel.didFinish` saves a history snapshot, starts Smart finds on a background task and runs any launch-flag actions.

## Model

- `FileNode`: one item in the tree. A class, so a tree of millions of items stays cheap to build and walk. Sizes, file counts and per-category byte totals are folded up into every folder.
- `ScanSession`: one scan and the user's place in it (current folder, selection, hover). `version` is bumped when the tree changes, so views redraw.
- `CleanupTray`: items set aside for removal. `commit` trashes or deletes them off the main thread, then tells the session which paths are gone.
- `InsightEngine` (Smart finds), `DuplicateFinder`, `HistoryStore`: rules and searches over a finished tree.

## Deleting

Nothing is removed until the user confirms in the tray. After a commit:

1. `ScanSession.remove(paths:)` detaches each removed node and subtracts its size, file count and category bytes from every ancestor.
2. If the folder on screen was removed, the map moves to the closest folder that is left. A removed selection or hover is cleared.
3. `AppModel.pruneAfterDelete` drops removed items from Smart finds and duplicate groups. Results that arrive later from a background search are pruned the same way.

Items owned by another user (App Store apps, for example) can't be trashed directly. Diskie asks Finder to do it, which shows the administrator password prompt.

## Duplicates

`engine/src/hash.rs` groups candidate files by size, then by a SHA-256 of the first 64 KB, then by a full SHA-256, using CommonCrypto (hardware accelerated) and a rayon pool. Full reads bypass the page cache. A file whose head read reached its end is treated as fully read, because scan sizes are allocated bytes and compressed files can be longer than that.

## Views

- `MapView` holds the breadcrumb, the treemap, the type legend, the item list and the info bar.
- `TreemapView` lays tiles out with `TreemapLayout` (squarified, two to three levels deep) and draws them in a `Canvas`. The layout is cached and recomputed only when the folder, the tree version or the size changes.
- `TrayView` is the inspector column. `InsightsView`, `DuplicatesView` and `ChangesView` are the other three sections.

## Testing

- `cd engine && cargo test --release` for the engine.
- `scripts/bench-engine.sh <folder>` times the engine against the original fts(3) scanner and `du`, and checks that both scanners build the same tree, node for node.
- The app can be driven with launch flags (`--scan`, `--section`, `--find-duplicates`, `--tray`, `--commit-tray`); see the README.
- CI (`.github/workflows/build.yml`) runs the engine tests and builds the app on every push to `main`.
