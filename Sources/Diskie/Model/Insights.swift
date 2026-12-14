import AppKit

enum Safety: Int, Comparable {
    case safe, review, careful
    static func < (a: Safety, b: Safety) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .safe: "Safe to remove"
        case .review: "Check first"
        case .careful: "Be careful"
        }
    }
    var color: NSColor {
        switch self {
        case .safe: NSColor(red: 0.45, green: 0.85, blue: 0.45, alpha: 1)
        case .review: NSColor(red: 1.0, green: 0.76, blue: 0.29, alpha: 1)
        case .careful: NSColor(red: 1.0, green: 0.45, blue: 0.45, alpha: 1)
        }
    }
}

/// A group of items Diskie thinks you may not need, with an honest note on why.
struct Insight: Identifiable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
    let safety: Safety
    let items: [FileNode]
    var total: Int64 { items.reduce(0) { $0 + $1.size } }
}

/// Rules that look through a finished scan for reclaimable space.
enum InsightEngine {
    static func run(root: FileNode, patterns: PatternFinds? = nil) -> [Insight] {
        let home = NSHomeDirectory()
        var out: [Insight] = []

        func node(_ p: String) -> FileNode? { root.find(path: p) }
        func kids(_ p: String, min: Int64 = 1_000_000) -> [FileNode] {
            (node(p)?.children ?? []).filter { $0.size >= min && !$0.isSynthetic }
        }
        func add(_ id: String, _ title: String, _ detail: String, _ symbol: String, _ safety: Safety, _ items: [FileNode]) {
            let list = items.filter { $0.size > 0 }.sorted { $0.size > $1.size }
            if !list.isEmpty { out.append(Insight(id: id, title: title, detail: detail, symbol: symbol, safety: safety, items: list)) }
        }

        add("caches", "App caches",
            "Files apps keep to load faster. Apps rebuild them when needed, so removing them is safe, though some apps start slower once.",
            "bolt.horizontal.circle", .safe, kids(home + "/Library/Caches"))

        add("logs", "Logs and crash reports",
            "Diagnostic text that apps and macOS write. Useful only when troubleshooting.",
            "text.alignleft", .safe,
            kids(home + "/Library/Logs", min: 200_000))

        let devPaths: [String] = [
            "/Library/Developer/Xcode/DerivedData",
            "/Library/Developer/Xcode/iOS DeviceSupport",
            "/Library/Developer/Xcode/watchOS DeviceSupport",
            "/Library/Developer/Xcode/macOS DeviceSupport",
            "/Library/Developer/CoreSimulator/Caches",
            "/.gradle/caches", "/.npm/_cacache", "/.yarn/berry/cache", "/.pnpm-store",
            "/.cargo/registry", "/.cache", "/go/pkg/mod", "/.pub-cache", "/.m2/repository",
            "/.android/avd", "/.cocoapods/repos", "/Library/Caches/Homebrew"
        ]
        add("devcaches", "Developer caches",
            "Build products, downloaded packages and device symbols. Your tools download or rebuild them the next time they are needed.",
            "hammer", .safe, devPaths.compactMap { node(home + $0) }.filter { $0.size > 5_000_000 })

        add("archives", "Xcode archives and simulators",
            "Old app builds and simulator devices. Keep archives of builds you shipped if you need their debug symbols.",
            "iphone.gen3", .review,
            [node(home + "/Library/Developer/Xcode/Archives"), node(home + "/Library/Developer/CoreSimulator/Devices")].compactMap { $0 })

        add("backups", "iPhone and iPad backups",
            "Local device backups made by Finder. Make sure you have a newer backup (or iCloud backup) before removing one.",
            "iphone.and.arrow.forward", .review, kids(home + "/Library/Application Support/MobileSync/Backup"))

        add("mail", "Mail attachments",
            "Copies of attachments you opened in Mail. The originals stay in your mailbox.",
            "paperclip", .safe,
            [node(home + "/Library/Containers/com.apple.mail/Data/Library/Mail Downloads")].compactMap { $0 })

        add("trash", "Trash",
            "Items already in the Trash. Removing them from here deletes them for good.",
            "trash", .review, kids(home + "/.Trash", min: 1))

        // Pattern-based rules: the engine already walked the home folder during
        // the scan; otherwise do the single pass here.
        var rebuildable: [FileNode] = []
        var installers: [FileNode] = []
        var forgotten: [FileNode] = []
        if let patterns {
            let alive: (FileNode) -> Bool = { $0.isDescendant(of: root) }
            rebuildable = patterns.rebuildable.filter(alive)
            installers = patterns.installers.filter(alive)
            forgotten = patterns.forgotten.filter(alive)
        } else {
            walkPatterns(root: root, home: home, rebuildable: &rebuildable, installers: &installers, forgotten: &forgotten)
        }
        add("rebuildable", "Rebuildable project folders",
            "Dependency and build folders inside your projects (node_modules, virtual environments, Pods, build output). Reinstall with your package manager when you return to the project.",
            "shippingbox.and.arrow.backward", .review, rebuildable)
        add("installers", "Installers and disk images",
            "DMG, PKG and other installer files. Once an app is installed you rarely need its installer.",
            "opticaldisc", .safe, installers)
        add("forgotten", "Large files untouched for a year",
            "Files over 500 MB that haven't changed in 12 months. Consider moving them to an external drive.",
            "clock.arrow.circlepath", .review, forgotten)

        let oldDownloads = (node(home + "/Downloads")?.children ?? []).filter {
            $0.size >= 5_000_000 && $0.modified > 0 && $0.modified < Date().addingTimeInterval(-90 * 86_400).timeIntervalSince1970
        }
        add("downloads", "Old downloads",
            "Items in Downloads that haven't changed in 3 months.",
            "arrow.down.circle", .review, oldDownloads)

        add("leftovers", "Leftovers from removed apps",
            "Settings and data folders whose app no longer seems to be installed. Diskie checks bundle IDs and app names, but can't be certain, so look before you remove.",
            "puzzlepiece.extension", .careful, AppLeftovers.find(root: root))

        return out.sorted { ($0.safety, -$0.total) < ($1.safety, -$1.total) }
    }

