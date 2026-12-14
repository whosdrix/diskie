# Changelog

## 1.0.0

First public release.

- Space map: squarified tiles two to three levels deep, coloured by file type, with a type legend, item list, breadcrumb and info bar.
- Whole-disk scans that add purgeable and hidden space, so the map matches what the volume reports as used. Other mounted volumes are left out.
- Rust scan engine using `getattrlistbulk(2)` and a parallel walk: about five times faster than the original fts(3) scanner, with the same results.
- Cleanup Tray: review items, then move them to the Trash or delete them after a confirmation. System folders are protected.
- Smart finds for caches, logs, developer caches, rebuildable project folders, installers, old large files, old downloads, iPhone backups, Mail attachments, the Trash and app leftovers.
- Duplicate finder (size, 64 KB hash, full SHA-256) with "keep oldest".
- What changed: scan history with a size trend and per-folder changes.
- Menu bar extra with free space on every disk.
- Light and dark appearance, Quick Look, Reveal in Finder, Open and Copy Path.
