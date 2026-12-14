//! Content hashing and the duplicate search.
//!
//! SHA-256 comes from CommonCrypto (part of libSystem), which uses the CPU's
//! SHA instructions, so no hashing crate is needed. Files are read with the
//! page cache bypassed (F_NOCACHE) so a duplicate search does not push the
//! user's working set out of memory, and many files are read at once.

use rayon::prelude::*;
use std::collections::HashMap;
use std::ffi::CString;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

pub type Digest = [u8; 32];

#[repr(C)]
struct ShaCtx([u64; 16]); // CC_SHA256_CTX is 104 bytes

extern "C" {
    fn CC_SHA256_Init(c: *mut ShaCtx) -> i32;
    fn CC_SHA256_Update(c: *mut ShaCtx, data: *const u8, len: u32) -> i32;
    fn CC_SHA256_Final(md: *mut u8, c: *mut ShaCtx) -> i32;
}

const CHUNK: usize = 1 << 20;
pub const HEAD: u64 = 64 * 1024;

/// SHA-256 of the first `limit` bytes of a file (0 = whole file). None when the
/// file cannot be opened or read.
pub fn hash_file(path: &[u8], limit: u64) -> Option<Digest> {
    hash_file_ex(path, limit).map(|(d, _)| d)
}

/// Like `hash_file`, and also says whether the whole file was read. Sizes in a
/// scan are allocated bytes, and a compressed file can be longer than it is on
/// disk, so "small enough" is decided by reaching the end, not by size.
pub fn hash_file_ex(path: &[u8], limit: u64) -> Option<(Digest, bool)> {
    let c = CString::new(path).ok()?;
    let fd = unsafe { libc::open(c.as_ptr(), libc::O_RDONLY | libc::O_NOFOLLOW | libc::O_CLOEXEC) };
    if fd < 0 {
        return None;
    }
    if limit == 0 || limit > HEAD {
        unsafe { libc::fcntl(fd, libc::F_NOCACHE, 1) };
    }
    let mut ctx = ShaCtx([0; 16]);
    unsafe { CC_SHA256_Init(&mut ctx) };
    let mut remaining = if limit == 0 { u64::MAX } else { limit };
    let mut buf = vec![0u8; CHUNK.min(remaining as usize)];
    let mut ok = true;
    let mut complete = false;
    while remaining > 0 {
        let want = (buf.len() as u64).min(remaining) as usize;
        let n = unsafe { libc::read(fd, buf.as_mut_ptr() as *mut _, want) };
        if n < 0 {
            if std::io::Error::last_os_error().raw_os_error() == Some(libc::EINTR) {
                continue;
            }
            ok = false;
            break;
        }
        if n == 0 {
            complete = true;
            break;
        }
        unsafe { CC_SHA256_Update(&mut ctx, buf.as_ptr(), n as u32) };
        remaining -= n as u64;
    }
    if ok && !complete && limit != 0 {
        // Read exactly `limit` bytes: the file is complete only if nothing follows.
        let mut probe = 0u8;
        complete = unsafe { libc::pread(fd, &mut probe as *mut u8 as *mut _, 1, limit as libc::off_t) } == 0;
    }
    unsafe { libc::close(fd) };
    let mut out = [0u8; 32];
    unsafe { CC_SHA256_Final(out.as_mut_ptr(), &mut ctx) };
    ok.then_some((out, complete || limit == 0))
}

/// Hashes many files at once.
pub fn hash_files(paths: &[Vec<u8>], limit: u64) -> Vec<Option<Digest>> {
    io_pool().install(|| paths.par_iter().map(|p| hash_file(p, limit)).collect())
}

fn io_pool() -> &'static rayon::ThreadPool {
    static POOL: std::sync::OnceLock<rayon::ThreadPool> = std::sync::OnceLock::new();
    POOL.get_or_init(|| {
        let n = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(8);
        rayon::ThreadPoolBuilder::new()
            .num_threads(n.clamp(4, 16))
            .thread_name(|i| format!("diskie-hash-{i}"))
            .build()
            .expect("hash pool")
    })
}

#[derive(Default)]
pub struct DupProgress {
    pub done: AtomicU64,
    pub total: AtomicU64,
    pub cancelled: AtomicBool,
}

