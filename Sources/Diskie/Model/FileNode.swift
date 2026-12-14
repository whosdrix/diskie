import Foundation

/// One item in a scanned tree. A reference type so that a tree of a million
/// items stays cheap to build and to walk.
final class FileNode: Identifiable, Hashable, @unchecked Sendable {
    enum Kind: UInt8 {
        case file, directory, package
        /// Space the volume reports as used that no readable file accounts for.
        case hidden
        /// Space macOS can reclaim by itself (caches, snapshots, iCloud copies).
        case purgeable
    }

    let name: String
    var kind: Kind
    weak var parent: FileNode?
    var children: [FileNode] = []
    var size: Int64 = 0
    var fileCount: Int = 0
    var modified: TimeInterval = 0
    var category: FileCategory = .other
    /// Bytes per FileCategory for everything below a directory.
    var categorySizes: [Int64]? = nil

    init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }

    var id: ObjectIdentifier { ObjectIdentifier(self) }
    static func == (a: FileNode, b: FileNode) -> Bool { a === b }
    func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(self)) }

    var isSynthetic: Bool { kind == .hidden || kind == .purgeable }
    var isFolderLike: Bool { kind == .directory || kind == .package }
    var canOpen: Bool { isFolderLike && !children.isEmpty }
    var modifiedDate: Date? { modified > 0 ? Date(timeIntervalSince1970: modified) : nil }

    var path: String {
        guard let parent else { return name }
        let p = parent.path
        return p == "/" ? "/" + name : p + "/" + name
    }

    var url: URL { URL(fileURLWithPath: path) }

    var displayName: String {
        if parent == nil {
            if name == "/" { return "Startup disk" }
            return (name as NSString).lastPathComponent
        }
        return name
    }

    var depth: Int {
        var d = 0
        var p = parent
        while let n = p { d += 1; p = n.parent }
        return d
    }

    var ancestors: [FileNode] {
        var list: [FileNode] = []
        var p = parent
        while let n = p { list.append(n); p = n.parent }
        return list.reversed()
    }

    func isDescendant(of other: FileNode) -> Bool {
        var p = parent
        while let n = p {
            if n === other { return true }
            p = n.parent
        }
        return false
    }

    var isInsidePackage: Bool {
        var p = parent
        while let n = p {
            if n.kind == .package { return true }
            p = n.parent
        }
        return false
    }

    var dominantCategory: FileCategory {
        guard let cs = categorySizes else { return category }
        var best = 0
        for i in 1..<cs.count where cs[i] > cs[best] { best = i }
        return FileCategory(rawValue: best) ?? .other
    }

    /// Finds a node by absolute path, walking down from this node.
    func find(path target: String) -> FileNode? {
        let me = path
        if target == me { return self }
        let prefix = me == "/" ? "/" : me + "/"
        guard target.hasPrefix(prefix) else { return nil }
        let rest = target.dropFirst(prefix.count)
        var node: FileNode = self
        for comp in rest.split(separator: "/") {
            guard let next = node.children.first(where: { $0.name == comp }) else { return nil }
            node = next
        }
        return node
    }

    func child(named n: String) -> FileNode? { children.first { $0.name == n } }

    /// Removes this node from its parent and subtracts its size from every ancestor.
    func detach() {
        guard let parent else { return }
        parent.children.removeAll { $0 === self }
        var p: FileNode? = parent
        while let n = p {
            n.size -= size
            n.fileCount -= fileCount
            if var cs = n.categorySizes {
                if let mine = categorySizes {
                    for i in 0..<cs.count { cs[i] -= mine[i] }
                } else {
                    cs[category.rawValue] -= size
                }
                n.categorySizes = cs
            }
            p = n.parent
        }
        self.parent = nil
    }

    /// Calls `body` for every node below (and including) this one.
    func walk(_ body: (FileNode) -> Bool) {
        var stack: [FileNode] = [self]
        while let n = stack.popLast() {
            if body(n) { stack.append(contentsOf: n.children) }
        }
    }
}
