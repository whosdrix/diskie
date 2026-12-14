import SwiftUI
import AppKit

enum AppSection: String, CaseIterable, Identifiable {
    case map, insights, duplicates, changes
    var id: String { rawValue }
    var title: String {
        switch self {
        case .map: "Space map"
        case .insights: "Smart finds"
        case .duplicates: "Duplicates"
        case .changes: "What changed"
        }
    }
    var symbol: String {
        switch self {
        case .map: "square.grid.3x3.square"
        case .insights: "sparkles"
        case .duplicates: "square.on.square"
        case .changes: "chart.line.uptrend.xyaxis"
        }
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var session: ScanSession?
    @Published var section: AppSection = .map
    @Published var showTray = false
    @Published var quickLookURL: URL?

    @Published var insights: [Insight] = []
    @Published var insightsLoading = false

    @Published var duplicates: [DuplicateGroup] = []
    @Published var duplicatesState: DuplicatesState = .idle
    @Published var duplicateProgress: (done: Int, total: Int) = (0, 0)
    private var dupProgress: DuplicateProgress?

    @Published var history: [ScanSnapshot] = []

    let tray = CleanupTray()
    let monitor = VolumeMonitor()

    enum DuplicatesState { case idle, running, done }

    /// Section to open once a launch-argument scan finishes.
    private var pendingSection: AppSection?
    /// Launch-argument actions to run once the scan finishes.
    private var pendingFindDuplicates = false
    private var pendingTrayPaths: [String] = []
    private var pendingCommitTray = false
    private var handledLaunchArguments = false

    // MARK: Launch arguments

    /// `--scan <path>` starts a scan on launch; `--section map|insights|duplicates|changes`
    /// picks the view to show when it finishes. `--find-duplicates` runs the duplicate
    /// search after the scan; `--tray <path>` (repeatable) puts that item in the Cleanup
    /// Tray and opens it, without removing anything; add `--commit-tray` to then run
    /// Move to Trash on those items. Used for testing without clicking.
    func handleLaunchArguments(_ args: [String] = CommandLine.arguments) {
        guard !handledLaunchArguments else { return }
        handledLaunchArguments = true
        func value(after flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        guard let raw = value(after: "--scan") else { return }
        let path = (raw as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            NSLog("Diskie: --scan path is not a folder: %@", path)
            return
        }
        pendingSection = value(after: "--section").flatMap(AppSection.init(rawValue:))
        pendingFindDuplicates = args.contains("--find-duplicates")
        pendingTrayPaths = args.indices.dropLast()
            .filter { args[$0] == "--tray" }
            .map { (args[$0 + 1] as NSString).expandingTildeInPath }
        pendingCommitTray = args.contains("--commit-tray")
        scan(url: URL(fileURLWithPath: path))
    }

    // MARK: Scanning

    func scan(volume: VolumeInfo) {
        scan(target: ScanTarget(url: volume.url, volume: volume))
    }

    func scan(url: URL) {
        let vol = VolumeInfo.mounted().first { $0.url.path == url.path }
        scan(target: ScanTarget(url: url, volume: vol))
    }

    func rescan() {
        guard let t = session?.target else { return }
        if let v = t.volume, t.isWholeVolume, let fresh = VolumeInfo.load(url: v.url) {
            scan(target: ScanTarget(url: t.url, volume: fresh))
        } else {
            scan(target: t)
        }
    }

    private func scan(target: ScanTarget) {
        session?.cancel()
        dupProgress?.cancel()
        insights = []
        duplicates = []
        duplicatesState = .idle
        history = []
        section = .map
        let s = ScanSession(target: target)
        session = s
        s.start { [weak self] finished in
            self?.didFinish(finished)
        }
    }

    func closeScan() {
        session?.cancel()
        session = nil
        monitor.refresh()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        panel.message = "Choose a disk or folder for Diskie to map"
        if panel.runModal() == .OK, let url = panel.url { scan(url: url) }
    }

    private func didFinish(_ s: ScanSession) {
        guard s === session, let root = s.root else { return }
        monitor.refresh()
        if let pending = pendingSection {
            section = pending
            pendingSection = nil
        }
        if pendingFindDuplicates {
            pendingFindDuplicates = false
            let minMB = UserDefaults.standard.object(forKey: "dupMinMB") as? Double ?? 5
            let includeLibrary = UserDefaults.standard.bool(forKey: "dupIncludeLibrary")
            findDuplicates(minSize: Int64(minMB * 1_000_000), includeLibrary: includeLibrary)
        }
        if !pendingTrayPaths.isEmpty {
            for path in pendingTrayPaths { tray.add(url: URL(fileURLWithPath: path), session: s) }
            pendingTrayPaths = []
            showTray = true
            if pendingCommitTray {
                pendingCommitTray = false
                Task { await commitTray(permanently: false) }
            }
        }
        // Record this scan, then compare against earlier ones.
        let snapshot = HistoryStore.makeSnapshot(root: root)
        let rootPath = root.path
        Task.detached(priority: .utility) {
            HistoryStore.save(snapshot)
            let list = HistoryStore.list(rootPath: rootPath)
            await MainActor.run { [weak self] in self?.history = list }
        }
        refreshInsights()
    }

    func refreshInsights() {
        guard let root = session?.root else { return }
        insightsLoading = true
        let box = NodeBox(root)
        let patterns = PatternFindsBox(session?.patternFinds)
        Task.detached(priority: .utility) {
            let found = InsightEngine.run(root: box.node, patterns: patterns.finds)
            await MainActor.run { [weak self] in
                self?.insights = found
                self?.insightsLoading = false
                // Items deleted while this ran are no longer in the tree.
                self?.pruneAfterDelete()
            }
        }
    }

    // MARK: Duplicates

    func findDuplicates(minSize: Int64, includeLibrary: Bool) {
        guard let root = session?.root else { return }
        dupProgress?.cancel()
        let p = DuplicateProgress()
        dupProgress = p
        duplicatesState = .running
        duplicates = []
        let box = NodeBox(root)
        let poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                self?.duplicateProgress = p.value
            }
        }
        Task.detached(priority: .userInitiated) {
            let groups = DuplicateFinder.find(root: box.node, minSize: minSize, includeLibrary: includeLibrary, progress: p)
            await MainActor.run { [weak self] in
                poll.cancel()
                guard let self, self.dupProgress === p else { return }
                self.duplicates = groups
                self.duplicatesState = p.isCancelled ? .idle : .done
                self.pruneAfterDelete()
            }
        }
    }

