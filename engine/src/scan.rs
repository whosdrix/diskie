//! The parallel disk walk.
//!
//! Each folder is listed with `getattrlistbulk(2)`, which returns names, types,
//! allocated sizes, dates and inode numbers for a whole batch of entries in one
//! system call: no `stat` per file. Subfolders are walked in parallel on a
//! rayon pool, and every folder's result is folded into its parent when the
//! folder is done, so sizes, file counts and per-category totals come out
//! already summed.
//!
//! Counting rules match the Swift scanner this replaces:
//! - sizes are allocated bytes (what the file takes on disk), not lengths;
//! - a hard-linked file counts once, the first time it is seen;
//! - a folder's own allocation counts as "System & data";
//! - symbolic links are not followed;
//! - other devices are skipped unless `cross_devices` is set;
//! - paths in `prune` are left out entirely.

use crate::category;
use rayon::prelude::*;
use std::collections::HashSet;
use std::ffi::CString;
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU64, Ordering};
use std::sync::Mutex;

pub const KIND_FILE: u8 = 0;
pub const KIND_DIRECTORY: u8 = 1;
pub const KIND_PACKAGE: u8 = 2;
pub const KIND_HIDDEN: u8 = 3;
pub const KIND_PURGEABLE: u8 = 4;

/// One scanned item while the walk runs. Flattened by `tree::Tree::from_root`.
pub struct Node {
    pub name: Box<[u8]>,
    pub kind: u8,
    pub category: u8,
    pub size: i64,
    pub file_count: u64,
    pub modified: i64,
    pub children: Vec<Node>,
    /// Bytes per category below a folder; None for files.
    pub cats: Option<Box<[i64; category::COUNT]>>,
}

impl Node {
    fn folder(name: Box<[u8]>, kind: u8, own: i64, modified: i64) -> Node {
        let mut cats = Box::new([0i64; category::COUNT]);
        cats[category::SYSTEM as usize] = own;
        let cat = if kind == KIND_PACKAGE { category::of_name(&name) } else { category::OTHER };
        Node { name, kind, category: cat, size: own, file_count: 0, modified, children: Vec::new(), cats: Some(cats) }
    }

    /// Sorts children largest first and settles a plain folder's colour.
    fn seal(&mut self) {
        self.children.sort_unstable_by_key(|c| std::cmp::Reverse(c.size));
        if self.kind == KIND_DIRECTORY {
            if let Some(cs) = &self.cats {
                // Same tie-break as Swift's dominantCategory: first strictly larger wins.
                let mut best = 0;
                for i in 1..cs.len() {
                    if cs[i] > cs[best] {
                        best = i;
                    }
                }
                self.category = best as u8;
            }
        }
    }

    fn adopt(&mut self, child: Node) {
        self.size += child.size;
        self.file_count += child.file_count;
        if let Some(pc) = self.cats.as_deref_mut() {
            match &child.cats {
                Some(cc) => {
                    for i in 0..pc.len() {
                        pc[i] += cc[i];
                    }
                }
                None => pc[child.category as usize] += child.size,
            }
        }
        self.children.push(child);
    }
}

/// Live counters the caller polls while a scan runs.
#[derive(Default)]
pub struct Progress {
    pub files: AtomicU64,
    pub bytes: AtomicI64,
    pub dirs: AtomicU64,
    pub cancelled: AtomicBool,
    pub path: Mutex<Vec<u8>>,
}

pub struct Options {
    pub root: Vec<u8>,
    pub cross_devices: bool,
    pub prune: HashSet<Vec<u8>>,
}

pub struct Outcome {
    pub root: Node,
    pub unreadable: Vec<Vec<u8>>,
    pub cancelled: bool,
}

struct Ctx<'a> {
    opts: &'a Options,
    progress: &'a Progress,
    root_dev: i32,
    seen_links: Mutex<HashSet<(i32, u64)>>,
    unreadable: Mutex<Vec<Vec<u8>>>,
    /// When set, nodes are not kept: only sizes and counts (for `measure`).
    count_only: bool,
}

