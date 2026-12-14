<h1 align="center">Diskie</h1>

<p align="center">
  <strong>See what fills your Mac, then clear it out safely.</strong><br>
  A fast disk-space map for macOS, with a review tray so nothing is deleted by surprise.
</p>

<p align="center">
  <a href="https://github.com/whosdrix/diskie/actions/workflows/build.yml"><img src="https://github.com/whosdrix/diskie/actions/workflows/build.yml/badge.svg" alt="Build"></a>
  <a href="https://github.com/whosdrix/diskie/releases"><img src="https://img.shields.io/github/v/release/whosdrix/diskie?color=3f7a00" alt="Release"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-3f7a00" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/SwiftUI-%2B%20Rust-3f7a00" alt="SwiftUI and Rust">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-3f7a00" alt="MIT license"></a>
</p>

<p align="center">
  <img src="docs/screenshots/v2-map-dark.png" width="860" alt="Diskie's space map: nested tiles sized by space taken, coloured by file type, with the largest folders listed on the right">
</p>

<p align="center">
  <img src=".github/assets/speed.png" width="49%" alt="Whole disk, 28 seconds: a Rust engine lists folders in parallel">
  <img src=".github/assets/tray.png" width="49%" alt="Nothing goes until you say so: everything lands in the Cleanup Tray first">
  <img src=".github/assets/duplicates.png" width="49%" alt="Byte-for-byte duplicates: size, a 64 KB hash, then a full SHA-256">
  <img src=".github/assets/local.png" width="49%" alt="Stays on your Mac: no account, no network, no telemetry">
</p>

## Features

- **Space map.** Squarified tiles, two to three levels deep, coloured by file type. A closed folder shows its mix of types as a strip along its base. Hover to inspect, click to select, double-click to zoom in, Esc or ⌘↑ to go back. Click a type in the legend to highlight it across the map.
- **The whole disk, hidden space included.** Scanning the startup disk adds *Purgeable space* and *Hidden space* tiles, so the map adds up to what macOS reports as used. Other mounted volumes (disk images, simulator runtimes, network shares) are left out. Diskie lists Time Machine local snapshots and can ask macOS to thin them.
- **Cleanup Tray.** Drag items in from Diskie or Finder, press ⌫, or use *Add to tray*. Review the total, then move everything to the Trash at once, or delete immediately after a confirmation. System folders are protected.
- **Smart finds.** App caches, logs, developer caches (Xcode DerivedData, simulators, npm, Gradle, Cargo, Homebrew), rebuildable project folders (node_modules, .venv, Pods, .build), installers and disk images, large files untouched for a year, old downloads, iPhone backups, Mail attachments, the Trash, and leftovers from uninstalled apps. Each group says how safe it is to remove.
- **Duplicates.** Files are grouped by size, then by a hash of the first 64 KB, then by a full SHA-256, so only byte-for-byte copies show up. One click keeps the oldest copy and puts the rest in the tray.
- **What changed.** Every scan saves a small summary. Rescan later to see a size trend and which folders grew, shrank or appeared.
- **Menu bar.** Free space on every disk at a glance.
- Light and dark appearance (follows the system, or pick one in Settings), Quick Look (Space), Reveal in Finder, Open and Copy Path on every item.

| Smart finds | Duplicates |
|---|---|
| ![Smart finds: installers, large old files and rebuildable project folders, each with a safety label](docs/screenshots/v2-insights-light.png) | ![Duplicates: groups of identical files with the oldest copy marked Keep](docs/screenshots/v2-duplicates-dark.png) |
| **Cleanup Tray** | **What changed** |
| ![Cleanup Tray: items set aside with their total and a Move to Trash button](docs/screenshots/v2-tray-light.png) | ![What changed: size over time and the folders that grew or shrank](docs/screenshots/v2-changes-dark.png) |

## Speed

Measured on an Apple M5 Mac with `scripts/bench-engine.sh`. The engine and the original fts(3) scanner build the same tree, node for node.

