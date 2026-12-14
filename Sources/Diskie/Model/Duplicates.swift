import Foundation

struct DuplicateGroup: Identifiable {
    let id = UUID()
    let size: Int64
    var files: [FileNode]
    var wasted: Int64 { size * Int64(max(0, files.count - 1)) }
    /// The copy Diskie suggests keeping: the oldest one, which is usually the original.
    var suggestedKeep: FileNode? { files.min { ($0.modified, $0.path.count) < ($1.modified, $1.path.count) } }
}

final class DuplicateProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _done = 0, _total = 0
    private var _cancelled = false
    func set(done: Int, total: Int) { lock.lock(); _done = done; _total = total; lock.unlock() }
    var value: (done: Int, total: Int) { lock.lock(); defer { lock.unlock() }; return (_done, _total) }
    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
}

/// Finds files with identical content. Candidates are picked here from the
/// tree; the engine compares them by size, then a hash of the first 64 KB,
/// and only then hashes them in full, many files at a time.
enum DuplicateFinder {
    static func find(root: FileNode, minSize: Int64, includeLibrary: Bool, progress: DuplicateProgress) -> [DuplicateGroup] {
        let library = NSHomeDirectory() + "/Library"
        var bySize: [Int64: [FileNode]] = [:]
        root.walk { n in
            if n.isSynthetic { return false }
            if n.kind == .package && !includeLibrary { return false }
            if n.kind == .directory {
                if !includeLibrary && (n.path == library || n.path == "/System" || n.path == "/Library" || n.name == ".git") { return false }
                return true
            }
            if n.kind == .file && n.size >= minSize { bySize[n.size, default: []].append(n) }
            return false
        }
        let candidates = bySize.values.filter { $0.count > 1 }.flatMap { $0 }
        if candidates.isEmpty { return [] }
        let groups = Engine.duplicates(paths: candidates.map(\.path), sizes: candidates.map(\.size), progress: progress)
        if progress.isCancelled { return [] }
        return groups.map { idx in
            let files = idx.map { candidates[$0] }
            return DuplicateGroup(size: files[0].size, files: files.sorted { $0.modified < $1.modified })
        }.sorted { $0.wasted > $1.wasted }
    }
}
