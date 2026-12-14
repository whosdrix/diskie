import SwiftUI

struct DuplicatesView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("dupMinMB") private var minMB = 5.0
    @AppStorage("dupIncludeLibrary") private var includeLibrary = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                PageHeader(title: "Duplicates",
                           subtitle: "Files with exactly the same content, checked byte for byte with SHA-256.")
                HStack(spacing: 14) {
                    Text("Ignore files under")
                    Picker("Ignore files under", selection: $minMB) {
                        Text("1 MB").tag(1.0); Text("5 MB").tag(5.0); Text("25 MB").tag(25.0); Text("100 MB").tag(100.0)
                    }
                    .labelsHidden().frame(width: 92)
                    Toggle("Include Library and app bundles", isOn: $includeLibrary)
                    Spacer()
                    switch model.duplicatesState {
                    case .running:
                        let p = model.duplicateProgress
                        ProgressView(value: Double(p.done), total: Double(max(p.total, 1)))
                            .tint(Theme.accent).frame(width: 160)
                        Button("Stop") { model.cancelDuplicates() }
                    default:
                        Button(model.duplicatesState == .done ? "Search again" : "Find duplicates") {
                            model.findDuplicates(minSize: Int64(minMB * 1_000_000), includeLibrary: includeLibrary)
                        }
                        .buttonStyle(PrimaryButtonStyle(large: true))
                    }
                }
                .font(.system(size: 13))
            }
            .padding(.horizontal, 32).padding(.top, 28).padding(.bottom, 16)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity)

            Hairline()

            if model.duplicatesState == .done {
                let wasted = model.duplicates.reduce(Int64(0)) { $0 + $1.wasted }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Fmt.size(wasted)).font(.figure(20, .bold))
                    Text("in extra copies · \(model.duplicates.count) group\(model.duplicates.count == 1 ? "" : "s")")
                        .font(.figure(12.5, .regular)).foregroundStyle(Theme.textDim)
                    Spacer()
                    Button("Add every extra copy to tray") {
                        for g in model.duplicates {
                            let keep = g.suggestedKeep
                            model.tray.add(g.files.filter { $0 !== keep })
                        }
                        model.showTray = true
                    }
                    .disabled(model.duplicates.isEmpty)
                }
                .padding(.horizontal, 32).padding(.vertical, 12)
                .frame(maxWidth: 960, alignment: .leading)
                .frame(maxWidth: .infinity)
                if model.duplicates.isEmpty {
                    emptyState("checkmark.circle", "No duplicates found", "No two files in this scan above the size limit have the same content.")
                } else {
                    List {
                        ForEach(model.duplicates) { g in
                            DuplicateGroupRow(group: g)
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 4, leading: 24, bottom: 4, trailing: 24))
                                .frame(maxWidth: 912)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            } else if model.duplicatesState == .running {
                let p = model.duplicateProgress
                emptyState("square.on.square", "Comparing files…", "\(Fmt.count(p.done)) of \(Fmt.count(p.total)) candidates checked.")
            } else {
                emptyState("square.on.square", "Find identical files",
                           "Diskie only reads files that share a size with another file, so this is quick even on big disks.")
            }
        }
        .background(Theme.canvas)
    }

    private func emptyState(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 28, weight: .light)).foregroundStyle(Theme.textFaint)
                .padding(.bottom, 4)
            Text(title).font(.system(size: 15, weight: .semibold))
            Text(detail).font(.figure(12.5, .regular)).foregroundStyle(Theme.textDim)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct DuplicateGroupRow: View {
    @EnvironmentObject var model: AppModel
    let group: DuplicateGroup

    var body: some View {
        let keep = group.suggestedKeep
        Panel {
            HStack(spacing: 10) {
                NodeIcon(node: group.files[0], size: 22)
                Text(group.files[0].name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text("\(group.files.count) copies × \(Fmt.size(group.size))").font(.figure(11.5, .regular)).foregroundStyle(Theme.textDim)
                    .lineLimit(1).fixedSize()
                Spacer(minLength: 8)
                Text("\(Fmt.size(group.wasted)) extra").font(.figure(12.5, .bold)).foregroundStyle(Theme.warn)
                    .lineLimit(1).fixedSize()
                Button("Keep oldest") { model.tray.add(group.files.filter { $0 !== keep }); model.showTray = true }
                    .controlSize(.small)
                    .help("Add every copy except the oldest to the tray")
            }
            .padding(.horizontal, 14).frame(height: 42)
            Hairline()
            VStack(spacing: 0) {
                ForEach(group.files, id: \.id) { f in
                    HStack(spacing: 8) {
                        Group {
                            if f === keep { Tag(text: "Keep", color: Theme.good) } else { Color.clear }
                        }
                        .frame(width: 32, alignment: .leading)
                        Text(f.path.tildePath)
                            .font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(f === keep ? Color.primary : Theme.textDim)
                        Spacer()
                        Text(Fmt.date(f.modifiedDate)).font(.figure(10.5, .regular)).foregroundStyle(Theme.textDim)
                        Button { model.tray.add(f) } label: {
                            Image(systemName: model.tray.contains(f.path) ? "checkmark.circle.fill" : "plus.circle")
                        }
                        .buttonStyle(.borderless)
                        .disabled(model.tray.contains(f.path))
                        .accessibilityLabel("Add this copy to the tray")
                    }
                    .frame(height: 26)
                    .contextMenu {
                        Button("Quick Look") { model.quickLook(f) }
                        Button("Reveal in Finder") { model.reveal(f) }
                        Button("Show in Map") { model.showInMap(f) }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 5)
        }
    }
}
