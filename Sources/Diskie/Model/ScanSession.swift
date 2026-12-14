import SwiftUI

/// What the user asked to scan.
struct ScanTarget: Hashable {
    let url: URL
    let volume: VolumeInfo?

    var title: String {
        if let volume, volume.url.path == url.path { return volume.name }
        return url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
    }
    var isWholeVolume: Bool { volume?.url.path == url.path }
    var isStartupDisk: Bool { url.path == "/" }
}

/// One scan of a disk or folder, and the user's position inside it.
@MainActor
final class ScanSession: ObservableObject, Identifiable {
    enum Phase: Equatable { case scanning, ready, failed(String) }

    let id = UUID()
    let target: ScanTarget
    @Published var phase: Phase = .scanning
    @Published private(set) var root: FileNode?
    @Published var current: FileNode?
    @Published var selection: FileNode?
    @Published var hovered: FileNode?
    @Published var highlightCategory: FileCategory?
    /// Bumped whenever the tree changes (items deleted), so views redraw.
    @Published private(set) var version = 0

    @Published private(set) var liveFiles = 0
    @Published private(set) var liveBytes: Int64 = 0
    @Published private(set) var livePath = ""
    @Published private(set) var unreadable: [String] = []
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var finishedAt: Date?
    @Published private(set) var localSnapshots: [String] = []
    /// Smart-find candidates the engine collected during the scan.
    private(set) var patternFinds: PatternFinds?

    private let progress = ScanProgress()
    private var pollTask: Task<Void, Never>?

    init(target: ScanTarget) { self.target = target }

    func start(onFinish: @escaping @MainActor (ScanSession) -> Void) {
        let target = self.target
        let progress = self.progress
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard let self else { return }
                let s = progress.snapshot
                self.liveFiles = s.files
                self.liveBytes = s.bytes
                self.livePath = s.path
            }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            weak let session = self
            let isStartup = target.isStartupDisk
            let result = Scanner.scan(
                path: target.url.path,
                crossDevices: isStartup,
                prune: isStartup ? Scanner.startupDiskPrune : [],
                progress: progress
            )
            let snapshots = target.isWholeVolume ? Self.listLocalSnapshots(volume: target.url.path) : []
            await MainActor.run {
                guard let self = session else { return }
                self.pollTask?.cancel()
                if result.cancelled {
                    self.phase = .failed("Scan cancelled")
                    return
                }
                self.finish(result: result, snapshots: snapshots)
                onFinish(self)
            }
        }
    }

    func cancel() {
        progress.cancel()
        pollTask?.cancel()
    }

    private func finish(result: ScanResult, snapshots: [String]) {
        let root = result.root
        if let vol = target.volume.flatMap({ VolumeInfo.load(url: $0.url) }), target.isWholeVolume {
            addHiddenSpace(to: root, volume: vol)
        }
        self.root = root
        self.current = root
        self.unreadable = result.unreadable
        self.patternFinds = result.patternFinds
        self.duration = result.duration
        self.localSnapshots = snapshots
        self.finishedAt = Date()
        self.liveFiles = root.fileCount
        self.phase = .ready
    }

    /// Adds synthetic items so the map adds up to what the volume says is used.
    private func addHiddenSpace(to root: FileNode, volume: VolumeInfo) {
        let purgeable = volume.purgeable
        let hidden = volume.used - purgeable - root.size
        if purgeable > 0 {
            let n = FileNode(name: "Purgeable space", kind: .purgeable)
            n.size = purgeable
            n.parent = root
            root.children.append(n)
            root.size += purgeable
        }
        if hidden > 64 * 1024 * 1024 {
            let n = FileNode(name: "Hidden space", kind: .hidden)
            n.size = hidden
            n.parent = root
            root.children.append(n)
            root.size += hidden
        }
        root.children.sort { $0.size > $1.size }
    }

    nonisolated static func listLocalSnapshots(volume: String) -> [String] {
        let out = Shell.run("/usr/bin/tmutil", ["listlocalsnapshots", volume])
        return out.output.split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("com.apple") }
    }

    // MARK: Navigation

    func open(_ node: FileNode) {
        guard node.canOpen else { selection = node; return }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            current = node
            selection = nil
            hovered = nil
        }
    }

    func goUp() {
        guard let parent = current?.parent else { return }
        let from = current
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            current = parent
            selection = from
        }
    }

    func reveal(_ node: FileNode) {
        if let p = node.parent, p !== current { open(p) }
        selection = node
    }

    /// Removes deleted items from the tree.
    func remove(paths: [String]) {
        guard let root else { return }
        let currentPath = current?.path
        for p in paths {
            if let n = root.find(path: p), n !== root { n.detach() }
        }
        if let c = current, c !== root, !c.isDescendant(of: root) {
            // The folder on screen was deleted: show the closest folder that is left.
            var p = (currentPath ?? root.path) as NSString
            var target: FileNode? = nil
            while target == nil, p.length > 1 {
                p = p.deletingLastPathComponent as NSString
                target = root.find(path: p as String)
            }
            current = target ?? root
        }
        if let s = selection, !s.isDescendant(of: root) { selection = nil }
        hovered = nil
        version += 1
    }
}

enum Shell {
    struct Result { let status: Int32; let output: String }

    static func run(_ launchPath: String, _ args: [String]) -> Result {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return Result(status: -1, output: error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return Result(status: p.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }
}
