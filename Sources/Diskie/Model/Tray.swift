import AppKit

struct TrayItem: Identifiable, Hashable {
    let path: String
    let size: Int64
    let isFolder: Bool
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { (path as NSString).lastPathComponent }
    var isInTrash: Bool { path.hasPrefix(NSHomeDirectory() + "/.Trash/") }
}

/// Items the user has set aside to delete. Nothing is removed until they confirm.
@MainActor
final class CleanupTray: ObservableObject {
    @Published private(set) var items: [TrayItem] = []
    @Published var isWorking = false
    @Published var lastReport: String?

    var total: Int64 { items.reduce(0) { $0 + $1.size } }
    var isEmpty: Bool { items.isEmpty }

    func contains(_ path: String) -> Bool {
        items.contains { $0.path == path || path.hasPrefix($0.path + "/") }
    }

    func add(_ node: FileNode) {
        guard !node.isSynthetic, node.parent != nil else { return }
        add(path: node.path, size: node.size, isFolder: node.isFolderLike)
    }

    func add(_ nodes: [FileNode]) { nodes.forEach(add) }

    func add(path: String, size: Int64, isFolder: Bool) {
        guard !Protected.isProtected(path), !contains(path) else { return }
        // Adding a folder replaces anything inside it that was already in the tray.
        items.removeAll { $0.path.hasPrefix(path + "/") }
        items.append(TrayItem(path: path, size: size, isFolder: isFolder))
        items.sort { $0.size > $1.size }
    }

    func add(url: URL, session: ScanSession?) {
        let path = url.standardizedFileURL.path
        if let node = session?.root?.find(path: path) { add(node); return }
        let size = Self.measure(url)
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
        add(path: path, size: size, isFolder: isDir.boolValue)
    }

    func remove(_ item: TrayItem) { items.removeAll { $0.id == item.id } }
    func clear() { items.removeAll() }

    /// Moves everything to the Trash (or deletes for good) and reports what happened.
    func commit(permanently: Bool, session: ScanSession?) async {
        guard !items.isEmpty else { return }
        isWorking = true
        let batch = items
        let results: [(TrayItem, String?)] = await Task.detached(priority: .userInitiated) {
            batch.map { item in (item, Self.removeOne(item, permanently: permanently)) }
        }.value

        let done = results.filter { $0.1 == nil }.map(\.0)
        let failed = results.compactMap { r in r.1.map { (r.0, $0) } }
        session?.remove(paths: done.map(\.path))
        items.removeAll { item in done.contains(item) }
        let freed = done.reduce(Int64(0)) { $0 + $1.size }
        var report = permanently
            ? "Deleted \(done.count) item\(done.count == 1 ? "" : "s"), freeing \(Fmt.size(freed))."
            : "Moved \(done.count) item\(done.count == 1 ? "" : "s") (\(Fmt.size(freed))) to the Trash."
        if !failed.isEmpty {
            report += "\n\(failed.count) couldn't be removed:"
            for (item, reason) in failed.prefix(4) { report += "\n• \(item.name): \(reason)" }
            if failed.count > 4 { report += "\n• and \(failed.count - 4) more" }
        }
        lastReport = report
        isWorking = false
        if !permanently && !done.isEmpty { NSSound(named: "Purr")?.play() }
    }

    /// Removes one item. Returns nil on success, or a short reason it failed.
    nonisolated private static func removeOne(_ item: TrayItem, permanently: Bool) -> String? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: item.path) || (try? fm.destinationOfSymbolicLink(atPath: item.path)) != nil else {
            return nil // Already gone, e.g. deleted in Finder after it was added.
        }
        do {
            if permanently || item.isInTrash {
                try fm.removeItem(at: item.url)
            } else {
                try fm.trashItem(at: item.url, resultingItemURL: nil)
            }
            return nil
        } catch {
            let err = error as NSError
            NSLog("Diskie: removing %@ failed: %@ (%@ %ld)", item.path, err.localizedDescription, err.domain, err.code)
            guard isPermissionError(err) else { return err.localizedDescription }
            // Items owned by another user (App Store apps are root:wheel) need an admin
            // password. Finder asks for it and moves them to the Trash.
            if permanently {
                return "needs an administrator password. Use Move to Trash instead."
            }
            if let finderError = trashWithFinder(item.path) {
                NSLog("Diskie: Finder could not trash %@: %@", item.path, finderError)
                return finderError
            }
            return nil
        }
    }

    nonisolated private static func isPermissionError(_ err: NSError) -> Bool {
        if err.domain == NSCocoaErrorDomain,
           [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(err.code) { return true }
        if err.domain == NSPOSIXErrorDomain, [Int(EPERM), Int(EACCES)].contains(err.code) { return true }
        if let under = err.userInfo[NSUnderlyingErrorKey] as? NSError { return isPermissionError(under) }
        return false
    }

    /// Asks Finder to move the item to the Trash. Returns nil on success, or why it failed.
    nonisolated private static func trashWithFinder(_ path: String) -> String? {
        let script = """
        on run argv
            with timeout of 300 seconds
                tell application "Finder" to delete (POSIX file (item 1 of argv) as alias)
            end timeout
        end run
        """
        let r = Shell.run("/usr/bin/osascript", ["-e", script, path])
        if r.status == 0 { return nil }
        if r.output.contains("-128") { return "cancelled at the password prompt." }
        if r.output.contains("-1743") {
            return "Diskie isn't allowed to control Finder. Turn it on in System Settings > Privacy & Security > Automation."
        }
        let line = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? "Finder couldn't move it to the Trash." : "Finder: \(line)"
    }

    nonisolated static func measure(_ url: URL) -> Int64 {
        Engine.measure(path: url.path).size
    }
}

/// Paths Diskie refuses to delete, however they get into the tray.
enum Protected {
    static let roots: Set<String> = [
        "/", "/System", "/Library", "/Applications", "/Users", "/private", "/usr", "/bin", "/sbin",
        "/etc", "/var", "/opt", "/cores", "/private/var", "/private/etc"
    ]

    static func isProtected(_ path: String) -> Bool {
        let home = NSHomeDirectory()
        if roots.contains(path) || path == home { return true }
        if path.hasPrefix("/System/") { return true }
        let homeTop = ["Library", "Documents", "Desktop", "Downloads", "Pictures", "Movies", "Music", "Applications"]
        if homeTop.contains(where: { path == home + "/" + $0 }) { return true }
        return false
    }
}
