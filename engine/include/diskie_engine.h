// Diskie engine: the C interface to the Rust crate in engine/.
//
// Ownership rules
// - Every object returned by a *_start, *_finish or dk_diff call is owned by
//   the caller and must be released exactly once with the matching *_finish
//   or *_free function.
// - Strings passed in are only read during the call.
// - Pointers returned by accessors (nodes, names, paths) stay valid until the
//   object they came from is freed. Copy what you need to keep.
// - All functions are safe to call from any thread. A scan or duplicate job
//   runs on its own threads; poll, current_path and cancel may be called from
//   another thread while it runs.
//
// Sizes are allocated bytes (what an item takes on disk), so they add up the
// way `du` counts. A hard-linked file is counted once.

#ifndef DISKIE_ENGINE_H
#define DISKIE_ENGINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// ---- Tree -----------------------------------------------------------------

#define DK_NO_INDEX UINT32_MAX

// Node kinds; the values match FileNode.Kind in Swift.
enum {
    DK_KIND_FILE = 0,
    DK_KIND_DIRECTORY = 1,
    DK_KIND_PACKAGE = 2, // .app, .photoslibrary and other Finder bundles
    DK_KIND_HIDDEN = 3, // not produced by the engine; reserved for Swift
    DK_KIND_PURGEABLE = 4, // not produced by the engine; reserved for Swift
};

// One scanned item. Nodes are stored breadth first: node 0 is the scanned
// folder, a parent always comes before its children, and the children of a
// folder are contiguous (first_child ..< first_child + child_count), sorted
// largest first.
typedef struct DkNode {
    int64_t size; // allocated bytes, everything below included
    int64_t modified; // seconds since 1970, 0 when unknown
    uint64_t file_count; // files at or below this item
    uint32_t parent; // DK_NO_INDEX for node 0
    uint32_t first_child; // DK_NO_INDEX when child_count is 0
    uint32_t child_count;
    uint32_t name_offset; // UTF-8 name at names + name_offset, not terminated
    uint32_t name_len; // node 0's name is the full scanned path
    uint32_t cat_index; // row in the category table; DK_NO_INDEX for files
    uint8_t kind; // DK_KIND_*
    uint8_t category; // FileCategory raw value (apps = 0 ... other = 8)
    uint8_t _reserved[6];
} DkNode;

typedef struct DkTree DkTree;

size_t dk_tree_count(const DkTree *tree);
const DkNode *dk_tree_nodes(const DkTree *tree);
const uint8_t *dk_tree_names(const DkTree *tree);
// dk_category_count() bytes-per-category values for each folder:
// row r is sizes[r * dk_category_count() ..< (r + 1) * dk_category_count()].
const int64_t *dk_tree_category_sizes(const DkTree *tree);
uint32_t dk_category_count(void);
// Folders that could not be read (permission denied and the like).
size_t dk_tree_unreadable_count(const DkTree *tree);
const char *dk_tree_unreadable_at(const DkTree *tree, size_t index);
double dk_tree_duration(const DkTree *tree); // seconds
bool dk_tree_cancelled(const DkTree *tree);
void dk_tree_free(DkTree *tree);

// Smart finds that need a walk of the home folder (or of the scanned folder
// when it does not contain home). Writes up to `capacity` finds to `out` and
// returns how many there are; call with out = NULL to count. Sorted by kind,
// then largest first. `now` is seconds since 1970.
enum {
    DK_FIND_REBUILDABLE = 0, // node_modules, .venv, Pods ... over 20 MB, outside ~/Library
    DK_FIND_INSTALLER = 1, // .dmg .pkg .mpkg .xip .iso over 10 MB
    DK_FIND_FORGOTTEN = 2, // files over 500 MB unchanged for a year, outside ~/Library
};
typedef struct DkFind {
    uint8_t kind; // DK_FIND_*
    uint8_t _reserved[3];
    uint32_t index; // node index in the tree
} DkFind;
size_t dk_tree_pattern_finds(const DkTree *tree, const char *home, int64_t now,
                             DkFind *out, size_t capacity);

