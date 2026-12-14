//! Times the engine on a folder: `diskie-bench <path> [--runs N] [--cross] [--measure]`.
//! Prints one line per run: seconds, files, allocated bytes, nodes, unreadable.

use diskie_engine::{scan, scan_tree};
use std::collections::HashSet;
use std::time::Instant;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let Some(path) = args.get(1) else {
        eprintln!("usage: diskie-bench <path> [--runs N] [--cross] [--measure]");
        std::process::exit(2);
    };
    let runs = args.iter().position(|a| a == "--runs").and_then(|i| args.get(i + 1)).and_then(|n| n.parse().ok()).unwrap_or(3);
    let cross = args.iter().any(|a| a == "--cross");
    let measure_only = args.iter().any(|a| a == "--measure");
    let prune: HashSet<Vec<u8>> = if path == "/" {
        ["/System/Volumes", "/Volumes", "/dev", "/net", "/home", "/automount"].iter().map(|s| s.as_bytes().to_vec()).collect()
    } else {
        HashSet::new()
    };
    for _ in 0..runs {
        let t = Instant::now();
        if measure_only {
            let (size, files) = scan::measure(path.as_bytes());
            println!("{:.3}s files={} bytes={}", t.elapsed().as_secs_f64(), files, size);
            continue;
        }
        let opts = scan::Options { root: path.as_bytes().to_vec(), cross_devices: cross, prune: prune.clone() };
        let progress = scan::Progress::default();
        let tree = scan_tree(&opts, &progress);
        let root = &tree.nodes[0];
        println!(
            "{:.3}s files={} bytes={} nodes={} unreadable={}",
            t.elapsed().as_secs_f64(),
            root.file_count,
            root.size,
            tree.nodes.len(),
            tree.unreadable.len()
        );
    }
}
