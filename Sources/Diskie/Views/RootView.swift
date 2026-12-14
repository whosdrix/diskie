import SwiftUI
import QuickLook

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var monitor: VolumeMonitor

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
        } detail: {
            Group {
                if let s = model.session {
                    SessionDetail(session: s)
                } else {
                    WelcomeView()
                }
            }
            .toolbar { toolbar }
        }
        .inspector(isPresented: $model.showTray) {
            TrayView(tray: model.tray)
                .inspectorColumnWidth(min: 260, ideal: 300, max: 420)
        }
        .quickLookPreview($model.quickLookURL)
        .onAppear { model.handleLaunchArguments() }
        .diskieAppearance()
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if model.session != nil {
                Button { model.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r")
                    .help("Scan again (⌘R)")
            }
            Button { model.showTray.toggle() } label: {
                Label(model.tray.isEmpty ? "Tray" : Fmt.size(model.tray.total), systemImage: model.tray.isEmpty ? "tray" : "tray.full.fill")
                    .labelStyle(.titleAndIcon)
                    .monospacedDigit()
            }
            .help("Show the Cleanup Tray (⌘T)")
            .keyboardShortcut("t")
        }
    }
}

struct SessionDetail: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: ScanSession

    var body: some View {
        switch session.phase {
        case .scanning:
            ScanningView(session: session)
        case .failed(let message):
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 26)).foregroundStyle(Theme.warn)
                Text("This scan didn't finish").font(.system(size: 17, weight: .semibold))
                Text(message).font(.system(size: 13)).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                Button("Back") { model.closeScan() }.padding(.top, 6)
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)
        case .ready:
            switch model.section {
            case .map: MapView(session: session)
            case .insights: InsightsView(session: session)
            case .duplicates: DuplicatesView()
            case .changes: ChangesView(session: session)
            }
        }
    }
}

/// Follows the system look unless the user picked one in Settings.
struct DiskieAppearance: ViewModifier {
    @AppStorage("appearance") private var appearance = "system"
    func body(content: Content) -> some View {
        content.preferredColorScheme(appearance == "light" ? .light : (appearance == "dark" ? .dark : nil))
    }
}

extension View {
    func diskieAppearance() -> some View { modifier(DiskieAppearance()) }
}

struct Sidebar: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var monitor: VolumeMonitor
    @State private var showImages = false

    var body: some View {
        List {
            if let s = model.session {
                SwiftUI.Section {
                    scanSummary(s)
                        .listRowSeparator(.hidden)
                    ForEach(AppSection.allCases) { sec in
                        SectionRow(section: sec, selected: model.section == sec) { model.section = sec } badge: { badge(sec) }
                            .disabled(s.phase != .ready)
                    }
                } header: { Text("This scan") }
            }

            SwiftUI.Section {
                ForEach(monitor.drives) { v in
                    Button { model.scan(volume: v) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 7) {
                                Image(systemName: v.symbol).font(.system(size: 12)).foregroundStyle(Theme.textDim).frame(width: 18)
                                Text(v.name).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(Fmt.size(v.available)).font(.figure(11, .regular)).foregroundStyle(Theme.textDim)
                            }
                            CapacityBar(used: v.usedFraction, purgeable: v.total > 0 ? Double(v.purgeable) / Double(v.total) : 0, height: 3)
                                .padding(.leading, 25)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Scan \(v.name): \(Fmt.size(v.available)) free of \(Fmt.size(v.total))")
                    .accessibilityLabel("Scan \(v.name), \(Fmt.size(v.available)) free")
                }
                if !monitor.diskImages.isEmpty {
                    DisclosureGroup(isExpanded: $showImages) {
                        ForEach(monitor.diskImages) { v in
                            Button { model.scan(volume: v) } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "opticaldiscdrive").font(.system(size: 12)).foregroundStyle(Theme.textDim).frame(width: 18)
                                    Text(v.name).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    Text(Fmt.size(v.total)).font(.figure(11, .regular)).foregroundStyle(Theme.textDim)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } label: {
                        Text("Disk images (\(monitor.diskImages.count))").foregroundStyle(Theme.textDim)
                    }
                }
                Button { model.chooseFolder() } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "folder.badge.plus").font(.system(size: 12)).foregroundStyle(Theme.textDim).frame(width: 18)
                        Text("Scan a folder…")
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } header: { Text("Disks") }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 7) {
                DiskieMark(size: 15)
                Text("Diskie").font(.system(size: 12, weight: .bold, design: .rounded)).foregroundStyle(Theme.textDim)
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
    }

    private func scanSummary(_ s: ScanSession) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: s.target.isWholeVolume ? "internaldrive" : "folder")
                    .font(.system(size: 12)).foregroundStyle(Theme.textDim)
                Text(s.target.title).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Button { model.closeScan() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless).help("Close this scan")
                .accessibilityLabel("Close this scan")
            }
            if let root = s.root {
                Text(Fmt.size(root.size)).font(.figure(22, .bold))
                    .padding(.top, 2)
                Text("\(Fmt.count(root.fileCount)) files")
                    .font(.figure(11, .regular)).foregroundStyle(Theme.textDim)
                if let d = s.finishedAt {
                    Text("Scanned \(d.formatted(date: .omitted, time: .shortened)) in \(String(format: "%.1f", s.duration)) s")
                        .font(.figure(11, .regular)).foregroundStyle(Theme.textFaint)
                }
            }
        }
        .padding(.top, 2).padding(.bottom, 8)
    }

    @ViewBuilder
    private func badge(_ sec: AppSection) -> some View {
        switch sec {
        case .insights:
            let total = model.insights.reduce(Int64(0)) { $0 + $1.total }
            if total > 0 { Text(Fmt.size(total)).foregroundStyle(Theme.textDim) }
        case .duplicates:
            if model.duplicatesState == .done { Text("\(model.duplicates.count)").foregroundStyle(Theme.textDim) }
        case .changes:
            if model.history.count > 1 {
                let d = model.history[0].total - model.history[1].total
                Text(Fmt.signedSize(d)).foregroundStyle(d > 0 ? Theme.danger : Theme.good)
            }
        case .map:
            EmptyView()
        }
    }
}

