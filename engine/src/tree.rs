//! The finished scan as flat arrays, ready to cross the C boundary.
//!
//! Nodes are stored breadth first, so every folder's children sit next to each
//! other (`first_child .. first_child + child_count`), largest first, and a
//! parent always comes before its children. Index 0 is the scanned folder.

use crate::category;
use crate::scan::{Node, KIND_FILE};
use std::collections::VecDeque;

pub const NO_INDEX: u32 = u32::MAX;

/// One item in a scanned tree. See `DkNode` in include/diskie_engine.h.
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct DkNode {
    /// Allocated bytes, including everything below a folder.
    pub size: i64,
    /// Last modification, seconds since 1970; 0 when unknown.
    pub modified: i64,
    /// Files at or below this item.
    pub file_count: u64,
    /// Index of the parent; NO_INDEX for the root.
    pub parent: u32,
    pub first_child: u32,
    pub child_count: u32,
    /// Byte range of the UTF-8 name in the names buffer (no terminator).
    pub name_offset: u32,
    pub name_len: u32,
    /// Row in the category-size table for folders; NO_INDEX for files.
    pub cat_index: u32,
    /// 0 file, 1 folder, 2 package, 3 hidden space, 4 purgeable space.
    pub kind: u8,
    /// FileCategory raw value.
    pub category: u8,
    pub _reserved: [u8; 6],
}

pub struct Tree {
    pub nodes: Vec<DkNode>,
    pub names: Vec<u8>,
    /// `category::COUNT` values per folder, addressed by `cat_index`.
    pub cats: Vec<i64>,
    pub unreadable: Vec<std::ffi::CString>,
    pub duration: f64,
    pub cancelled: bool,
}

impl Tree {
    pub fn from_root(root: Node) -> Tree {
        let mut nodes: Vec<DkNode> = Vec::new();
        let mut names: Vec<u8> = Vec::new();
        let mut cats: Vec<i64> = Vec::new();
        let mut queue: VecDeque<(Node, u32)> = VecDeque::new();
        queue.push_back((root, NO_INDEX));
        // Children of the node at `index` get placed when it is popped, so the
        // node itself is pushed with a slot reserved first.
        nodes.push(blank());
        let mut slot_of_next = 0u32;
        let mut next_free = 1u32;
        while let Some((mut n, parent)) = queue.pop_front() {
            let me = slot_of_next;
            slot_of_next += 1;
            let kids = std::mem::take(&mut n.children);
            let first = next_free;
            next_free += kids.len() as u32;
            nodes.resize(next_free as usize, blank());

            let name_offset = names.len() as u32;
            let name = String::from_utf8_lossy(&n.name);
            names.extend_from_slice(name.as_bytes());
            let cat_index = match &n.cats {
                Some(cs) => {
                    let i = (cats.len() / category::COUNT) as u32;
                    cats.extend_from_slice(&cs[..]);
                    i
                }
                None => NO_INDEX,
            };
            nodes[me as usize] = DkNode {
                size: n.size,
                modified: n.modified,
                file_count: n.file_count,
                parent,
                first_child: if kids.is_empty() { NO_INDEX } else { first },
                child_count: kids.len() as u32,
                name_offset,
                name_len: name.len() as u32,
                cat_index,
                kind: n.kind,
                category: n.category,
                _reserved: [0; 6],
            };
            for k in kids {
                queue.push_back((k, me));
            }
        }
        Tree { nodes, names, cats, unreadable: Vec::new(), duration: 0.0, cancelled: false }
    }

    pub fn name(&self, i: usize) -> &str {
        let n = &self.nodes[i];
        let b = &self.names[n.name_offset as usize..(n.name_offset + n.name_len) as usize];
        // Names were written from String::from_utf8_lossy, so this cannot fail.
        std::str::from_utf8(b).unwrap_or("")
    }

    pub fn children(&self, i: usize) -> std::ops::Range<usize> {
        let n = &self.nodes[i];
        if n.child_count == 0 {
            return 0..0;
        }
        n.first_child as usize..(n.first_child + n.child_count) as usize
    }

    pub fn path(&self, mut i: usize) -> String {
        let mut parts = Vec::new();
        loop {
            parts.push(self.name(i));
            let p = self.nodes[i].parent;
            if p == NO_INDEX {
                break;
            }
            i = p as usize;
        }
        parts.reverse();
        let mut s = String::from(parts[0]);
        for p in &parts[1..] {
            if !s.ends_with('/') {
                s.push('/');
            }
            s.push_str(p);
        }
        s
    }

    /// Finds a node by absolute path, walking down from the root.
    pub fn find(&self, target: &str) -> Option<usize> {
        let root = self.name(0);
        if target == root {
            return Some(0);
        }
        let rest = if root == "/" { target.strip_prefix('/')? } else { target.strip_prefix(root)?.strip_prefix('/')? };
        let mut i = 0usize;
        for comp in rest.split('/').filter(|c| !c.is_empty()) {
            i = self.children(i).find(|&c| self.name(c) == comp)?;
        }
        Some(i)
    }

    pub fn is_file(&self, i: usize) -> bool {
        self.nodes[i].kind == KIND_FILE
    }
}

fn blank() -> DkNode {
    DkNode {
        size: 0,
        modified: 0,
        file_count: 0,
        parent: NO_INDEX,
        first_child: NO_INDEX,
        child_count: 0,
        name_offset: 0,
        name_len: 0,
        cat_index: NO_INDEX,
        kind: 0,
        category: 0,
        _reserved: [0; 6],
    }
}
