// Benchmark harness: times the Rust engine (through the same Swift import the
// app uses) against the original fts(3) scanner. Built by scripts/bench-engine.sh.
import Foundation
import SwiftUI

enum Theme { static func categoryColor(_ c: FileCategory) -> Color { .gray } }

let args = CommandLine.arguments
guard args.count > 1 else { print("usage: bench <path> [runs]"); exit(2) }
let path = args[1]
let runs = args.count > 2 ? Int(args[2]) ?? 3 : 3
let isRoot = path == "/"
let prune = isRoot ? Scanner.startupDiskPrune : []

func time(_ label: String, _ body: () -> ScanResult) {
    for _ in 0..<runs {
        let t = Date()
        let r = body()
        print(String(format: "%@ %.3fs files=%d bytes=%lld unreadable=%d", label, Date().timeIntervalSince(t), r.root.fileCount, r.root.size, r.unreadable.count))
    }
}
time("engine") { Engine.scan(path: path, crossDevices: isRoot, prune: prune, progress: ScanProgress()) }
time("fts   ") { Scanner.scanFTS(path: path, crossDevices: isRoot, prune: prune, progress: ScanProgress()) }

// Check that both walks build the same tree: every node's size, file count,
// kind and category, and every folder's per-category totals.
func signature(_ root: FileNode) -> [String: String] {
    var out: [String: String] = [:]
    root.walk { n in
        out[n.path] = "\(n.size) \(n.fileCount) \(n.kind) \(n.category) \(n.categorySizes ?? [])"
        return true
    }
    return out
}
let a = signature(Engine.scan(path: path, crossDevices: isRoot, prune: prune, progress: ScanProgress()).root)
let b = signature(Scanner.scanFTS(path: path, crossDevices: isRoot, prune: prune, progress: ScanProgress()).root)
let differing = Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }
print("compare: \(a.count) nodes, \(differing.count) differ")
for p in differing.sorted().prefix(10) { print("  \(p)\n    engine: \(a[p] ?? "-")\n    fts:    \(b[p] ?? "-")") }