// ---- getattrlistbulk ------------------------------------------------------

const ATTR_BIT_MAP_COUNT: u16 = 5;
const ATTR_CMN_NAME: u32 = 0x0000_0001;
const ATTR_CMN_DEVID: u32 = 0x0000_0002;
const ATTR_CMN_OBJTYPE: u32 = 0x0000_0008;
const ATTR_CMN_MODTIME: u32 = 0x0000_0400;
const ATTR_CMN_FILEID: u32 = 0x0200_0000;
const ATTR_CMN_ERROR: u32 = 0x2000_0000;
const ATTR_CMN_RETURNED_ATTRS: u32 = 0x8000_0000;
const ATTR_DIR_MOUNTSTATUS: u32 = 0x0000_0004;
const ATTR_DIR_ALLOCSIZE: u32 = 0x0000_0008;
const ATTR_FILE_LINKCOUNT: u32 = 0x0000_0001;
const ATTR_FILE_ALLOCSIZE: u32 = 0x0000_0004;
const DIR_MNTSTATUS_MNTPOINT: u32 = 0x1;
const FSOPT_NOFOLLOW: u64 = 0x1;
const FSOPT_PACK_INVAL_ATTRS: u64 = 0x8;
const VREG: u32 = 1;
const VDIR: u32 = 2;

#[repr(C)]
struct AttrList {
    bitmapcount: u16,
    reserved: u16,
    commonattr: u32,
    volattr: u32,
    dirattr: u32,
    fileattr: u32,
    forkattr: u32,
}

extern "C" {
    fn getattrlistbulk(dirfd: libc::c_int, attrlist: *mut AttrList, buf: *mut libc::c_void, size: libc::size_t, options: u64) -> libc::c_int;
}

struct Entry {
    name: Box<[u8]>,
    is_dir: bool,
    is_reg: bool,
    dev: i32,
    modified: i64,
    fileid: u64,
    links: u32,
    alloc: i64,
    mountpoint: bool,
    error: bool,
}

#[inline]
fn rd<T: Copy>(buf: &[u8], at: usize) -> T {
    assert!(at + std::mem::size_of::<T>() <= buf.len());
    unsafe { std::ptr::read_unaligned(buf.as_ptr().add(at) as *const T) }
}

/// Lists one folder. Err carries errno when the folder cannot be opened or read.
fn list_dir(path: &[u8]) -> Result<Vec<Entry>, i32> {
    let c = CString::new(path).map_err(|_| libc::EINVAL)?;
    let fd = unsafe { libc::open(c.as_ptr(), libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC) };
    if fd < 0 {
        return Err(std::io::Error::last_os_error().raw_os_error().unwrap_or(libc::EIO));
    }
    let mut al = AttrList {
        bitmapcount: ATTR_BIT_MAP_COUNT,
        reserved: 0,
        commonattr: ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_ERROR | ATTR_CMN_NAME | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FILEID,
        volattr: 0,
        dirattr: ATTR_DIR_MOUNTSTATUS | ATTR_DIR_ALLOCSIZE,
        fileattr: ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE,
        forkattr: 0,
    };
    thread_local! {
        static BUF: std::cell::RefCell<Vec<u8>> = std::cell::RefCell::new(vec![0u8; 256 * 1024]);
    }
    let mut out = Vec::new();
    let result = BUF.with(|cell| {
        let mut buf = cell.borrow_mut();
        loop {
            let n = unsafe {
                getattrlistbulk(fd, &mut al, buf.as_mut_ptr() as *mut _, buf.len(), FSOPT_NOFOLLOW | FSOPT_PACK_INVAL_ATTRS)
            };
            if n < 0 {
                return Err(std::io::Error::last_os_error().raw_os_error().unwrap_or(libc::EIO));
            }
            if n == 0 {
                return Ok(());
            }
            let mut p = 0usize;
            for _ in 0..n {
                let len = rd::<u32>(&buf, p) as usize;
                if len == 0 || p + len > buf.len() {
                    break;
                }
                out.push(parse_entry(&buf[p..p + len]));
                p += len;
            }
        }
    });
    unsafe { libc::close(fd) };
    match result {
        Ok(()) => Ok(out),
        // getattrlistbulk refuses some folders that can still be listed one
        // entry at a time: a folder with read but no search permission, or one
        // the sandbox lets readdir into but not bulk attributes. Do what fts did.
        Err(_) => list_dir_slow(&c),
    }
}

