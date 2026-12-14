import SwiftUI
import UniformTypeIdentifiers

struct MapView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: ScanSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let current = session.current, let root = session.root {
            VStack(spacing: 0) {
                Breadcrumb(session: session, current: current)
                Hairline()
                if !session.unreadable.isEmpty && current === root {
                    AccessBanner(count: session.unreadable.count)
                    Hairline()
                }
                HSplitView {
                    ZStack {
                        TreemapView(session: session, node: current)
                            .id(current.id)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.975)))
                    }
                    .animation(.easeOut(duration: reduceMotion ? 0.12 : 0.22), value: current.id)
                    .frame(minWidth: 420)
                    VStack(spacing: 0) {
                        TypeBreakdown(session: session, node: current)
                        Hairline()
                        ItemList(session: session, node: current)
                    }
                    .background(Theme.surface)
                    .frame(minWidth: 270, idealWidth: 330, maxWidth: 460)
                }
                Hairline()
                InfoBar(session: session, current: current)
            }
            .background(Theme.canvas)
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.space) {
                if let s = session.selection { model.quickLook(s); return .handled }
                return .ignored
            }
            .onKeyPress(.delete) {
                if let s = session.selection { model.tray.add(s); model.showTray = true; return .handled }
                return .ignored
            }
            .onKeyPress(.return) {
                if let s = session.selection, s.canOpen { session.open(s); return .handled }
                return .ignored
            }
            .onKeyPress(.escape) {
                if current.parent != nil { session.goUp(); return .handled }
                return .ignored
            }
        }
    }
}

/// Where you are in the tree, and how big this level is.
struct Breadcrumb: View {
    @ObservedObject var session: ScanSession
    let current: FileNode

    var body: some View {
        HStack(spacing: 8) {
            Button { session.goUp() } label: {
                Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold)).frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(current.parent == nil)
            .keyboardShortcut(.upArrow, modifiers: .command)
            .help("Up one level (⌘↑)")
            .accessibilityLabel("Up one level")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(current.ancestors + [current], id: \.id) { n in
                        Button { session.open(n) } label: {
                            Text(n.displayName)
                                .font(.system(size: 13, weight: n === current ? .semibold : .regular))
                                .foregroundStyle(n === current ? Color.primary : Theme.textDim)
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if n !== current {
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.textFaint)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Fmt.size(current.size)).font(.figure(17, .bold))
                Text("\(Fmt.count(current.fileCount)) files").font(.figure(12, .regular)).foregroundStyle(Theme.textDim)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(.leading, 10).padding(.trailing, 16)
        .frame(height: 40)
    }
}

struct AccessBanner: View {
    let count: Int
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(Theme.warn)
            Text("Diskie couldn't look inside \(Fmt.count(count)) folder\(count == 1 ? "" : "s"). Their space is counted as hidden space.")
                .font(.system(size: 12))
            Spacer()
            Button("Grant Full Disk Access…") { AppModel.openFullDiskAccessSettings() }
                .controlSize(.small)
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
        .background(Theme.warn.opacity(0.09))
    }
}

/// File-type mix of the current folder. Click a type to highlight it on the map.
struct TypeBreakdown: View {
    @ObservedObject var session: ScanSession
    let node: FileNode

    var body: some View {
        let cs = node.categorySizes ?? []
        let total = max(cs.reduce(0, +), 1)
        let cats = FileCategory.allCases.filter { cs.indices.contains($0.rawValue) && Double(cs[$0.rawValue]) / Double(total) > 0.01 }
            .sorted { cs[$0.rawValue] > cs[$1.rawValue] }
        let focus = session.highlightCategory
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("File types").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.textDim)
                Spacer()
                if focus != nil {
                    Button("Show all") { session.highlightCategory = nil }
                        .buttonStyle(.borderless).font(.system(size: 11))
                }
            }
            .frame(height: 14)
            GeometryReader { geo in
                HStack(spacing: 1.5) {
                    ForEach(cats) { c in
                        Rectangle().fill(c.color)
                            .frame(width: max(2, (geo.size.width - CGFloat(cats.count) * 1.5) * CGFloat(Double(cs[c.rawValue]) / Double(total))))
                            .opacity(focus == nil || focus == c ? 1 : 0.22)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            }
            .frame(height: 8)
            .accessibilityHidden(true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], alignment: .leading, spacing: 5) {
                ForEach(cats) { c in
                    Button {
                        session.highlightCategory = focus == c ? nil : c
                    } label: {
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 2.5, style: .continuous).fill(c.color).frame(width: 9, height: 9)
                                .overlay(RoundedRectangle(cornerRadius: 2.5, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5))
                            Text(c.title).font(.system(size: 11.5, weight: focus == c ? .semibold : .regular)).lineLimit(1)
                            Spacer(minLength: 2)
                            Text(Fmt.size(cs[c.rawValue])).font(.figure(10.5, .regular)).foregroundStyle(Theme.textDim)
                                .lineLimit(1).fixedSize()
                        }
                        .opacity(focus == nil || focus == c ? 1 : 0.45)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Highlight \(c.title.lowercased()) on the map")
                    .accessibilityLabel("\(c.title), \(Fmt.size(cs[c.rawValue]))")
                    .accessibilityHint("Highlights this type on the map")
                    .accessibilityAddTraits(focus == c ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }
}

/// The current folder's items, largest first. Each row's tint is its share.
struct ItemList: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: ScanSession
    let node: FileNode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let parentSize = max(node.size, 1)
        let topSize = max(node.children.first?.size ?? 1, 1)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(node.children, id: \.id) { child in
                        ItemRow(node: child, parentSize: parentSize, topSize: topSize,
                                isSelected: child === session.selection,
                                isHovered: child === session.hovered,
                                inTray: model.tray.contains(child.path))
                            .id(child.id)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { session.open(child) }
                            .onTapGesture { session.selection = child }
                            .onHover { inside in if inside { session.hovered = child } }
                            .contextMenu { NodeMenu(node: child, session: session) }
                            .onDrag {
                                child.isSynthetic ? NSItemProvider() : NSItemProvider(object: child.url as NSURL)
                            }
                    }
                }
                .padding(8)
            }
            .onChange(of: session.selection) { _, sel in
                if let sel, sel.parent === node {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(sel.id, anchor: .center) }
                }
            }
        }
    }
}

