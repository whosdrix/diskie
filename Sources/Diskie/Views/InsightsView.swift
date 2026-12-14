import SwiftUI

struct InsightsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: ScanSession
    @State private var expanded: Set<String> = []
    @State private var thinOutput: String?
    @State private var thinning = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if session.target.isWholeVolume { hiddenSpaceCard }
                if model.insightsLoading {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Looking for reclaimable space…") }
                        .font(.system(size: 13)).foregroundStyle(Theme.textDim)
                } else if model.insights.isEmpty {
                    Text("Nothing obvious to clean up in this scan. Try scanning your whole startup disk.")
                        .font(.system(size: 13)).foregroundStyle(Theme.textDim)
                } else {
                    Panel {
                        ForEach(Array(model.insights.enumerated()), id: \.element.id) { i, insight in
                            if i > 0 { Hairline() }
                            InsightCard(insight: insight, expanded: expanded.contains(insight.id)) {
                                if expanded.contains(insight.id) { expanded.remove(insight.id) } else { expanded.insert(insight.id) }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 32)
            .frame(maxWidth: 900, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.canvas)
    }

    private var header: some View {
        let safe = model.insights.filter { $0.safety == .safe }.reduce(Int64(0)) { $0 + $1.total }
        let all = model.insights.reduce(Int64(0)) { $0 + $1.total }
        return VStack(alignment: .leading, spacing: 22) {
            PageHeader(title: "Smart finds",
                       subtitle: "Diskie looked through this scan for space you probably don't need. Each group says how sure it is.")
            HStack(alignment: .lastTextBaseline, spacing: 36) {
                figure(Fmt.size(safe), "safe to clear", Theme.good)
                figure(Fmt.size(all), "found in total", Color.primary)
                Spacer()
                Button("Add all safe items to tray") {
                    for i in model.insights where i.safety == .safe { model.tray.add(i.items) }
                    model.showTray = true
                }
                .buttonStyle(PrimaryButtonStyle(large: true))
                .disabled(safe == 0)
            }
        }
    }

    private func figure(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.figure(30, .bold)).foregroundStyle(color).lineLimit(1).fixedSize()
            Text(label).font(.system(size: 12)).foregroundStyle(Theme.textDim)
        }
        .accessibilityElement(children: .combine)
    }

    private var hiddenSpaceCard: some View {
        let hidden = session.root?.children.first { $0.kind == .hidden }?.size ?? 0
        let purge = session.root?.children.first { $0.kind == .purgeable }?.size ?? 0
        return Panel {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Image(systemName: "eye.slash").font(.system(size: 13)).foregroundStyle(Theme.purgeable).frame(width: 26, alignment: .leading)
                    Text("Hidden and purgeable space").font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(Fmt.size(hidden + purge)).font(.figure(17, .bold))
                }
                Text("\(Fmt.size(purge)) is purgeable: macOS frees it on its own when an app needs room. \(Fmt.size(hidden)) is hidden: system volumes, Time Machine local snapshots (\(session.localSnapshots.count) found), and folders Diskie can't read without Full Disk Access.")
                    .font(.system(size: 12.5)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 34)
                HStack {
                    if !session.localSnapshots.isEmpty {
                        Button(thinning ? "Thinning…" : "Thin local snapshots") { thin() }.disabled(thinning)
                    }
                    if !session.unreadable.isEmpty {
                        Button("Grant Full Disk Access…") { AppModel.openFullDiskAccessSettings() }
                    }
                    Button("Open Storage Settings") { AppModel.openStorageSettings() }
                }
                .controlSize(.small)
                .padding(.leading, 34).padding(.top, 2)
                if let thinOutput {
                    Text(thinOutput).font(.path(11)).foregroundStyle(Theme.textDim).padding(.leading, 34)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func thin() {
        thinning = true
        let path = session.target.url.path
        Task.detached {
            // Ask macOS to reclaim as much snapshot space as it can (urgency 4 = highest).
            let r = Shell.run("/usr/bin/tmutil", ["thinlocalsnapshots", path, "999999999999", "4"])
            await MainActor.run {
                thinOutput = r.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Done. Rescan to see the new numbers." : r.output
                thinning = false
            }
        }
    }
}

struct InsightCard: View {
    @EnvironmentObject var model: AppModel
    let insight: Insight
    let expanded: Bool
    let toggle: () -> Void

    var body: some View {
        let tone = Theme.safetyColor(insight.safety)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: insight.symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(tone)
                    .frame(width: 26, height: 20, alignment: .leading)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(insight.title).font(.system(size: 14, weight: .semibold))
                        Tag(text: insight.safety.label, color: tone)
                    }
                    Text(insight.detail).font(.system(size: 12.5)).foregroundStyle(Theme.textDim).fixedSize(horizontal: false, vertical: true)
                    Button(action: toggle) {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                            Text("\(insight.items.count) item\(insight.items.count == 1 ? "" : "s")").font(.figure(11.5, .medium))
                        }
                        .foregroundStyle(Theme.textDim)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? "Hide items" : "Show items")
                    .padding(.top, 1)
                }
                Spacer(minLength: 16)
                VStack(alignment: .trailing, spacing: 8) {
                    Text(Fmt.size(insight.total)).font(.figure(17, .bold)).lineLimit(1).fixedSize()
                    Button("Add to tray") { model.tray.add(insight.items); model.showTray = true }
                        .controlSize(.small)
                        .accessibilityLabel("Add all \(insight.title) to the tray")
                }
            }
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
            if expanded {
                VStack(spacing: 0) {
                    ForEach(insight.items.prefix(200), id: \.id) { n in
                        HStack(spacing: 8) {
                            NodeIcon(node: n, size: 16)
                            Text(n.path.tildePath)
                                .font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if let d = n.modifiedDate { Text(Fmt.date(d)).font(.figure(10.5, .regular)).foregroundStyle(Theme.textDim) }
                            Text(Fmt.size(n.size)).font(.figure(11.5)).frame(width: 76, alignment: .trailing)
                            Button { model.tray.add(n) } label: {
                                Image(systemName: model.tray.contains(n.path) ? "checkmark.circle.fill" : "plus.circle")
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.tray.contains(n.path))
                            .accessibilityLabel("Add \(n.displayName) to the tray")
                        }
                        .frame(height: 26)
                        .contextMenu {
                            Button("Show in Map") { model.showInMap(n) }
                            Button("Reveal in Finder") { model.reveal(n) }
                            Button("Quick Look") { model.quickLook(n) }
                        }
                    }
                }
                .padding(.leading, 50).padding(.trailing, 16).padding(.vertical, 6)
                .background(Theme.wash)
            }
        }
    }
}
