import Foundation
import CryptoKit

/// A light record of one scan: folder sizes down to a few levels, enough to
/// answer "what grew since last time?" without keeping the whole tree.
struct ScanSnapshot: Codable, Identifiable {
    var id: Date { date }
    let rootPath: String
    let date: Date
    let total: Int64
    let fileCount: Int
    /// Path relative to the root → allocated size.
    let folders: [String: Int64]
}

struct SizeChange: Identifiable {
    let path: String
    let before: Int64
    let after: Int64
    var id: String { path }
    var delta: Int64 { after - before }
    var isNew: Bool { before == 0 }
    var isGone: Bool { after == 0 }
}

enum HistoryStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Diskie/History", isDirectory: true)
    }

    private static func folder(for rootPath: String) -> URL {
        let digest = SHA256.hash(data: Data(rootPath.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest, isDirectory: true)
    }

    static func makeSnapshot(root: FileNode) -> ScanSnapshot {
        var folders: [String: Int64] = [:]
        let rootPath = root.path
        func visit(_ n: FileNode, rel: String, depth: Int) {
            for c in n.children where c.isFolderLike || c.isSynthetic || c.size >= 100 * 1024 * 1024 {
                let r = rel.isEmpty ? c.name : rel + "/" + c.name
                if depth <= 2 || c.size >= 20 * 1024 * 1024 {
                    folders[r] = c.size
                    if depth < 8 && c.kind == .directory { visit(c, rel: r, depth: depth + 1) }
                }
            }
        }
        visit(root, rel: "", depth: 1)
        return ScanSnapshot(rootPath: rootPath, date: Date(), total: root.size, fileCount: root.fileCount, folders: folders)
    }

    static func save(_ s: ScanSnapshot) {
        let dir = folder(for: s.rootPath)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(Int(s.date.timeIntervalSince1970)).json")
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        if let data = try? enc.encode(s) { try? data.write(to: file, options: .atomic) }
        prune(dir: dir, keep: 30)
    }

    static func list(rootPath: String) -> [ScanSnapshot] {
        let dir = folder(for: rootPath)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? dec.decode(ScanSnapshot.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }

    private static func prune(dir: URL, keep: Int) {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for f in files.dropFirst(keep) { try? FileManager.default.removeItem(at: f) }
    }

    /// Biggest changes between two snapshots, at most 300. With `leafOnly`, a
    /// folder is left out when one of its subfolders explains most of its change.
    static func diff(old: ScanSnapshot, new: ScanSnapshot, leafOnly: Bool, minimum: Int64 = 1_000_000) -> [SizeChange] {
        Engine.diff(old: old.folders, new: new.folders, leafOnly: leafOnly, minimum: minimum, limit: 300)
    }
}