// ---- Scan -----------------------------------------------------------------

typedef struct DkScan DkScan;

typedef struct DkProgress {
    uint64_t files;
    int64_t bytes;
    uint64_t folders;
    bool finished; // dk_scan_finish will not block
} DkProgress;

// Starts walking `path` on background threads. With cross_devices false the
// walk stays on the device `path` is on. Folders whose full path is in
// `prune` are left out entirely. Never returns NULL.
DkScan *dk_scan_start(const char *path, bool cross_devices,
                      const char *const *prune, size_t prune_count);
void dk_scan_poll(const DkScan *scan, DkProgress *out);
// Copies the folder being read into buf (NUL-terminated, cut to fit) and
// returns its full length.
size_t dk_scan_current_path(const DkScan *scan, char *buf, size_t capacity);
void dk_scan_cancel(const DkScan *scan);
// Waits for the walk to end, frees `scan` and returns the tree. After a
// cancel the tree is partial and dk_tree_cancelled is true.
DkTree *dk_scan_finish(DkScan *scan);

// ---- Measure --------------------------------------------------------------

typedef struct DkMeasure {
    int64_t size;
    uint64_t files;
} DkMeasure;

// Total size and file count below a folder (or of one file) without keeping
// a tree. Stays on one device.
DkMeasure dk_measure(const char *path);

// ---- Hashing and duplicates -----------------------------------------------

// SHA-256 of the first `limit` bytes of each file (limit 0 = whole file),
// several files at a time. Writes 32 bytes per path to `digests` and a flag
// per path to `ok` (either may be NULL). Returns how many succeeded.
size_t dk_hash_files(const char *const *paths, size_t count, uint64_t limit,
                     uint8_t *digests, bool *ok);

typedef struct DkDupJob DkDupJob;
typedef struct DkDupResult DkDupResult;

// Finds files with the same content among `count` candidates. Compares size,
// then a hash of the first 64 KB, then the whole file. Runs in the background.
DkDupJob *dk_dupes_start(const char *const *paths, const int64_t *sizes, size_t count);
// Files hashed so far and files to hash. `total` can grow once, when the
// full-file pass starts. Returns true once the search has ended and
// dk_dupes_finish will not block.
bool dk_dupes_progress(const DkDupJob *job, uint64_t *done, uint64_t *total);
void dk_dupes_cancel(const DkDupJob *job);
// Waits, frees `job` and returns the groups (none after a cancel).
DkDupResult *dk_dupes_finish(DkDupJob *job);
// Groups come most wasted space first. Each lists indices into the input
// arrays, in ascending order, at least two per group.
size_t dk_dupes_group_count(const DkDupResult *result);
const uint32_t *dk_dupes_group(const DkDupResult *result, size_t group, size_t *count);
void dk_dupes_free(DkDupResult *result);

// ---- Scan history diff ----------------------------------------------------

typedef struct DkDiff DkDiff;

typedef struct DkChange {
    const char *path; // relative folder path from the snapshot
    int64_t before; // 0 when new
    int64_t after; // 0 when gone
} DkChange;

// Compares two snapshots (folder path -> size). Keeps changes of at least
// `minimum` bytes, largest absolute change first, at most `limit`. With
// leaf_only a folder is dropped when one of its subfolders changed the same
// way by at least 70% as much.
DkDiff *dk_diff(const char *const *old_paths, const int64_t *old_sizes, size_t old_count,
                const char *const *new_paths, const int64_t *new_sizes, size_t new_count,
                bool leaf_only, int64_t minimum, size_t limit);
size_t dk_diff_count(const DkDiff *diff);
DkChange dk_diff_at(const DkDiff *diff, size_t index);
void dk_diff_free(DkDiff *diff);

#ifdef __cplusplus
}
#endif

#endif
