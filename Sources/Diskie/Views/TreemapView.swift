import SwiftUI

/// The space map: nested tiles sized by how much space each item takes.
///
/// Folders that are drawn open are quiet neutral groups with a name strip;
/// colour belongs only to the leaves, so the eye lands on what actually takes
/// the space. A closed folder carries a thin strip along its base showing the
/// mix of file types inside.
struct TreemapView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var session: ScanSession
    let node: FileNode

    @Environment(\.colorScheme) private var scheme
    @State private var tiles: [Tile] = []
    @State private var layoutKey = ""

    var body: some View {
        GeometryReader { geo in
            let key = "\(ObjectIdentifier(node).hashValue)-\(session.version)-\(Int(geo.size.width))x\(Int(geo.size.height))"
            Canvas { ctx, size in
                draw(ctx: &ctx)
            }
            .onAppear { relayout(size: geo.size, key: key) }
            .onChange(of: key) { _, k in relayout(size: geo.size, key: k) }
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): session.hovered = hit(p)?.node
                case .ended: session.hovered = nil
                }
            }
            .gesture(
                SpatialTapGesture(count: 2).onEnded { v in
                    guard let t = hit(v.location) else { return }
                    if let n = t.node, n.canOpen { session.open(n) }
                    else if t.parent !== node { session.open(t.parent) }
                }
                .exclusively(before: SpatialTapGesture(count: 1).onEnded { v in
                    session.selection = hit(v.location)?.node
                })
            )
            .contextMenu {
                if let n = session.hovered ?? session.selection {
                    NodeMenu(node: n, session: session)
                }
            }
        }
        .background(Theme.canvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Space map of \(node.displayName)")
        .accessibilityChildren {
            ForEach(node.children.prefix(60), id: \.id) { child in
                Button("\(child.displayName), \(Fmt.size(child.size))") { session.selection = child }
            }
        }
    }

    private func relayout(size: CGSize, key: String) {
        guard key != layoutKey else { return }
        layoutKey = key
        tiles = TreemapLayout.tiles(for: node, in: CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8))
    }

    private func hit(_ p: CGPoint) -> Tile? {
        tiles.last { $0.rect.contains(p) }
    }

    // MARK: Drawing

    private func radius(_ t: Tile) -> CGFloat {
        let base: CGFloat = t.depth == 1 ? 8 : (t.depth == 2 ? 5 : 3.5)
        return min(base, min(t.rect.width, t.rect.height) / 3)
    }

    private func draw(ctx: inout GraphicsContext) {
        let hovered = session.hovered
        let selected = session.selection
        let focus = session.highlightCategory
        let dark = scheme == .dark
        var hoverTile: Tile?
        var selectedTile: Tile?

        for t in tiles {
            let path = Path(roundedRect: t.rect, cornerRadius: radius(t), style: .continuous)

            guard let n = t.node else {
                drawSmaller(&ctx, t, path: path)
                continue
            }
            if n === selected { selectedTile = t }
            if n === hovered { hoverTile = t }

            if t.hasChildrenDrawn {
                // An open folder: a neutral group, one step lighter per level.
                ctx.fill(path, with: .color(Color.primary.opacity(dark ? 0.055 : 0.05)))
                let h = TreemapLayout.headerHeight(depth: t.depth)
                let header = CGRect(x: t.rect.minX + (t.depth == 1 ? 9 : 7), y: t.rect.minY + 1,
                                    width: t.rect.width - (t.depth == 1 ? 18 : 14), height: h - 1)
                headerLabel(&ctx, n.displayName, Fmt.size(n.size), in: header, depth: t.depth)
                continue
            }

            let style = Theme.tileStyle(for: n, dark: dark, variant: Self.variant(n))
            var c = ctx
            var matched = false
            if let focus, !n.isSynthetic {
                if categoryShare(n, focus) < 0.5 { c.opacity = 0.2 } else { matched = true }
            } else if focus != nil {
                c.opacity = 0.2
            }
            let fill = matched ? Theme.tileStyle(for: focus!, dark: dark) : style
            c.fill(path, with: .linearGradient(Gradient(colors: [fill.top, fill.bottom]),
                                               startPoint: CGPoint(x: t.rect.midX, y: t.rect.minY),
                                               endPoint: CGPoint(x: t.rect.midX, y: t.rect.maxY)))
            if n.isSynthetic { hatch(&c, path: path, rect: t.rect, ink: fill.ink) }

            let roomy = t.rect.width > 46 && t.rect.height > 30
            var stripHeight: CGFloat = 0
            if !matched, n.kind == .directory, t.rect.width > 56, t.rect.height > 44 {
                stripHeight = compositionStrip(&c, n, in: t.rect, clip: path)
            }
            if roomy {
                let area = CGRect(x: t.rect.minX, y: t.rect.minY, width: t.rect.width, height: t.rect.height - stripHeight)
                label(&c, n.displayName, Fmt.size(n.size), in: area, ink: fill.ink, inkDim: fill.inkDim)
            }
        }

        // Rings go on last so nested tiles never paint over them.
        if let t = hoverTile, t.node !== selected {
            let path = Path(roundedRect: t.rect, cornerRadius: radius(t), style: .continuous)
            if !t.hasChildrenDrawn { ctx.fill(path, with: .color(.white.opacity(0.14))) }
            ctx.stroke(Path(roundedRect: t.rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius(t), style: .continuous),
                       with: .color(Color.primary.opacity(0.75)), lineWidth: 1)
        }
        if let t = selectedTile {
            let outer = t.rect.insetBy(dx: -1, dy: -1)
            ctx.stroke(Path(roundedRect: outer, cornerRadius: radius(t) + 1, style: .continuous),
                       with: .color(Color.primary), lineWidth: 2)
            ctx.stroke(Path(roundedRect: t.rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius(t), style: .continuous),
                       with: .color(Theme.canvas.opacity(0.9)), lineWidth: 1)
        }
    }

    /// Stable 0..<tileVariants from the name, so a tile keeps its shade between launches.
    private static func variant(_ n: FileNode) -> Int {
        var sum = 0
        for b in n.name.utf8 { sum &+= Int(b) }
        return sum % Theme.tileVariants
    }

    private func categoryShare(_ n: FileNode, _ c: FileCategory) -> Double {
        if let cs = n.categorySizes {
            let total = cs.reduce(0, +)
            return total > 0 ? Double(cs[c.rawValue]) / Double(total) : 0
        }
        return n.category == c ? 1 : 0
    }

    /// "N smaller items": an empty plot with a dot grid.
    private func drawSmaller(_ ctx: inout GraphicsContext, _ t: Tile, path: Path) {
        ctx.fill(path, with: .color(Color.primary.opacity(0.035)))
        ctx.drawLayer { layer in
            layer.clip(to: path)
            var dots = Path()
            var y = t.rect.minY + 4
            while y < t.rect.maxY {
                var x = t.rect.minX + 4
                while x < t.rect.maxX {
                    dots.addRect(CGRect(x: x, y: y, width: 1, height: 1))
                    x += 6
                }
                y += 6
            }
            layer.fill(dots, with: .color(Color.primary.opacity(0.22)))
        }
        if t.rect.width > 74 && t.rect.height > 34 {
            let inner = t.rect.insetBy(dx: 8, dy: 6)
            var c = ctx
            c.clip(to: Path(inner))
            // A solid plate keeps the words clear of the dots.
            let title = c.resolve(Text("+\(Fmt.count(t.otherCount)) smaller").font(.system(size: 11, weight: .medium)).foregroundColor(Color.primary.opacity(0.7)))
            let sub = c.resolve(Text(Fmt.size(t.otherSize)).font(.figure(10, .medium)).foregroundColor(Color.primary.opacity(0.5)))
            let unbounded = CGSize(width: CGFloat.infinity, height: .infinity)
            let ts = title.measure(in: unbounded), ss = sub.measure(in: unbounded)
            guard ts.width <= inner.width else { return }
            let plate = CGRect(x: inner.minX - 3, y: inner.minY - 2, width: max(ts.width, ss.width) + 6, height: ts.height + ss.height + 4)
            c.fill(Path(roundedRect: plate, cornerRadius: 3), with: .color(Theme.canvas))
            c.draw(title, at: CGPoint(x: inner.minX, y: inner.minY), anchor: .topLeading)
            c.draw(sub, at: CGPoint(x: inner.minX, y: inner.minY + ts.height), anchor: .topLeading)
        }
    }

    /// Diagonal hatch marks space that is not made of files you can open.
    private func hatch(_ ctx: inout GraphicsContext, path: Path, rect: CGRect, ink: Color) {
        ctx.drawLayer { layer in
            layer.clip(to: path)
            var lines = Path()
            var x = rect.minX - rect.height
            while x < rect.maxX {
                lines.move(to: CGPoint(x: x, y: rect.maxY))
                lines.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                x += 8
            }
            layer.stroke(lines, with: .color(ink.opacity(0.13)), lineWidth: 1.5)
        }
    }

    /// File-type mix of a closed folder, inlaid along the tile's base.
    /// Returns the height it used, or 0 when one type explains the whole folder.
    private func compositionStrip(_ ctx: inout GraphicsContext, _ n: FileNode, in rect: CGRect, clip: Path) -> CGFloat {
        guard let cs = n.categorySizes else { return 0 }
        let total = Double(cs.reduce(0, +))
        guard total > 0 else { return 0 }
        let parts = FileCategory.allCases
            .map { ($0, Double(cs[$0.rawValue]) / total) }
            .filter { $0.1 >= 0.04 }
            .sorted { $0.1 > $1.1 }
        guard parts.count > 1 else { return 0 }
        let h: CGFloat = rect.height > 90 ? 6 : 4
        let band = CGRect(x: rect.minX, y: rect.maxY - h, width: rect.width, height: h)
        let shown = parts.reduce(0) { $0 + $1.1 }
        ctx.drawLayer { layer in
            layer.clip(to: clip)
            layer.fill(Path(CGRect(x: band.minX, y: band.minY - 1, width: band.width, height: h + 1)), with: .color(.black.opacity(0.45)))
            var x = band.minX
            for (cat, share) in parts {
                let w = band.width * CGFloat(share / shown)
                layer.fill(Path(CGRect(x: x, y: band.minY, width: max(1, w - 1), height: h)), with: .color(cat.color))
                x += w
            }
        }
        return h + 1
    }

    private func label(_ ctx: inout GraphicsContext, _ title: String, _ sub: String, in rect: CGRect, ink: Color, inkDim: Color) {
        let big = rect.width > 150 && rect.height > 76
        let inner = rect.insetBy(dx: big ? 10 : 7, dy: big ? 8 : 5)
        guard inner.width > 14, inner.height > 10 else { return }
        let titleFont = Font.system(size: big ? 13.5 : 11, weight: .semibold)
        let subFont = Font.figure(big ? 12 : 10, .medium)
        var c = ctx
        c.clip(to: Path(inner))
        guard let t = Self.fitted(title, font: titleFont, color: ink, width: inner.width, in: c) else { return }
        c.draw(t, at: CGPoint(x: inner.minX, y: inner.minY), anchor: .topLeading)
        // The size is only useful whole: skip it rather than cut digits off.
        let lineHeight: CGFloat = big ? 18 : 14
        if inner.height > lineHeight + 11 {
            let st = c.resolve(Text(sub).font(subFont).foregroundColor(inkDim))
            if st.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)).width <= inner.width {
                c.draw(st, at: CGPoint(x: inner.minX, y: inner.minY + lineHeight), anchor: .topLeading)
            }
        }
    }

    private func headerLabel(_ ctx: inout GraphicsContext, _ title: String, _ sub: String, in rect: CGRect, depth: Int) {
        guard rect.width > 12 else { return }
        var c = ctx
        c.clip(to: Path(rect))
        let size: CGFloat = depth == 1 ? 11.5 : 10.5
        let s = c.resolve(Text(sub).font(.figure(size - 1, .medium)).foregroundColor(Color.primary.opacity(0.55)))
        let sw = s.measure(in: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)).width
        let showSize = sw + 34 <= rect.width
        if showSize { c.draw(s, at: CGPoint(x: rect.maxX, y: rect.midY), anchor: .trailing) }
        let room = max(0, rect.width - (showSize ? sw + 8 : 0))
        if let t = Self.fitted(title, font: .system(size: size, weight: .semibold), color: Color.primary.opacity(depth == 1 ? 0.92 : 0.8), width: room, in: c) {
            c.draw(t, at: CGPoint(x: rect.minX, y: rect.midY), anchor: .leading)
        }
    }

    /// Resolves `string` on one line, shortened with a trailing ellipsis until it fits `width`.
    /// Returns nil when not even one character and the ellipsis fit.
    private static func fitted(_ string: String, font: Font, color: Color, width: CGFloat, in c: GraphicsContext) -> GraphicsContext.ResolvedText? {
        let unbounded = CGSize(width: CGFloat.infinity, height: .infinity)
        func resolve(_ s: String) -> GraphicsContext.ResolvedText { c.resolve(Text(s).font(font).foregroundColor(color)) }
        let full = resolve(string)
        if full.measure(in: unbounded).width <= width { return full }
        let chars = Array(string)
        var lo = 1, hi = chars.count - 1, best: GraphicsContext.ResolvedText?
        while lo <= hi {
            let mid = (lo + hi) / 2
            let r = resolve(String(chars[..<mid]) + "…")
            if r.measure(in: unbounded).width <= width { best = r; lo = mid + 1 } else { hi = mid - 1 }
        }
        return best
    }
}

/// Shared right-click menu for any item.
struct NodeMenu: View {
    @EnvironmentObject var model: AppModel
    let node: FileNode
    @ObservedObject var session: ScanSession

    var body: some View {
        if node.isSynthetic {
            Button("About this space…") { session.selection = node }
            Button("Open Storage Settings") { AppModel.openStorageSettings() }
        } else {
            if node.canOpen {
                Button("Zoom In") { session.open(node) }
            }
            Button("Add to Cleanup Tray") { model.tray.add(node); model.showTray = true }
                .disabled(Protected.isProtected(node.path))
            Divider()
            Button("Quick Look") { model.quickLook(node) }
            Button("Open") { model.openItem(node) }
            Button("Reveal in Finder") { model.reveal(node) }
            Button("Copy Path") { model.copyPath(node) }
        }
    }
}
