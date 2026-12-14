//! Diskie's engine. The C interface below is described for callers in
//! include/diskie_engine.h; keep the two in step.
//!
//! Ownership: every `*_start`/`dk_diff` call returns an object the caller owns
//! and must hand back to the matching `*_finish`/`*_free` exactly once. Strings
//! passed in are borrowed for the length of the call only. Pointers returned by
//! accessors stay valid until the object they came from is freed.
//!
//! Safety, for every `unsafe extern "C"` function here: pointer arguments must
//! be null or valid for the call as the header describes, C strings must be
//! NUL-terminated, and objects must come from this engine and not be used
//! after they are freed. The per-function rules live in the header.
#![allow(clippy::missing_safety_doc)]

pub mod category;
pub mod diff;
pub mod finds;
pub mod hash;
pub mod scan;
pub mod tree;

use std::ffi::{c_char, CStr, CString};
use std::sync::atomic::Ordering;
use std::sync::Arc;
use std::thread::JoinHandle;
use std::time::Instant;

pub use tree::{DkNode, Tree};

unsafe fn bytes<'a>(p: *const c_char) -> &'a [u8] {
    if p.is_null() {
        &[]
    } else {
        CStr::from_ptr(p).to_bytes()
    }
}

unsafe fn byte_list(p: *const *const c_char, n: usize) -> Vec<Vec<u8>> {
    if p.is_null() || n == 0 {
        return Vec::new();
    }
    std::slice::from_raw_parts(p, n).iter().map(|&s| bytes(s).to_vec()).collect()
}

/// Runs a scan with the given options and flattens the result.
pub fn scan_tree(opts: &scan::Options, progress: &scan::Progress) -> Tree {
    let start = Instant::now();
    let out = scan::scan(opts, progress);
    let mut t = Tree::from_root(out.root);
    t.unreadable = out
        .unreadable
        .into_iter()
        .map(|mut p| {
            p.retain(|&b| b != 0);
            CString::new(p).unwrap_or_default()
        })
        .collect();
    t.cancelled = out.cancelled;
    t.duration = start.elapsed().as_secs_f64();
    t
}

// ---- scan -----------------------------------------------------------------

pub struct DkScan {
    progress: Arc<scan::Progress>,
    worker: Option<JoinHandle<Tree>>,
}

#[repr(C)]
pub struct DkProgress {
    pub files: u64,
    pub bytes: i64,
    pub folders: u64,
    pub finished: bool,
}

#[no_mangle]
pub unsafe extern "C" fn dk_scan_start(path: *const c_char, cross_devices: bool, prune: *const *const c_char, prune_count: usize) -> *mut DkScan {
    let opts = scan::Options {
        root: bytes(path).to_vec(),
        cross_devices,
        prune: byte_list(prune, prune_count).into_iter().map(|p| scan::trim(&p)).collect(),
    };
    let progress = Arc::new(scan::Progress::default());
    let p2 = progress.clone();
    let worker = std::thread::Builder::new()
        .name("diskie-scan".into())
        .spawn(move || scan_tree(&opts, &p2))
        .expect("scan thread");
    Box::into_raw(Box::new(DkScan { progress, worker: Some(worker) }))
}

#[no_mangle]
pub unsafe extern "C" fn dk_scan_poll(scan: *const DkScan, out: *mut DkProgress) {
    let (Some(s), Some(out)) = (scan.as_ref(), out.as_mut()) else { return };
    *out = DkProgress {
        files: s.progress.files.load(Ordering::Relaxed),
        bytes: s.progress.bytes.load(Ordering::Relaxed),
        folders: s.progress.dirs.load(Ordering::Relaxed),
        finished: s.worker.as_ref().is_none_or(|w| w.is_finished()),
    };
}

/// Copies the folder being read into `buf` (NUL-terminated, cut to fit) and
/// returns its full length in bytes.
#[no_mangle]
pub unsafe extern "C" fn dk_scan_current_path(scan: *const DkScan, buf: *mut c_char, cap: usize) -> usize {
    let Some(s) = scan.as_ref() else { return 0 };
    let p = s.progress.path.lock().map(|p| p.clone()).unwrap_or_default();
    if !buf.is_null() && cap > 0 {
        let n = p.len().min(cap - 1);
        std::ptr::copy_nonoverlapping(p.as_ptr() as *const c_char, buf, n);
        *buf.add(n) = 0;
    }
    p.len()
}

#[no_mangle]
pub unsafe extern "C" fn dk_scan_cancel(scan: *const DkScan) {
    if let Some(s) = scan.as_ref() {
        s.progress.cancelled.store(true, Ordering::Relaxed);
    }
}