/// One of the four views of a scan. The selection is neutral, like Finder's
/// sidebar; only the glyph takes the brand colour.
struct SectionRow<Badge: View>: View {
    let section: AppSection
    let selected: Bool
    let action: () -> Void
    @ViewBuilder var badge: Badge
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: section.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? Theme.accent : Theme.textDim)
                    .frame(width: 18)
                Text(section.title).fontWeight(selected ? .semibold : .regular)
                Spacer(minLength: 4)
                badge.font(.figure(11, .regular))
            }
            .padding(.vertical, 5).padding(.horizontal, 7)
            .background(selected ? Theme.washStrong : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .padding(.horizontal, -7)
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct MenuBarView: View {
    @EnvironmentObject var monitor: VolumeMonitor
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                DiskieMark(size: 15)
                Text("Diskie").font(.system(size: 13, weight: .bold, design: .rounded))
                Spacer()
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            ForEach(monitor.drives) { v in
                Hairline()
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(v.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Fmt.size(v.available)).font(.figure(15, .bold))
                        Text("free").font(.system(size: 11)).foregroundStyle(Theme.textDim)
                    }
                    CapacityBar(used: v.usedFraction, purgeable: v.total > 0 ? Double(v.purgeable) / Double(v.total) : 0, height: 5)
                    HStack {
                        Text("\(Fmt.size(v.used)) used of \(Fmt.size(v.total))")
                        Spacer()
                        if v.purgeable > 0 { Text("\(Fmt.size(v.purgeable)) purgeable").foregroundStyle(Theme.purgeable) }
                    }
                    .font(.figure(10.5, .regular)).foregroundStyle(Theme.textDim)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
            Hairline()
            HStack {
                Button("Open Diskie") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(PrimaryButtonStyle())
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.borderless)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .frame(width: 300)
        .onAppear { monitor.refresh() }
        .diskieAppearance()
    }
}

struct SettingsView: View {
    @AppStorage("showMenuBarItem") private var showMenuBar = true
    @AppStorage("dupMinMB") private var minMB = 5.0
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        Form {
            SwiftUI.Section {
                Picker("Appearance", selection: $appearance) {
                    Text("Match system").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark")
                }
                Toggle("Show free space in the menu bar", isOn: $showMenuBar)
            }
            SwiftUI.Section {
                Picker("Duplicates: ignore files under", selection: $minMB) {
                    Text("1 MB").tag(1.0); Text("5 MB").tag(5.0); Text("25 MB").tag(25.0); Text("100 MB").tag(100.0)
                }
                LabeledContent("Scan history") {
                    Button("Show in Finder") {
                        try? FileManager.default.createDirectory(at: HistoryStore.directory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(HistoryStore.directory)
                    }
                }
            }
            SwiftUI.Section {
                LabeledContent("Full Disk Access") {
                    Button("Open Privacy Settings…") { AppModel.openFullDiskAccessSettings() }
                }
            } footer: {
                Text("Without Full Disk Access, some folders (Mail, Safari, other users) show up as hidden space.")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .diskieAppearance()
    }
}
