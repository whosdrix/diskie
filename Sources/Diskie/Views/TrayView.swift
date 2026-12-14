import SwiftUI

/// The Cleanup Tray: items set aside for deletion, reviewed in one place.
struct TrayView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var tray: CleanupTray
    @State private var confirmPermanent = false
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Cleanup Tray").font(.system(size: 13, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !tray.isEmpty {
                    Button("Clear") { tray.clear() }.buttonStyle(.borderless).font(.system(size: 11))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            Hairline()

            if tray.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 26, weight: .light)).foregroundStyle(Theme.textFaint)
                        .padding(.bottom, 4)
                    Text("Nothing here yet").font(.system(size: 13, weight: .semibold))
                    Text("Drag items here, press ⌫ on a selected item, or use “Add to tray”. Nothing is deleted until you confirm.")
                        .font(.system(size: 11.5)).foregroundStyle(Theme.textDim).multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(tray.items) { item in
                        HStack(spacing: 9) {
                            Image(nsImage: IconCache.icon(for: item.path)).resizable().frame(width: 22, height: 22)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                                Text((item.path as NSString).deletingLastPathComponent.tildePath)
                                    .font(.system(size: 10.5)).foregroundStyle(Theme.textDim).lineLimit(1).truncationMode(.head)
                            }
                            Spacer(minLength: 6)
                            Text(Fmt.size(item.size)).font(.figure(12)).fixedSize()
                            Button { tray.remove(item) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 18, height: 18) }
                                .buttonStyle(.borderless).foregroundStyle(Theme.textDim)
                                .help("Remove from the tray").accessibilityLabel("Remove \(item.name) from the tray")
                        }
                        .padding(.vertical, 3)
                        .listRowBackground(Color.clear)
                        .contextMenu {
                            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                            Button("Remove from Tray") { tray.remove(item) }
                        }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }

            Hairline()
            VStack(spacing: 10) {
                if let r = tray.lastReport {
                    Text(r).font(.system(size: 11)).foregroundStyle(Theme.textDim)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(alignment: .firstTextBaseline) {
                    Text("\(tray.items.count) item\(tray.items.count == 1 ? "" : "s")").font(.figure(11.5, .regular)).foregroundStyle(Theme.textDim)
                    Spacer()
                    Text(Fmt.size(tray.total)).font(.figure(24, .bold))
                        .contentTransition(.numericText())
                }
                Button {
                    Task { await model.commitTray(permanently: false) }
                } label: {
                    HStack(spacing: 7) {
                        if tray.isWorking { ProgressView().controlSize(.small) }
                        Text("Move to Trash")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle(large: true))
                .disabled(tray.isEmpty || tray.isWorking)
                Button("Delete immediately…") { confirmPermanent = true }
                    .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(tray.isEmpty ? Theme.textFaint : Theme.danger)
                    .disabled(tray.isEmpty || tray.isWorking)
            }
            .padding(14)
        }
        .background(dropTargeted ? Theme.accent.opacity(0.10) : Theme.surface)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.tray.add(url: url, session: model.session) } }
                }
            }
            return true
        }
        .confirmationDialog("Delete \(tray.items.count) items for good?", isPresented: $confirmPermanent) {
            Button("Delete \(Fmt.size(tray.total)) permanently", role: .destructive) {
                Task { await model.commitTray(permanently: true) }
            }
        } message: {
            Text("They skip the Trash and can't be recovered.")
        }
    }
}
