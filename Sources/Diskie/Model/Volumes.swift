import AppKit
import DiskArbitration

struct VolumeInfo: Identifiable, Hashable {
    let url: URL
    let name: String
    let total: Int64
    let available: Int64
    let availableForImportant: Int64
    let isRoot: Bool
    let isInternal: Bool
    let isRemovable: Bool
    let fileSystem: String
    /// A mounted .dmg (installers and the like), not a physical drive.
    let isDiskImage: Bool

    var id: String { url.path }
    var used: Int64 { max(0, total - available) }
    /// Space macOS reports it can free on demand. Counted as used.
    var purgeable: Int64 { max(0, availableForImportant - available) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    var symbol: String {
        if isRoot { return "internaldrive.fill" }
        if isRemovable || !isInternal { return "externaldrive.fill" }
        return "internaldrive"
    }

    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }

    static func load(url: URL) -> VolumeInfo? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeIsRootFileSystemKey,
            .volumeIsInternalKey, .volumeIsRemovableKey, .volumeLocalizedFormatDescriptionKey
        ]
        guard let v = try? url.resourceValues(forKeys: keys), let total = v.volumeTotalCapacity else { return nil }
        let avail = Int64(v.volumeAvailableCapacity ?? 0)
        let important = v.volumeAvailableCapacityForImportantUsage ?? avail
        return VolumeInfo(
            url: url,
            name: v.volumeLocalizedName ?? v.volumeName ?? url.lastPathComponent,
            total: Int64(total),
            available: avail,
            availableForImportant: max(important, avail),
            isRoot: v.volumeIsRootFileSystem ?? (url.path == "/"),
            isInternal: v.volumeIsInternal ?? false,
            isRemovable: v.volumeIsRemovable ?? false,
            fileSystem: v.volumeLocalizedFormatDescription ?? "",
            isDiskImage: isDiskImage(url: url)
        )
    }

    /// DiskArbitration reports a device model of "Disk Image" for mounted .dmg files.
    private static func isDiskImage(url: URL) -> Bool {
        guard let session = DASessionCreate(kCFAllocatorDefault),
              let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let desc = DADiskCopyDescription(disk) as? [CFString: Any]
        else { return false }
        let model = (desc[kDADiskDescriptionDeviceModelKey] as? String)?.trimmingCharacters(in: .whitespaces)
        return model == "Disk Image"
    }

    static func mounted() -> [VolumeInfo] {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return urls.compactMap(load(url:)).filter { $0.total > 0 }
            .sorted { ($0.isRoot ? 0 : 1, $0.name) < ($1.isRoot ? 0 : 1, $1.name) }
    }
}

/// Keeps the startup disk's free space fresh for the menu bar.
@MainActor
final class VolumeMonitor: ObservableObject {
    @Published private(set) var volumes: [VolumeInfo] = []
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() { volumes = VolumeInfo.mounted() }
    var startup: VolumeInfo? { volumes.first(where: \.isRoot) ?? volumes.first }
    /// Real drives: internal, external and network volumes.
    var drives: [VolumeInfo] { volumes.filter { !$0.isDiskImage } }
    /// Mounted .dmg files, kept apart from real drives.
    var diskImages: [VolumeInfo] { volumes.filter(\.isDiskImage) }
}