struct ItemRow: View {
    let node: FileNode
    let parentSize: Int64
    let topSize: Int64
    let isSelected: Bool
    let isHovered: Bool
    let inTray: Bool

    var body: some View {
        HStack(spacing: 9) {
            NodeIcon(node: node, size: 20)
            Text(node.displayName).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
            if node.canOpen {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Theme.textFaint)
                    .accessibilityHidden(true)
            }
            if inTray {
                Image(systemName: "tray.full.fill").font(.system(size: 9)).foregroundStyle(Theme.accent)
                    .accessibilityLabel("In the Cleanup Tray")
            }
            Spacer(minLength: 6)
            Text(Fmt.size(node.size)).font(.figure(12)).lineLimit(1).fixedSize()
            Text(Fmt.percent(node.size, of: parentSize)).font(.figure(10.5, .regular)).foregroundStyle(Theme.textDim)
                .frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, 9)
        .frame(height: 32)
        .background(alignment: .leading) {
            // Share bar, relative to the largest item so the ranking reads at a glance.
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Theme.color(for: node).opacity(0.20))
                    .frame(width: max(3, g.size.width * CGFloat(Double(node.size) / Double(topSize))))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Theme.washStrong : (isHovered ? Theme.wash : .clear))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.primary.opacity(isSelected ? 0.85 : 0), lineWidth: 1.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isSelected, .isButton] : .isButton)
    }
}

struct NodeIcon: View {
    let node: FileNode
    var size: CGFloat = 20

    var body: some View {
        Group {
            switch node.kind {
            case .hidden:
                Image(systemName: "eye.slash").foregroundStyle(Theme.textDim)
            case .purgeable:
                Image(systemName: "arrow.3.trianglepath").foregroundStyle(Theme.purgeable)
            default:
                Image(nsImage: IconCache.icon(for: node.path))
                    .resizable()
            }
        }
        .frame(width: size, height: size)
    }
}

enum IconCache {
    private static let cache = NSCache<NSString, NSImage>()
    static func icon(for path: String) -> NSImage {
        if let i = cache.object(forKey: path as NSString) { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        i.size = NSSize(width: 32, height: 32)
        cache.setObject(i, forKey: path as NSString)
        return i
    }
}

/// Bottom strip: details for the hovered or selected item, with its actions.
struct InfoBar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: ScanSession
    let current: FileNode

    var body: some View {
        let focus = session.hovered ?? session.selection
        HStack(alignment: .center, spacing: 12) {
            if let n = focus {
                NodeIcon(node: n, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(n.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        if !n.isSynthetic {
                            Text(facts(n)).font(.figure(11.5, .regular)).foregroundStyle(Theme.textDim).lineLimit(1)
                        }
                    }
                    if n.isSynthetic {
                        Text(about(n)).font(.system(size: 11)).foregroundStyle(Theme.textDim).lineLimit(2)
                    } else {
                        Text(n.path.tildePath).font(.path(10.5)).foregroundStyle(Theme.textDim).lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !n.isSynthetic, n === session.selection {
                    HStack(spacing: 6) {
                        Button { model.quickLook(n) } label: { Image(systemName: "eye") }
                            .help("Quick Look (Space)").accessibilityLabel("Quick Look")
                        Button { model.reveal(n) } label: { Image(systemName: "folder") }
                            .help("Reveal in Finder").accessibilityLabel("Reveal in Finder")
                        Button { model.tray.add(n); model.showTray = true } label: {
                            Label("Add to tray", systemImage: "tray.and.arrow.down")
                        }
                        .disabled(Protected.isProtected(n.path) || model.tray.contains(n.path))
                        .help("Add to the Cleanup Tray (⌫)")
                    }
                    .fixedSize()
                }
            } else {
                Image(systemName: "cursorarrow.motionlines").font(.system(size: 13)).foregroundStyle(Theme.textFaint)
                    .accessibilityHidden(true)
                Text("Hover to inspect · click to select · double-click to zoom in · Esc to go back")
                    .font(.system(size: 12)).foregroundStyle(Theme.textDim)
                Spacer()
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(Theme.surface)
    }

    private func facts(_ n: FileNode) -> String {
        var parts = [Fmt.size(n.size)]
        if let p = n.parent { parts.append("\(Fmt.percent(n.size, of: p.size)) of \(p.displayName)") }
        if n.isFolderLike { parts.append("\(Fmt.count(n.fileCount)) files") }
        if let d = n.modifiedDate { parts.append("modified \(Fmt.date(d))") }
        return parts.joined(separator: "  ·  ")
    }

    private func about(_ n: FileNode) -> String {
        if n.kind == .hidden {
            var s = "\(Fmt.size(n.size)) the disk reports as used that no readable file explains: other APFS volumes (VM, Preboot, Recovery), Time Machine snapshots, and folders Diskie wasn't allowed to read."
            if !session.localSnapshots.isEmpty { s += " \(session.localSnapshots.count) local snapshot(s) found." }
            return s
        }
        return "\(Fmt.size(n.size)) macOS can free by itself when space runs low (caches, local snapshots, iCloud files kept offline)."
    }
}
