import SwiftUI

struct ScanningView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: ScanSession

    /// Share of the volume's used space found so far, when that is knowable.
    private var progress: Double? {
        guard let v = session.target.volume, session.target.isWholeVolume, v.used > 0 else { return nil }
        return min(1, Double(session.liveBytes) / Double(v.used))
    }

    var body: some View {
        VStack(spacing: 0) {
            ScanningMark()
                .padding(.bottom, 26)
            Text("Mapping \(session.target.title)")
                .font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.textDim)
            Text(Fmt.size(session.liveBytes))
                .font(.figure(52, .bold))
                .contentTransition(.numericText())
                .padding(.top, 2)
            HStack(spacing: 6) {
                Text("\(Fmt.count(session.liveFiles)) files")
                if let progress {
                    Text("·")
                    Text("\(Int((progress * 100).rounded()))% of used space")
                }
            }
            .font(.figure(13, .regular)).foregroundStyle(Theme.textDim)
            .padding(.top, 2)
            if let progress {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(Theme.accent)
                    .frame(width: 280)
                    .padding(.top, 22)
            }
            Text(session.livePath)
                .font(.path(11))
                .foregroundStyle(Theme.textFaint)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 520)
                .padding(.top, 18)
                .accessibilityHidden(true)
            Button("Stop") { model.closeScan() }
                .keyboardShortcut(.cancelAction)
                .padding(.top, 22)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }
}

/// The mark's four tiles filling in one after another while a scan runs.
struct ScanningMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            DiskieMark(size: 72)
        } else {
            TimelineView(.animation) { tl in
                let t = tl.date.timeIntervalSinceReferenceDate
                DiskieMark(size: 72, tileScale: (0..<4).map { i in
                    // Each tile breathes a beat after the one before it.
                    let phase = (t * 0.9 - Double(i) * 0.18).truncatingRemainder(dividingBy: 1)
                    let wave = 0.5 - 0.5 * cos(phase * 2 * .pi)
                    return CGFloat(0.72 + 0.28 * wave)
                })
            }
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var monitor: VolumeMonitor
    @State private var dropTargeted = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DiskieMark(size: 44)
                Text("Choose a disk to map")
                    .font(.system(size: 30, weight: .bold)).tracking(-0.6)
                    .padding(.top, 20)
                    .accessibilityAddTraits(.isHeader)
                Text("See what fills your Mac, then clear it out safely.")
                    .font(.system(size: 14)).foregroundStyle(Theme.textDim)
                    .padding(.top, 4)

                Panel {
                    ForEach(Array(monitor.drives.enumerated()), id: \.element.id) { i, v in
                        if i > 0 { Hairline() }
                        VolumeRow(volume: v, primary: v.isRoot) { model.scan(volume: v) }
                    }
                }
                .padding(.top, 28)

                FolderDrop(targeted: dropTargeted) { model.chooseFolder() }
                    .padding(.top, 12)

                if !monitor.diskImages.isEmpty {
                    Text("Disk images")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textDim)
                        .padding(.top, 30).padding(.bottom, 8).padding(.leading, 2)
                    Panel {
                        ForEach(Array(monitor.diskImages.enumerated()), id: \.element.id) { i, v in
                            if i > 0 { Hairline().padding(.leading, 50) }
                            DiskImageRow(volume: v) { model.scan(volume: v) }
                        }
                    }
                }
            }
            .padding(.horizontal, 40).padding(.top, 44).padding(.bottom, 40)
            .frame(maxWidth: 800, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in model.scan(url: url) } }
            }
            return true
        }
        .onAppear { monitor.refresh() }
    }
}

/// One drive: how much is free, how the space splits, and a way in.
struct VolumeRow: View {
    let volume: VolumeInfo
    var primary = false
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 16) {
                Image(nsImage: volume.icon).resizable().frame(width: 44, height: 44)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(volume.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(volume.isRoot ? "Startup disk · \(volume.fileSystem)" : volume.fileSystem)
                            .font(.system(size: 11.5)).foregroundStyle(Theme.textDim).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Fmt.size(volume.available)).font(.figure(17, .bold))
                        Text("free").font(.system(size: 12)).foregroundStyle(Theme.textDim)
                    }
                    CapacityBar(used: volume.usedFraction, purgeable: volume.total > 0 ? Double(volume.purgeable) / Double(volume.total) : 0, height: 7)
                    HStack(spacing: 6) {
                        Text("\(Fmt.size(volume.used)) used of \(Fmt.size(volume.total))")
                        if volume.purgeable > 0 {
                            Text("·")
                            Text("\(Fmt.size(volume.purgeable)) purgeable").foregroundStyle(Theme.purgeable)
                        }
                        Spacer()
                    }
                    .font(.figure(11.5, .regular)).foregroundStyle(Theme.textDim).lineLimit(1)
                }
                Text("Scan")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(primary ? Theme.accentInk : Color.primary)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .background(primary ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(Color.primary.opacity(hover ? 0.16 : 0.10)),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .background(hover ? Theme.wash : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Scan \(volume.name), \(Fmt.size(volume.available)) free of \(Fmt.size(volume.total))")
    }
}

/// Compact row for a mounted disk image, so installers don't look like drives.
struct DiskImageRow: View {
    let volume: VolumeInfo
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(nsImage: volume.icon).resizable().frame(width: 22, height: 22)
                    .accessibilityHidden(true)
                Text(volume.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                Text(Fmt.size(volume.total)).font(.figure(12, .regular)).foregroundStyle(Theme.textDim)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.textFaint)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16).frame(height: 38)
            .background(hover ? Theme.wash : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Disk image mounted at \(volume.url.path)")
    }
}

/// Pick a folder, or drop one anywhere on the window.
struct FolderDrop: View {
    let targeted: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "folder.badge.plus").font(.system(size: 17)).foregroundStyle(targeted ? Theme.accent : Theme.textDim)
                    .frame(width: 44)
                Text("Scan a folder…").font(.system(size: 13, weight: .medium))
                Text(targeted ? "Drop to map this folder" : "or drop one anywhere on this window")
                    .font(.system(size: 12)).foregroundStyle(Theme.textDim)
                Spacer()
                Text("⌘O").font(.system(size: 12)).foregroundStyle(Theme.textFaint)
            }
            .padding(.leading, 18).padding(.trailing, 18).frame(height: 52)
            .background(targeted ? Theme.accent.opacity(0.12) : (hover ? Theme.wash : .clear),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(targeted ? Theme.accent : Color.primary.opacity(0.22)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
