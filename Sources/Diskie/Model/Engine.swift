import Foundation
import CDiskieEngine

/// Swift side of the Rust engine in engine/ (see engine/include/diskie_engine.h).
/// Everything here runs off the main thread and turns engine results into the
/// FileNode trees and model types the rest of the app already uses.
enum Engine {
    /// Walks `path` with the engine, reporting into `progress` and stopping when
    /// it is cancelled, and builds the FileNode tree.
    static func scan(path: String, crossDevices: Bool, prune: Set<String>, progress: ScanProgress) -> ScanResult {
        let start = Date()
        let scan: OpaquePointer = withCStrings(Array(prune)) { list, count in
            dk_scan_start(path, crossDevices, list, count)
        }
        var p = DkProgress()
        var buf = [CChar](repeating: 0, count: 1024)
        while true {
            dk_scan_poll(scan, &p)
            if p.finished { break }
            if progress.isCancelled { dk_scan_cancel(scan) }
            _ = dk_scan_current_path(scan, &buf, buf.count)
            progress.update(files: Int(p.files), bytes: p.bytes, path: String(cString: buf))
            usleep(40_000)
        }
        let tree = dk_scan_finish(scan)!
        defer { dk_tree_free(tree) }
        let cancelled = dk_tree_cancelled(tree)
        let imported = TreeImport(tree)
        let root = imported.nodes[0]
        progress.update(files: root.fileCount, bytes: root.size, path: path)

        var unreadable: [String] = []
        for i in 0..<dk_tree_unreadable_count(tree) {
            if let s = dk_tree_unreadable_at(tree, i) { unreadable.append(String(cString: s)) }
        }
        var result = ScanResult(root: root, unreadable: unreadable, duration: Date().timeIntervalSince(start), cancelled: cancelled)
        if !cancelled { result.patternFinds = imported.patternFinds(tree) }
        return result
    }

    /// Total allocated bytes below a folder, or of a single file.
    static func measure(path: String) -> (size: Int64, files: Int) {
        let m = dk_measure(path)
        return (m.size, Int(m.files))
    }

    /// Groups `files` by identical content. Each group lists indices into `files`.
    static func duplicates(paths: [String], sizes: [Int64], progress: DuplicateProgress) -> [[Int]] {
        let job: OpaquePointer = withCStrings(paths) { list, count in
            sizes.withUnsafeBufferPointer { dk_dupes_start(list, $0.baseAddress, count) }
        }
        var done: UInt64 = 0, total: UInt64 = 0
        while !dk_dupes_progress(job, &done, &total) {
            progress.set(done: Int(done), total: Int(total))
            if progress.isCancelled { dk_dupes_cancel(job) }
            usleep(50_000)
        }
        progress.set(done: Int(done), total: Int(total))
        let result = dk_dupes_finish(job)!
        defer { dk_dupes_free(result) }
        var groups: [[Int]] = []
        for g in 0..<dk_dupes_group_count(result) {
            var n = 0
            guard let p = dk_dupes_group(result, g, &n) else { continue }
            groups.append(UnsafeBufferPointer(start: p, count: n).map { Int($0) })
        }
        return groups
    }

    /// SHA-256 of the first `limit` bytes of each file (0 = whole file); nil where unreadable.
    static func hash(paths: [String], limit: UInt64) -> [Data?] {
        var digests = [UInt8](repeating: 0, count: paths.count * 32)
        var ok = [Bool](repeating: false, count: paths.count)
        withCStrings(paths) { list, count in
            _ = dk_hash_files(list, count, limit, &digests, &ok)
        }
        return (0..<paths.count).map { ok[$0] ? Data(digests[$0 * 32 ..< $0 * 32 + 32]) : nil }
    }