/// readdir + lstat, used only where getattrlistbulk fails. An entry that
/// cannot be stat'ed is kept with size 0.
fn list_dir_slow(path: &CString) -> Result<Vec<Entry>, i32> {
    let errno = || std::io::Error::last_os_error().raw_os_error().unwrap_or(libc::EIO);
    let fd = unsafe { libc::open(path.as_ptr(), libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC) };
    if fd < 0 {
        return Err(errno());
    }
    let dir = unsafe { libc::fdopendir(fd) };
    if dir.is_null() {
        let e = errno();
        unsafe { libc::close(fd) };
        return Err(e);
    }
    let mut out = Vec::new();
    loop {
        let ent = unsafe { libc::readdir(dir) };
        if ent.is_null() {
            break;
        }
        let name = unsafe { std::ffi::CStr::from_ptr((*ent).d_name.as_ptr()) };
        let bytes = name.to_bytes();
        if bytes == b"." || bytes == b".." {
            continue;
        }
        let d_type = unsafe { (*ent).d_type };
        let mut st: libc::stat = unsafe { std::mem::zeroed() };
        let ok = unsafe { libc::fstatat(fd, name.as_ptr(), &mut st, libc::AT_SYMLINK_NOFOLLOW) } == 0;
        let fmt = st.st_mode & libc::S_IFMT;
        let is_dir = if ok { fmt == libc::S_IFDIR } else { d_type == libc::DT_DIR };
        out.push(Entry {
            name: bytes.into(),
            is_dir,
            is_reg: ok && fmt == libc::S_IFREG,
            dev: st.st_dev,
            modified: st.st_mtime,
            fileid: st.st_ino,
            links: st.st_nlink as u32,
            alloc: if ok { st.st_blocks * 512 } else { 0 },
            mountpoint: false,
            // A folder we could not stat is still walked; the walk reports it
            // if it cannot be opened.
            error: !ok && !is_dir,
        });
        // Without a stat the device is unknown; assume the parent's.
        if !ok {
            out.last_mut().unwrap().dev = i32::MIN;
        }
    }
    unsafe { libc::closedir(dir) };
    Ok(out)
}