    /// One pass over the user's home for the pattern-based rules.
    private static func walkPatterns(root: FileNode, home: String, rebuildable: inout [FileNode], installers: inout [FileNode], forgotten: inout [FileNode]) {
        func node(_ p: String) -> FileNode? { root.find(path: p) }
        let yearAgo = Date().addingTimeInterval(-365 * 86_400).timeIntervalSince1970
        let rebuildNames: Set<String> = ["node_modules", ".venv", "venv", "Pods", ".build", ".next", ".nuxt", ".turbo", ".parcel-cache"]
        let installerExts: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso"]
        let library = home + "/Library"
        // Walk the home folder when the scan covers it; otherwise the scanned folder
        // itself (a project folder scan should still find its node_modules).
        if let homeNode = node(home) ?? (root.isSynthetic ? nil : root) {
            homeNode.walk { n in
                if n === homeNode { return true }
                if n.kind == .directory, rebuildNames.contains(n.name) {
                    if n.size >= 20_000_000 && !n.path.hasPrefix(library) { rebuildable.append(n) }
                    return false
                }
                if n.kind == .package { return false }
                if n.kind == .file {
                    let ext = (n.name as NSString).pathExtension.lowercased()
                    if installerExts.contains(ext), n.size >= 10_000_000 { installers.append(n) }
                    else if n.size >= 500_000_000, n.modified > 0, n.modified < yearAgo, !n.path.hasPrefix(library) { forgotten.append(n) }
                    return false
                }
                return n.name != ".Trash"
            }
        }
    }
}

