//! Pattern-based smart finds: the one pass over the home folder that looks for
//! rebuildable project folders, installers and large forgotten files. The
//! path-based rules (caches, logs, backups...) are lookups the Swift side does
//! directly on its tree.

use crate::scan::{KIND_DIRECTORY, KIND_FILE, KIND_PACKAGE};
use crate::tree::Tree;

pub const REBUILDABLE: u8 = 0;
pub const INSTALLERS: u8 = 1;
pub const FORGOTTEN: u8 = 2;

const REBUILD_NAMES: &[&str] = &["node_modules", ".venv", "venv", "Pods", ".build", ".next", ".nuxt", ".turbo", ".parcel-cache"];
const INSTALLER_EXTS: &[&str] = &["dmg", "pkg", "mpkg", "xip", "iso"];
const REBUILD_MIN: i64 = 20_000_000;
const INSTALLER_MIN: i64 = 10_000_000;
const FORGOTTEN_MIN: i64 = 500_000_000;
const YEAR: i64 = 365 * 86_400;

pub struct Find {
    pub kind: u8,
    pub index: u32,
}

/// Walks the home folder when the scan covers it, otherwise the scanned
/// folder itself (a project folder scan should still find its node_modules).
/// `now` is seconds since 1970.
pub fn pattern_finds(tree: &Tree, home: &str, now: i64) -> Vec<Find> {
    let mut out = Vec::new();
    if tree.nodes.is_empty() {
        return out;
    }
    let start = tree.find(home).unwrap_or(0);
    let library = format!("{}/Library", home.trim_end_matches('/'));
    let in_library = |i: usize| {
        let p = tree.path(i);
        p == library || p.starts_with(&(library.clone() + "/"))
    };
    let year_ago = now - YEAR;

    let mut stack: Vec<usize> = tree.children(start).collect();
    while let Some(i) = stack.pop() {
        let n = &tree.nodes[i];
        let name = tree.name(i);
        match n.kind {
            KIND_DIRECTORY if REBUILD_NAMES.contains(&name) => {
                if n.size >= REBUILD_MIN && !in_library(i) {
                    out.push(Find { kind: REBUILDABLE, index: i as u32 });
                }
            }
            KIND_PACKAGE => {}
            KIND_FILE => {
                let ext = crate::category::extension(name.as_bytes())
                    .map(|e| String::from_utf8_lossy(e).to_ascii_lowercase())
                    .unwrap_or_default();
                if INSTALLER_EXTS.contains(&ext.as_str()) && n.size >= INSTALLER_MIN {
                    out.push(Find { kind: INSTALLERS, index: i as u32 });
                } else if n.size >= FORGOTTEN_MIN && n.modified > 0 && n.modified < year_ago && !in_library(i) {
                    out.push(Find { kind: FORGOTTEN, index: i as u32 });
                }
            }
            KIND_DIRECTORY if name != ".Trash" => stack.extend(tree.children(i)),
            _ => {}
        }
    }
    out.sort_by(|a, b| a.kind.cmp(&b.kind).then(tree.nodes[b.index as usize].size.cmp(&tree.nodes[a.index as usize].size)));
    out
}