/// Record layout: length, returned set, then the requested attributes in bit
/// order. Common ones are always present (zero-filled when invalid, thanks to
/// FSOPT_PACK_INVAL_ATTRS); after them come the directory attributes for
/// folders or the file attributes for everything else.
fn parse_entry(e: &[u8]) -> Entry {
    // length(4) returned attribute_set_t(20)
    let ret_common: u32 = rd(e, 4);
    let ret_dir: u32 = rd(e, 12);
    let ret_file: u32 = rd(e, 16);
    let mut p = 24;
    let error: u32 = rd(e, p);
    p += 4;
    let name_ref = p;
    let name_off: i32 = rd(e, p);
    let name_len: u32 = rd(e, p + 4);
    p += 8;
    let dev: i32 = rd(e, p);
    p += 4;
    let objtype: u32 = rd(e, p);
    p += 4;
    let mt_sec: i64 = rd(e, p);
    p += 16;
    let fileid: u64 = rd(e, p);
    p += 8;
    // getattrlistbulk packs directory attributes only for folders and file
    // attributes only for everything else, even with FSOPT_PACK_INVAL_ATTRS.
    let is_dir = objtype == VDIR;
    let (mount, dir_alloc, links, file_alloc) = if is_dir {
        (rd::<u32>(e, p), rd::<i64>(e, p + 4), 0u32, 0i64)
    } else {
        (0u32, 0i64, rd::<u32>(e, p), rd::<i64>(e, p + 4))
    };

    let start = (name_ref as i64 + name_off as i64) as usize;
    let mut end = (start + name_len as usize).min(e.len());
    while end > start && e[end - 1] == 0 {
        end -= 1;
    }
    let name: Box<[u8]> = e.get(start..end).unwrap_or(&[]).into();

    let has = |set: u32, bit: u32| set & bit != 0;
    let alloc = if is_dir {
        if has(ret_dir, ATTR_DIR_ALLOCSIZE) { dir_alloc } else { 0 }
    } else if has(ret_file, ATTR_FILE_ALLOCSIZE) {
        file_alloc
    } else {
        0
    };
    Entry {
        name,
        is_dir,
        is_reg: objtype == VREG,
        dev,
        modified: if has(ret_common, ATTR_CMN_MODTIME) { mt_sec } else { 0 },
        fileid,
        links: if has(ret_file, ATTR_FILE_LINKCOUNT) { links } else { 1 },
        alloc: alloc.max(0),
        mountpoint: is_dir && has(ret_dir, ATTR_DIR_MOUNTSTATUS) && mount & DIR_MNTSTATUS_MNTPOINT != 0,
        error: error != 0,
    }
}

// ---- walk -----------------------------------------------------------------

fn join(parent: &[u8], name: &[u8]) -> Vec<u8> {
    let mut p = Vec::with_capacity(parent.len() + 1 + name.len());
    p.extend_from_slice(parent);
    if parent.last() != Some(&b'/') {
        p.push(b'/');
    }
    p.extend_from_slice(name);
    p
}

struct SubDir {
    path: Vec<u8>,
    name: Box<[u8]>,
    kind: u8,
    own: i64,
    modified: i64,
}

impl Ctx<'_> {
    fn walk(&self, sub: SubDir) -> Node {
        let mut node = Node::folder(sub.name, sub.kind, sub.own, sub.modified);
        if self.progress.cancelled.load(Ordering::Relaxed) {
            return node;
        }
        let d = self.progress.dirs.fetch_add(1, Ordering::Relaxed);
        if d & 0x7F == 0 {
            if let Ok(mut p) = self.progress.path.try_lock() {
                p.clear();
                p.extend_from_slice(&sub.path);
            }
        }
        let entries = match list_dir(&sub.path) {
            Ok(e) => e,
            Err(_) => {
                self.unreadable.lock().unwrap().push(sub.path);
                return node;
            }
        };

        let mut subdirs = Vec::new();
        let mut files = 0u64;
        let mut bytes = 0i64;
        for e in entries {
            if e.is_dir && !e.error {
                let dev_known = e.dev != i32::MIN;
                if !self.opts.cross_devices && ((dev_known && e.dev != self.root_dev) || e.mountpoint) {
                    continue;
                }
                let path = join(&sub.path, &e.name);
                if !self.opts.prune.is_empty() && self.opts.prune.contains(&path) {
                    continue;
                }
                let kind = if category::is_package(&e.name) { KIND_PACKAGE } else { KIND_DIRECTORY };
                subdirs.push(SubDir { path, name: e.name, kind, own: e.alloc, modified: e.modified });
                continue;
            }
            if e.is_dir {
                // A folder we could not read attributes for: keep it visible.
                self.unreadable.lock().unwrap().push(join(&sub.path, &e.name));
                if !self.count_only {
                    let mut f = Node::folder(e.name, KIND_DIRECTORY, 0, 0);
                    f.seal();
                    node.adopt(f);
                }
                continue;
            }
            let mut size = if e.error { 0 } else { e.alloc };
            // A hard-linked file counts once, at its first path.
            if size > 0 && e.is_reg && e.links > 1
                && !self.seen_links.lock().unwrap().insert((e.dev, e.fileid))
            {
                size = 0;
            }
            files += 1;
            bytes += size;
            if self.count_only {
                node.size += size;
                node.file_count += 1;
            } else {
                let cat = category::of_name(&e.name);
                node.adopt(Node {
                    name: e.name,
                    kind: KIND_FILE,
                    category: cat,
                    size,
                    file_count: 1,
                    modified: e.modified,
                    children: Vec::new(),
                    cats: None,
                });
            }
        }
        self.progress.files.fetch_add(files, Ordering::Relaxed);
        self.progress.bytes.fetch_add(bytes, Ordering::Relaxed);

        let kids: Vec<Node> = if subdirs.len() == 1 {
            vec![self.walk(subdirs.pop().unwrap())]
        } else {
            subdirs.into_par_iter().map(|s| self.walk(s)).collect()
        };
        for k in kids {
            if self.count_only {
                node.size += k.size;
                node.file_count += k.file_count;
            } else {
                node.adopt(k);
            }
        }
        if !self.count_only {
            node.seal();
        }
        node
    }
}

