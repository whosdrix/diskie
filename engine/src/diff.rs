//! "What changed": compares two scan snapshots (folder path -> size).

use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq)]
pub struct Change {
    pub path: String,
    pub before: i64,
    pub after: i64,
}

impl Change {
    pub fn delta(&self) -> i64 {
        self.after - self.before
    }
}

/// Biggest changes between two snapshots, largest absolute change first, at
/// most `limit`. With `leaf_only`, a folder is left out when one of its
/// subfolders changed the same way by at least 70% as much, so the list
/// points at where the change happened rather than every folder above it.
pub fn diff(old: &[(String, i64)], new: &[(String, i64)], leaf_only: bool, minimum: i64, limit: usize) -> Vec<Change> {
    let mut map: HashMap<&str, (i64, i64)> = HashMap::with_capacity(old.len().max(new.len()));
    for (p, s) in old {
        map.entry(p.as_str()).or_default().0 = *s;
    }
    for (p, s) in new {
        map.entry(p.as_str()).or_default().1 = *s;
    }
    let mut all: Vec<Change> = map
        .into_iter()
        .filter(|(_, (b, a))| (a - b).abs() >= minimum)
        .map(|(p, (before, after))| Change { path: p.to_string(), before, after })
        .collect();

    if leaf_only {
        // Sorted by path, all paths that start with "a/b/" form one run, found by
        // binary search, so each folder only looks at its own descendants.
        all.sort_by(|a, b| a.path.cmp(&b.path));
        let keep: Vec<bool> = (0..all.len())
            .map(|i| {
                let c = &all[i];
                let prefix = format!("{}/", c.path);
                let start = all.partition_point(|x| x.path.as_str() < prefix.as_str());
                let d = c.delta();
                let explained = all[start..]
                    .iter()
                    .take_while(|o| o.path.starts_with(&prefix))
                    .any(|o| o.delta().signum() == d.signum() && (o.delta().abs() as f64) >= (d.abs() as f64) * 0.7);
                !explained
            })
            .collect();
        let mut k = keep.into_iter();
        all.retain(|_| k.next().unwrap());
    }
    all.sort_by(|a, b| b.delta().abs().cmp(&a.delta().abs()).then_with(|| a.path.cmp(&b.path)));
    all.truncate(limit);
    all
}

#[cfg(test)]
mod tests {
    use super::*;
    fn s(v: &[(&str, i64)]) -> Vec<(String, i64)> {
        v.iter().map(|(p, n)| (p.to_string(), *n)).collect()
    }
    #[test]
    fn leaf_only_drops_explained_parents() {
        let old = s(&[("a", 100), ("a/b", 50), ("a/b0", 10), ("c", 5)]);
        let new = s(&[("a", 200), ("a/b", 140), ("a/b0", 10), ("d", 30)]);
        let all = diff(&old, &new, false, 1, 300);
        assert_eq!(all.len(), 4);
        let leaf = diff(&old, &new, true, 1, 300);
        let paths: Vec<_> = leaf.iter().map(|c| c.path.as_str()).collect();
        assert_eq!(paths, vec!["a/b", "d", "c"]);
    }
}