/// Waits for the scan, frees it and returns the tree (never NULL for a
/// non-NULL scan). A cancelled scan returns a partial tree with
/// `dk_tree_cancelled` true.
#[no_mangle]
pub unsafe extern "C" fn dk_scan_finish(scan: *mut DkScan) -> *mut Tree {
    if scan.is_null() {
        return std::ptr::null_mut();
    }
    let mut s = Box::from_raw(scan);
    let tree = s.worker.take().map(|w| w.join().expect("scan thread"));
    Box::into_raw(Box::new(tree.unwrap_or_else(|| Tree::from_root(scan::Node {
        name: Box::new([]),
        kind: scan::KIND_DIRECTORY,
        category: category::OTHER,
        size: 0,
        file_count: 0,
        modified: 0,
        children: Vec::new(),
        cats: None,
    }))))
}

// ---- tree -----------------------------------------------------------------

#[no_mangle]
pub extern "C" fn dk_category_count() -> u32 {
    category::COUNT as u32
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_count(t: *const Tree) -> usize {
    t.as_ref().map_or(0, |t| t.nodes.len())
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_nodes(t: *const Tree) -> *const DkNode {
    t.as_ref().map_or(std::ptr::null(), |t| t.nodes.as_ptr())
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_names(t: *const Tree) -> *const u8 {
    t.as_ref().map_or(std::ptr::null(), |t| t.names.as_ptr())
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_category_sizes(t: *const Tree) -> *const i64 {
    t.as_ref().map_or(std::ptr::null(), |t| t.cats.as_ptr())
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_unreadable_count(t: *const Tree) -> usize {
    t.as_ref().map_or(0, |t| t.unreadable.len())
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_unreadable_at(t: *const Tree, i: usize) -> *const c_char {
    t.as_ref().and_then(|t| t.unreadable.get(i)).map_or(std::ptr::null(), |s| s.as_ptr())
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_duration(t: *const Tree) -> f64 {
    t.as_ref().map_or(0.0, |t| t.duration)
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_cancelled(t: *const Tree) -> bool {
    t.as_ref().is_some_and(|t| t.cancelled)
}

#[no_mangle]
pub unsafe extern "C" fn dk_tree_free(t: *mut Tree) {
    if !t.is_null() {
        drop(Box::from_raw(t));
    }
}

#[repr(C)]
pub struct DkFind {
    pub kind: u8,
    pub _reserved: [u8; 3],
    pub index: u32,
}

/// Writes up to `cap` finds into `out` and returns how many there are in all.
#[no_mangle]
pub unsafe extern "C" fn dk_tree_pattern_finds(t: *const Tree, home: *const c_char, now: i64, out: *mut DkFind, cap: usize) -> usize {
    let Some(t) = t.as_ref() else { return 0 };
    let home = String::from_utf8_lossy(bytes(home));
    let found = finds::pattern_finds(t, &home, now);
    if !out.is_null() {
        for (i, f) in found.iter().take(cap).enumerate() {
            *out.add(i) = DkFind { kind: f.kind, _reserved: [0; 3], index: f.index };
        }
    }
    found.len()
}

// ---- measure --------------------------------------------------------------

#[repr(C)]
pub struct DkMeasure {
    pub size: i64,
    pub files: u64,
}

#[no_mangle]
pub unsafe extern "C" fn dk_measure(path: *const c_char) -> DkMeasure {
    let (size, files) = scan::measure(bytes(path));
    DkMeasure { size, files }
}

// ---- hashing --------------------------------------------------------------

/// SHA-256 of the first `limit` bytes (0 = whole file) of each path, in
/// parallel. Writes 32 bytes per path to `digests` and a success flag per
/// path to `ok`. Returns how many succeeded.
#[no_mangle]
pub unsafe extern "C" fn dk_hash_files(paths: *const *const c_char, n: usize, limit: u64, digests: *mut u8, ok: *mut bool) -> usize {
    let list = byte_list(paths, n);
    let res = hash::hash_files(&list, limit);
    let mut good = 0;
    for (i, r) in res.iter().enumerate() {
        if !ok.is_null() {
            *ok.add(i) = r.is_some();
        }
        if let Some(d) = r {
            good += 1;
            if !digests.is_null() {
                std::ptr::copy_nonoverlapping(d.as_ptr(), digests.add(i * 32), 32);
            }
        }
    }
    good
}

pub struct DkDupJob {
    progress: Arc<hash::DupProgress>,
    worker: Option<JoinHandle<Vec<Vec<u32>>>>,
}

pub struct DkDupResult {
    groups: Vec<Vec<u32>>,
}

#[no_mangle]
pub unsafe extern "C" fn dk_dupes_start(paths: *const *const c_char, sizes: *const i64, n: usize) -> *mut DkDupJob {
    let list = byte_list(paths, n);
    let sizes: Vec<i64> = if sizes.is_null() { vec![0; n] } else { std::slice::from_raw_parts(sizes, n).to_vec() };
    let files: Vec<(Vec<u8>, i64)> = list.into_iter().zip(sizes).collect();
    let progress = Arc::new(hash::DupProgress::default());
    let p2 = progress.clone();
    let worker = std::thread::Builder::new()
        .name("diskie-dupes".into())
        .spawn(move || hash::find_duplicates(&files, &p2))
        .expect("dupes thread");
    Box::into_raw(Box::new(DkDupJob { progress, worker: Some(worker) }))
}

/// Returns true once the search has ended and dk_dupes_finish will not block.
#[no_mangle]
pub unsafe extern "C" fn dk_dupes_progress(job: *const DkDupJob, done: *mut u64, total: *mut u64) -> bool {
    let Some(j) = job.as_ref() else { return true };
    if let Some(d) = done.as_mut() {
        *d = j.progress.done.load(Ordering::Relaxed);
    }
    if let Some(t) = total.as_mut() {
        *t = j.progress.total.load(Ordering::Relaxed);
    }
    j.worker.as_ref().is_none_or(|w| w.is_finished())
}

#[no_mangle]
pub unsafe extern "C" fn dk_dupes_cancel(job: *const DkDupJob) {
    if let Some(j) = job.as_ref() {
        j.progress.cancelled.store(true, Ordering::Relaxed);
    }
}

/// Waits for the search, frees the job and returns the groups (empty when cancelled).
#[no_mangle]
pub unsafe extern "C" fn dk_dupes_finish(job: *mut DkDupJob) -> *mut DkDupResult {
    if job.is_null() {
        return std::ptr::null_mut();
    }
    let mut j = Box::from_raw(job);
    let groups = j.worker.take().map(|w| w.join().expect("dupes thread")).unwrap_or_default();
    Box::into_raw(Box::new(DkDupResult { groups }))
}

#[no_mangle]
pub unsafe extern "C" fn dk_dupes_group_count(r: *const DkDupResult) -> usize {
    r.as_ref().map_or(0, |r| r.groups.len())
}

#[no_mangle]
pub unsafe extern "C" fn dk_dupes_group(r: *const DkDupResult, g: usize, len: *mut usize) -> *const u32 {
    let group = r.as_ref().and_then(|r| r.groups.get(g));
    if let Some(l) = len.as_mut() {
        *l = group.map_or(0, |v| v.len());
    }
    group.map_or(std::ptr::null(), |v| v.as_ptr())
}

#[no_mangle]
pub unsafe extern "C" fn dk_dupes_free(r: *mut DkDupResult) {
    if !r.is_null() {
        drop(Box::from_raw(r));
    }
}

// ---- diff -----------------------------------------------------------------

pub struct DkDiff {
    changes: Vec<diff::Change>,
    paths: Vec<CString>,
}

#[repr(C)]
pub struct DkChange {
    pub path: *const c_char,
    pub before: i64,
    pub after: i64,
}

unsafe fn pairs(p: *const *const c_char, s: *const i64, n: usize) -> Vec<(String, i64)> {
    let list = byte_list(p, n);
    let sizes = if s.is_null() || n == 0 { &[][..] } else { std::slice::from_raw_parts(s, n) };
    list.into_iter().zip(sizes.iter().copied()).map(|(p, s)| (String::from_utf8_lossy(&p).into_owned(), s)).collect()
}

#[no_mangle]
pub unsafe extern "C" fn dk_diff(
    old_paths: *const *const c_char,
    old_sizes: *const i64,
    old_count: usize,
    new_paths: *const *const c_char,
    new_sizes: *const i64,
    new_count: usize,
    leaf_only: bool,
    minimum: i64,
    limit: usize,
) -> *mut DkDiff {
    let old = pairs(old_paths, old_sizes, old_count);
    let new = pairs(new_paths, new_sizes, new_count);
    let changes = diff::diff(&old, &new, leaf_only, minimum, limit);
    let paths = changes.iter().map(|c| CString::new(c.path.replace('\0', "")).unwrap_or_default()).collect();
    Box::into_raw(Box::new(DkDiff { changes, paths }))
}

#[no_mangle]
pub unsafe extern "C" fn dk_diff_count(d: *const DkDiff) -> usize {
    d.as_ref().map_or(0, |d| d.changes.len())
}

#[no_mangle]
pub unsafe extern "C" fn dk_diff_at(d: *const DkDiff, i: usize) -> DkChange {
    match d.as_ref().and_then(|d| d.changes.get(i).map(|c| (c, &d.paths[i]))) {
        Some((c, p)) => DkChange { path: p.as_ptr(), before: c.before, after: c.after },
        None => DkChange { path: std::ptr::null(), before: 0, after: 0 },
    }
}

#[no_mangle]
pub unsafe extern "C" fn dk_diff_free(d: *mut DkDiff) {
    if !d.is_null() {
        drop(Box::from_raw(d));
    }
}