fn pool() -> &'static rayon::ThreadPool {
    static POOL: std::sync::OnceLock<rayon::ThreadPool> = std::sync::OnceLock::new();
    POOL.get_or_init(|| {
        // Listing folders is bound by the kernel, not the CPU: measured on an
        // M-series Mac, the walk stops getting faster at 4 to 6 threads and more
        // threads only add system time. DISKIE_SCAN_THREADS overrides this.
        let n = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(8);
        let threads = std::env::var("DISKIE_SCAN_THREADS").ok().and_then(|v| v.parse().ok()).unwrap_or(n.clamp(4, 8));
        rayon::ThreadPoolBuilder::new()
            .num_threads(threads)
            .stack_size(8 << 20)
            .thread_name(|i| format!("diskie-scan-{i}"))
            .build()
            .expect("scan pool")
    })
}

pub fn trim(path: &[u8]) -> Vec<u8> {
    let mut p = path.to_vec();
    while p.len() > 1 && p.last() == Some(&b'/') {
        p.pop();
    }
    p
}

fn lstat(path: &[u8]) -> Option<libc::stat> {
    let c = CString::new(path).ok()?;
    let mut st: libc::stat = unsafe { std::mem::zeroed() };
    (unsafe { libc::lstat(c.as_ptr(), &mut st) } == 0).then_some(st)
}

fn run(opts: &Options, progress: &Progress, count_only: bool) -> Outcome {
    let root_path = trim(&opts.root);
    let st = lstat(&root_path);
    let ctx = Ctx {
        opts,
        progress,
        root_dev: st.map(|s| s.st_dev).unwrap_or(0),
        seen_links: Mutex::new(HashSet::new()),
        unreadable: Mutex::new(Vec::new()),
        count_only,
    };
    let (own, modified) = st.map(|s| (s.st_blocks * 512, s.st_mtime)).unwrap_or((0, 0));
    let root = pool().install(|| {
        ctx.walk(SubDir { path: root_path.clone(), name: root_path.clone().into(), kind: KIND_DIRECTORY, own, modified })
    });
    let mut unreadable = ctx.unreadable.into_inner().unwrap();
    unreadable.sort();
    if let Ok(mut p) = progress.path.lock() {
        *p = root_path;
    }
    Outcome { root, unreadable, cancelled: progress.cancelled.load(Ordering::Relaxed) }
}

/// Walks `opts.root` and returns the whole tree.
pub fn scan(opts: &Options, progress: &Progress) -> Outcome {
    run(opts, progress, false)
}

/// Total allocated bytes and file count below `path`, without keeping a tree.
pub fn measure(path: &[u8]) -> (i64, u64) {
    let opts = Options { root: path.to_vec(), cross_devices: false, prune: HashSet::new() };
    let progress = Progress::default();
    let o = run(&opts, &progress, true);
    (o.root.size, o.root.file_count)
}