/// Finds data folders that belong to apps that are no longer installed.
enum AppLeftovers {
    static func find(root: FileNode) -> [FileNode] {
        let home = NSHomeDirectory()
        let installed = InstalledApps.load()
        var result: [FileNode] = []

        func check(_ dir: String, min: Int64, strip: (String) -> String?) {
            guard let parent = root.find(path: dir) else { return }
            for c in parent.children where c.size >= min && !c.isSynthetic {
                guard let key = strip(c.name), !key.isEmpty else { continue }
                if key.lowercased().hasPrefix("com.apple") || key.hasPrefix("apple") { continue }
                if !installed.matches(key) { result.append(c) }
            }
        }

        let idLike: (String) -> String? = { name in name.contains(".") ? name : nil }
        check(home + "/Library/Containers", min: 1_000_000, strip: idLike)
        check(home + "/Library/Group Containers", min: 1_000_000) { name in
            var s = name
            if s.hasPrefix("group.") { s.removeFirst(6) }
            // Team-ID prefixes look like "ABCDE12345."
            if let dot = s.firstIndex(of: "."), s.distance(from: s.startIndex, to: dot) == 10,
               s[..<dot].allSatisfy({ $0.isUppercase || $0.isNumber }) {
                s = String(s[s.index(after: dot)...])
            }
            return s.contains(".") ? s : nil
        }
        check(home + "/Library/Application Support", min: 50_000_000) { name in
            ApplicationSupportAllowList.names.contains(name) ? nil : name
        }
        check(home + "/Library/Saved Application State", min: 1_000_000) { name in
            name.hasSuffix(".savedState") ? String(name.dropLast(11)) : nil
        }
        return result
    }
}

enum ApplicationSupportAllowList {
    /// Folders macOS itself keeps in ~/Library/Application Support.
    static let names: Set<String> = [
        "AddressBook", "CallHistoryDB", "CallHistoryTransactions", "CloudDocs", "CrashReporter",
        "DiskImages", "Dock", "FileProvider", "Knowledge", "MobileSync", "SyncServices", "iCloud",
        "com.apple.sharedfilelist", "com.apple.TCC", "icdd", "networkserviceproxy", "AppStore",
        "Animoji", "accountsd", "CloudKit", "ControlCenter", "DifferentialPrivacy", "FaceTime",
        "Photos", "Mail", "Safari", "Siri", "Spotlight", "Wallpaper", "default.store", "identityservicesd",
        "videosubscriptionsd", "transparencyd", "contactsd", "Maps", "Mobile Documents", "Diskie"
    ]
}

struct InstalledApps {
    let bundleIDs: Set<String>
    let names: Set<String>

    static func load() -> InstalledApps {
        var ids = Set<String>()
        var names = Set<String>()
        let fm = FileManager.default
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                    NSHomeDirectory() + "/Applications", "/Library/Application Support"]
        for d in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: d) else { continue }
            for item in items {
                let full = d + "/" + item
                var apps: [String] = []
                if item.hasSuffix(".app") { apps = [full] }
                else if let sub = try? fm.contentsOfDirectory(atPath: full) {
                    apps = sub.filter { $0.hasSuffix(".app") }.map { full + "/" + $0 }
                }
                for app in apps {
                    if let b = Bundle(path: app) {
                        if let id = b.bundleIdentifier { ids.insert(id.lowercased()) }
                        if let n = b.object(forInfoDictionaryKey: "CFBundleName") as? String { names.insert(n.lowercased()) }
                    }
                    names.insert(((app as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased())
                }
            }
        }
        return InstalledApps(bundleIDs: ids, names: names)
    }

    func matches(_ key: String) -> Bool {
        let k = key.lowercased()
        if bundleIDs.contains(k) || names.contains(k) { return true }
        if k.contains(".") {
            // Helpers and extensions share their app's bundle ID prefix.
            if bundleIDs.contains(where: { k.hasPrefix($0) || $0.hasPrefix(k) }) { return true }
            let parts = k.split(separator: ".")
            if parts.count >= 2 {
                let vendor = parts.prefix(2).joined(separator: ".")
                if bundleIDs.contains(where: { $0.hasPrefix(vendor + ".") }) && parts.count <= 2 { return true }
            }
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: key) != nil { return true }
            return false
        }
        // Human-readable folder names like "Google" or "Code".
        return names.contains { $0.contains(k) || k.contains($0) }
    }
}