    static func diff(old: [String: Int64], new: [String: Int64], leafOnly: Bool, minimum: Int64, limit: Int) -> [SizeChange] {
        let oldKeys = Array(old.keys), newKeys = Array(new.keys)
        let oldSizes = oldKeys.map { old[$0]! }, newSizes = newKeys.map { new[$0]! }
        let d: OpaquePointer = withCStrings(oldKeys) { op, oc in
            withCStrings(newKeys) { np, nc in
                oldSizes.withUnsafeBufferPointer { os in
                    newSizes.withUnsafeBufferPointer { ns in
                        dk_diff(op, os.baseAddress, oc, np, ns.baseAddress, nc, leafOnly, minimum, limit)
                    }
                }
            }
        }
        defer { dk_diff_free(d) }
        return (0..<dk_diff_count(d)).map { i in
            let c = dk_diff_at(d, i)
            return SizeChange(path: String(cString: c.path), before: c.before, after: c.after)
        }
    }

    /// Calls `body` with a C array of C strings that lives for the call.
    private static func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafePointer<CChar>?>?, Int) -> R) -> R {
        let owned = strings.map { strdup($0) }
        defer { owned.forEach { free($0) } }
        let ptrs = owned.map { UnsafePointer<CChar>($0) }
        return ptrs.withUnsafeBufferPointer { body($0.baseAddress, strings.count) }
    }
}

/// Smart-find candidates the engine collects while the tree is still in Rust:
/// the home-folder pattern walk that InsightEngine would otherwise do in Swift.
struct PatternFinds {
    var rebuildable: [FileNode] = []
    var installers: [FileNode] = []
    var forgotten: [FileNode] = []
}

/// Turns the engine's flat tree into FileNodes in one pass. The engine stores
/// nodes breadth first with each folder's children contiguous and sorted, so
/// every parent exists before its children and no sorting is needed here.
private struct TreeImport {
    let nodes: [FileNode]

    init(_ tree: OpaquePointer) {
        let count = dk_tree_count(tree)
        let raw = UnsafeBufferPointer(start: dk_tree_nodes(tree), count: count)
        let names = dk_tree_names(tree)!
        let catCount = Int(dk_category_count())
        let cats = dk_tree_category_sizes(tree)
        var nodes: [FileNode] = []
        nodes.reserveCapacity(count)
        for i in 0..<count {
            let r = raw[i]
            let name = String(decoding: UnsafeBufferPointer(start: names + Int(r.name_offset), count: Int(r.name_len)), as: UTF8.self)
            let n = FileNode(name: name, kind: FileNode.Kind(rawValue: r.kind) ?? .file)
            n.size = r.size
            n.fileCount = Int(r.file_count)
            n.modified = TimeInterval(r.modified)
            n.category = FileCategory(rawValue: Int(r.category)) ?? .other
            if r.cat_index != UInt32.max, let cats {
                let base = cats + Int(r.cat_index) * catCount
                n.categorySizes = Array(UnsafeBufferPointer(start: base, count: catCount))
            }
            if r.child_count > 0 { n.children.reserveCapacity(Int(r.child_count)) }
            if r.parent != UInt32.max {
                let parent = nodes[Int(r.parent)]
                n.parent = parent
                parent.children.append(n)
            }
            nodes.append(n)
        }
        self.nodes = nodes
    }

    func patternFinds(_ tree: OpaquePointer) -> PatternFinds {
        let home = NSHomeDirectory()
        let now = Int64(Date().timeIntervalSince1970)
        let total = dk_tree_pattern_finds(tree, home, now, nil, 0)
        var out = [DkFind](repeating: DkFind(), count: total)
        _ = dk_tree_pattern_finds(tree, home, now, &out, total)
        var finds = PatternFinds()
        for f in out {
            let node = nodes[Int(f.index)]
            switch Int(f.kind) {
            case DK_FIND_REBUILDABLE: finds.rebuildable.append(node)
            case DK_FIND_INSTALLER: finds.installers.append(node)
            default: finds.forgotten.append(node)
            }
        }
        return finds
    }
}
