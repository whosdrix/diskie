import Foundation
import Darwin

/// Thread-safe progress counters shared between the scan thread and the UI.
final class ScanProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _files = 0
    private var _bytes: Int64 = 0
    private var _path = ""
    private var _cancelled = false

    func update(files: Int, bytes: Int64, path: String) {
        lock.lock(); _files = files; _bytes = bytes; _path = path; lock.unlock()
    }

    var snapshot: (files: Int, bytes: Int64, path: String) {
        lock.lock(); defer { lock.unlock() }
        return (_files, _bytes, _path)
    }

    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
}

struct ScanResult: @unchecked Sendable {
    let root: FileNode
    let unreadable: [String]
    let duration: TimeInterval
    let cancelled: Bool
    /// Smart-find candidates collected by the engine during the scan.
    var patternFinds: PatternFinds? = nil
}

/// Builds a FileNode tree with allocated sizes. The Rust engine (Engine.swift)
/// does the walk; the fts(3) walk below is kept as a reference implementation
/// and runs instead when DISKIE_FTS=1 is set, for comparing results.
enum Scanner {
    /// Paths skipped when scanning the startup disk from "/": other volumes and
    /// virtual file systems. The Data volume is reached through its firmlinks.
    /// Every other mounted volume is left out too, wherever it is mounted: iOS
    /// Simulator runtimes, for example, sit under /private/var/run and would
    /// otherwise add tens of GB that are not on this disk.
    static var startupDiskPrune: Set<String> {
        var paths: Set<String> = ["/System/Volumes", "/Volumes", "/dev", "/net", "/home", "/automount"]
        var mounts: UnsafeMutablePointer<statfs>?
        let count = Int(getmntinfo(&mounts, MNT_NOWAIT))
        if let mounts {
            for i in 0..<count {
                let path = withUnsafeBytes(of: mounts[i].f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                if path != "/" && path != "/System/Volumes/Data" { paths.insert(path) }
            }
        }
        return paths
    }

    private struct InodeKey: Hashable { let dev: Int32; let ino: UInt64 }

    static let useFTS = ProcessInfo.processInfo.environment["DISKIE_FTS"] == "1"

    static func scan(path: String, crossDevices: Bool, prune: Set<String>, progress: ScanProgress) -> ScanResult {
        if useFTS { return scanFTS(path: path, crossDevices: crossDevices, prune: prune, progress: progress) }
        return Engine.scan(path: path, crossDevices: crossDevices, prune: prune, progress: progress)
    }

    static func scanFTS(path rawPath: String, crossDevices: Bool, prune: Set<String>, progress: ScanProgress) -> ScanResult {
        let start = Date()
        var path = rawPath
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }

        let rootNode = FileNode(name: path, kind: .directory)
        rootNode.categorySizes = Array(repeating: 0, count: FileCategory.count)

        var argv: [UnsafeMutablePointer<CChar>?] = [strdup(path), nil]
        defer { free(argv[0]) }
        var options = FTS_PHYSICAL | FTS_NOCHDIR
        if !crossDevices { options |= FTS_XDEV }
        guard let fts = fts_open(&argv, options, nil) else {
            return ScanResult(root: rootNode, unreadable: [path], duration: 0, cancelled: false)
        }
        defer { fts_close(fts) }

        var stack: [FileNode] = []
        var excluded = Set<ObjectIdentifier>()
        var seenLinks = Set<InodeKey>()
        var unreadable: [String] = []
        var files = 0
        var bytes: Int64 = 0
        var tick = 0
        var cancelled = false

        func finalizeTop() {
            guard let node = stack.popLast() else { return }
            node.children.sort { $0.size > $1.size }
            if node.kind == .directory { node.category = node.dominantCategory }
            if excluded.contains(ObjectIdentifier(node)) { return }
            guard let parent = stack.last else { return }
            node.parent = parent
            parent.children.append(node)
            parent.size += node.size
            parent.fileCount += node.fileCount
            if var pcs = parent.categorySizes, let cs = node.categorySizes {
                for i in 0..<pcs.count { pcs[i] += cs[i] }
                parent.categorySizes = pcs
            }
        }

        while let entp = fts_read(fts) {
            tick += 1
            if tick & 0x3FF == 0 {
                if progress.isCancelled { cancelled = true; break }
                progress.update(files: files, bytes: bytes, path: String(cString: entp.pointee.fts_path))
            }

            let ent = entp.pointee
            let level = Int(ent.fts_level)
            let info = Int32(ent.fts_info)

            if info == FTS_DP {
                while stack.count > level { finalizeTop() }
                continue
            }
            // Close any directories we have left (covers unreadable dirs, which get no FTS_DP).
            while stack.count > level { finalizeTop() }

            let pathLen = Int(ent.fts_pathlen)
            let nameLen = Int(ent.fts_namelen)
            let name: String
            if level == 0 {
                name = path
            } else {
                name = String(cString: ent.fts_path! + (pathLen - nameLen))
            }

            switch info {
            case FTS_D:
                let node: FileNode
                if level == 0 {
                    node = rootNode
                } else {
                    let isPkg = FileCategory.isPackage(dirName: name)
                    node = FileNode(name: name, kind: isPkg ? .package : .directory)
                    node.categorySizes = Array(repeating: 0, count: FileCategory.count)
                    if isPkg { node.category = FileCategory.of(fileName: name) }
                    if !prune.isEmpty, prune.contains(String(cString: ent.fts_path)) {
                        excluded.insert(ObjectIdentifier(node))
                        _ = fts_set(fts, entp, FTS_SKIP)
                    }
                }
                if let st = ent.fts_statp?.pointee {
                    let own = Int64(st.st_blocks) * 512
                    node.size += own
                    node.categorySizes?[FileCategory.system.rawValue] += own
                    node.modified = TimeInterval(st.st_mtimespec.tv_sec)
                }
                stack.append(node)

            case FTS_DNR, FTS_ERR:
                unreadable.append(String(cString: ent.fts_path))
                if info == FTS_DNR, level > 0 {
                    // Keep the folder visible even though we can't look inside.
                    let node = FileNode(name: name, kind: .directory)
                    node.categorySizes = Array(repeating: 0, count: FileCategory.count)
                    if let parent = stack.last, parent.children.last?.name != name {
                        node.parent = parent
                        parent.children.append(node)
                    }
                }

            case FTS_DC:
                continue

            default:
                // FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT, FTS_NS
                guard let parent = stack.last else { continue }
                let node = FileNode(name: name, kind: .file)
                node.fileCount = 1
                var size: Int64 = 0
                if let st = ent.fts_statp?.pointee, info != FTS_NS {
                    size = Int64(st.st_blocks) * 512
                    if st.st_nlink > 1 && (st.st_mode & S_IFMT) == S_IFREG {
                        let key = InodeKey(dev: st.st_dev, ino: UInt64(st.st_ino))
                        if !seenLinks.insert(key).inserted { size = 0 }
                    }
                    node.modified = TimeInterval(st.st_mtimespec.tv_sec)
                }
                let cat = FileCategory.of(fileName: name)
                node.category = cat
                node.size = size
                node.parent = parent
                parent.children.append(node)
                parent.size += size
                parent.fileCount += 1
                parent.categorySizes?[cat.rawValue] += size
                files += 1
                bytes += size
            }
        }

        while !stack.isEmpty { finalizeTop() }
        rootNode.children.sort { $0.size > $1.size }
        progress.update(files: files, bytes: bytes, path: path)
        return ScanResult(root: rootNode, unreadable: unreadable, duration: Date().timeIntervalSince(start), cancelled: cancelled)
    }
}