/// Groups files with identical content. `files` are (path, size) pairs; each
/// returned group lists indices into `files`, in input order, and has at least
/// two members. Files are compared by size, then by a hash of their first
/// 64 KB, and only then hashed in full.
pub fn find_duplicates(files: &[(Vec<u8>, i64)], progress: &DupProgress) -> Vec<Vec<u32>> {
    let mut by_size: HashMap<i64, Vec<u32>> = HashMap::new();
    for (i, (_, size)) in files.iter().enumerate() {
        by_size.entry(*size).or_default().push(i as u32);
    }
    let candidates: Vec<u32> = by_size.values().filter(|v| v.len() > 1).flatten().copied().collect();
    progress.total.store(candidates.len() as u64, Ordering::Relaxed);

    let cancelled = || progress.cancelled.load(Ordering::Relaxed);
    let hash_all = |list: &[u32], limit: u64| -> Vec<(u32, Option<(Digest, bool)>)> {
        io_pool().install(|| {
            list.par_iter()
                .map(|&i| {
                    let h = if cancelled() { None } else { hash_file_ex(&files[i as usize].0, limit) };
                    progress.done.fetch_add(1, Ordering::Relaxed);
                    (i, h)
                })
                .collect()
        })
    };

    // Pass 1: first 64 KB.
    let mut by_head: HashMap<(i64, Digest, bool), Vec<u32>> = HashMap::new();
    for (i, h) in hash_all(&candidates, HEAD) {
        if let Some((h, complete)) = h {
            by_head.entry((files[i as usize].1, h, complete)).or_default().push(i);
        }
    }
    if cancelled() {
        return Vec::new();
    }

    // Pass 2: whole file, only where the head matched and the file goes on
    // past the head.
    let mut groups: Vec<Vec<u32>> = Vec::new();
    let mut need_full: Vec<u32> = Vec::new();
    for ((_, _, complete), list) in by_head.into_iter().filter(|(_, v)| v.len() > 1) {
        if complete {
            groups.push(list);
        } else {
            need_full.extend(list);
        }
    }
    progress.total.fetch_add(need_full.len() as u64, Ordering::Relaxed);
    let mut by_full: HashMap<(i64, Digest), Vec<u32>> = HashMap::new();
    for (i, h) in hash_all(&need_full, 0) {
        if let Some((h, _)) = h {
            by_full.entry((files[i as usize].1, h)).or_default().push(i);
        }
    }
    if cancelled() {
        return Vec::new();
    }
    groups.extend(by_full.into_values().filter(|v| v.len() > 1));
    for g in &mut groups {
        g.sort_unstable();
    }
    // Most wasted space first.
    groups.sort_by_key(|g| std::cmp::Reverse(files[g[0] as usize].1 * (g.len() as i64 - 1)));
    groups
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn write(dir: &std::path::Path, name: &str, data: &[u8]) -> (Vec<u8>, i64) {
        let p = dir.join(name);
        std::fs::File::create(&p).unwrap().write_all(data).unwrap();
        (p.to_str().unwrap().as_bytes().to_vec(), data.len() as i64)
    }

    #[test]
    fn finds_only_true_duplicates() {
        let dir = std::env::temp_dir().join(format!("diskie-dupes-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let big: Vec<u8> = (0..300_000u32).map(|i| (i * 7 % 251) as u8).collect();
        let mut tail = big.clone();
        *tail.last_mut().unwrap() ^= 1; // same size, same head, different end
        let files = vec![
            write(&dir, "a", &big),
            write(&dir, "b", &big),
            write(&dir, "c", &tail),
            write(&dir, "d", b"small"),
            write(&dir, "e", b"small"),
            write(&dir, "f", b"other"),
        ];
        let groups = find_duplicates(&files, &DupProgress::default());
        std::fs::remove_dir_all(&dir).ok();
        assert_eq!(groups, vec![vec![0, 1], vec![3, 4]]);
    }

    #[test]
    fn hash_matches_known_value() {
        let dir = std::env::temp_dir().join(format!("diskie-hash-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let (p, _) = write(&dir, "abc", b"abc");
        let d = hash_file(&p, 0).unwrap();
        std::fs::remove_dir_all(&dir).ok();
        let hex: String = d.iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(hex, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    }
}