    func cancelDuplicates() {
        dupProgress?.cancel()
        duplicatesState = .idle
    }

    /// Keeps only duplicate groups that still have more than one file after a deletion.
    func pruneAfterDelete() {
        guard let root = session?.root else { return }
        duplicates = duplicates.compactMap { g in
            var g = g
            g.files = g.files.filter { $0 === root || $0.isDescendant(of: root) }
            return g.files.count > 1 ? g : nil
        }
        insights = insights.compactMap { i in
            let items = i.items.filter { $0.isDescendant(of: root) }
            return items.isEmpty ? nil : Insight(id: i.id, title: i.title, detail: i.detail, symbol: i.symbol, safety: i.safety, items: items)
        }
    }

    func commitTray(permanently: Bool) async {
        await tray.commit(permanently: permanently, session: session)
        pruneAfterDelete()
        monitor.refresh()
    }

    // MARK: File actions

    func reveal(_ node: FileNode) {
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    func openItem(_ node: FileNode) {
        NSWorkspace.shared.open(node.url)
    }

    func quickLook(_ node: FileNode) {
        guard !node.isSynthetic else { return }
        quickLookURL = quickLookURL == node.url ? nil : node.url
    }

    func copyPath(_ node: FileNode) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.path, forType: .string)
    }

    func showInMap(_ node: FileNode) {
        section = .map
        session?.reveal(node)
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openStorageSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Lets the engine's smart-find candidates cross into a background task.
struct PatternFindsBox: @unchecked Sendable {
    let finds: PatternFinds?
    init(_ f: PatternFinds?) { finds = f }
}

/// Lets a tree cross into a background task.
struct NodeBox: @unchecked Sendable {
    let node: FileNode
    init(_ n: FileNode) { node = n }
}