| Job | Before (Swift, fts) | Diskie engine (Rust) |
|---|---|---|
| Folder with 738,000 files | 10.9 s | **2.2 s** |
| `du -sk` on the same folder, for reference | 10.0 s | |
| Whole startup disk, 3.6 million files (in the app) | | **28 s** |

## Install

Requires macOS 14 or later. The app is a universal binary (Apple silicon and Intel).

1. Download `Diskie.zip` from [Releases](../../releases), unzip it and move `Diskie.app` to Applications.
2. The app is signed ad hoc and not notarized, so macOS blocks the first launch. Either right-click the app and choose **Open**, or run:

   ```bash
   xattr -dr com.apple.quarantine /Applications/Diskie.app
   ```

3. Open Diskie and pick a disk or a folder.

### Full Disk Access

macOS hides some folders (Mail, Safari, other apps' containers) until you allow it. Diskie counts what it can't read as hidden space and shows a banner with a button to the right Settings pane. Add `Diskie.app` under *System Settings → Privacy & Security → Full Disk Access*, then rescan.

## Build from source

Needs Xcode 15 or later (or the Swift 5.9+ toolchain) and Rust from [rustup](https://rustup.rs). For a universal app, add both Rust targets: `rustup target add aarch64-apple-darwin x86_64-apple-darwin`.

```bash
scripts/build-app.sh          # builds build/Diskie.app
scripts/build-app.sh --open   # builds it and opens it
```

The script builds the Rust engine first (`scripts/build-engine.sh`), then the Swift app, and signs the bundle ad hoc so it runs locally. For a quick run without a bundle:

```bash
scripts/build-engine.sh
swift run
```

Tests and benchmark:

```bash
cd engine && cargo test --release && cargo clippy --all-targets
scripts/bench-engine.sh ~/Desktop 3
```

### Launch flags for testing

Diskie can be driven from the command line, which is how it is tested without clicking:

| Flag | What it does |
|---|---|
| `--scan <path>` | Scans a folder on launch. |
| `--section map\|insights\|duplicates\|changes` | Opens that view when the scan finishes. |
| `--find-duplicates` | Runs the duplicate search after the scan. |
| `--tray <path>` | Puts an item in the Cleanup Tray and opens it. Repeatable. Nothing is removed. |
| `--commit-tray` | Then runs *Move to Trash* on those items. |

```bash
build/Diskie.app/Contents/MacOS/Diskie --scan ~/Downloads --section insights
```

Set `DISKIE_FTS=1` to scan with the original fts(3) scanner instead of the engine, for comparing results.

## How it works

Diskie is a SwiftUI app on top of a Rust engine, joined by a small C interface.

- **Engine (`engine/`).** Lists each folder with `getattrlistbulk(2)`: names, types, allocated sizes and dates for a whole batch of entries in one system call, with no `stat` per file. Subfolders are walked in parallel on a rayon pool, hard links count once, and the finished tree goes to Swift as flat arrays. Duplicates are hashed with CommonCrypto SHA-256, many files at once.
- **C interface (`engine/include/diskie_engine.h`).** Every type and ownership rule. Swift imports it as the `CDiskieEngine` module.
- **App (`Sources/Diskie`).** `Model/Engine.swift` turns engine results into `FileNode` trees. The rest of `Model/` is the tray, Smart finds rules, scan history and app state. `Views/` are SwiftUI; the map is drawn with `Canvas`.

More in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) and [engine/README.md](engine/README.md). Visual rules are in [DESIGN.md](DESIGN.md).

```
Sources/Diskie/   SwiftUI app: Model/ (scan session, tray, finds, history) and Views/
engine/           Rust engine: scan, tree, hash, finds, diff, C interface
scripts/          build, benchmark and icon scripts
docs/             architecture notes and screenshots
Resources/        Info.plist and the app icon
```

## Privacy

Diskie works entirely on your Mac. It has no account, makes no network requests and collects no analytics. Scan summaries for *What changed* are kept in `~/Library/Application Support/Diskie/History`; Settings has a button to open that folder. Nothing is deleted until you confirm in the Cleanup Tray, and *Move to Trash* uses the Trash, so you can still get items back from there.

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

MIT. See [LICENSE](LICENSE).
