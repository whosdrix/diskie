import CoreGraphics

struct Tile {
    let node: FileNode?          // nil for an "N smaller items" tile
    let parent: FileNode
    let rect: CGRect
    let depth: Int
    let hasChildrenDrawn: Bool
    let otherCount: Int
    let otherSize: Int64
}

/// Squarified treemap (Bruls, Huizing & van Wijk). Two levels everywhere, and a
/// third inside tiles that are large enough to stay readable.
enum TreemapLayout {
    static let maxDepth = 3

    /// Height of the name strip on top of a folder group drawn at `depth`.
    static func headerHeight(depth: Int) -> CGFloat { depth == 1 ? 24 : 19 }

    static func tiles(for node: FileNode, in rect: CGRect) -> [Tile] {
        var out: [Tile] = []
        out.reserveCapacity(512)
        layout(node, in: rect, depth: 1, into: &out)
        return out
    }

    private static func layout(_ parent: FileNode, in rect: CGRect, depth: Int, into out: inout [Tile]) {
        guard rect.width > 4, rect.height > 4 else { return }
        let all = parent.children.filter { $0.size > 0 }
        guard !all.isEmpty else { return }
        let total = Double(all.reduce(Int64(0)) { $0 + $1.size })
        let area = Double(rect.width * rect.height)
        let minArea: Double = depth == 1 ? 160 : (depth == 2 ? 90 : 64)
        let maxItems = depth == 1 ? 160 : (depth == 2 ? 60 : 36)

        var kept: [FileNode] = []
        var rest: Int64 = 0
        var restCount = 0
        for c in all {
            if kept.count < maxItems && Double(c.size) / total * area >= minArea {
                kept.append(c)
            } else {
                rest += c.size
                restCount += 1
            }
        }
        var sizes = kept.map { Double($0.size) }
        if rest > 0 { sizes.append(Double(rest)) }
        // Keep the "smaller items" tile last regardless of its size.
        let rects = squarify(sizes, in: rect, keepLastInPlace: rest > 0)

        let gap: CGFloat = depth == 1 ? 4 : (depth == 2 ? 2 : 1.5)
        for (i, r) in rects.enumerated() {
            let inner = r.insetBy(dx: gap / 2, dy: gap / 2)
            guard inner.width >= 2, inner.height >= 2 else { continue }
            if i < kept.count {
                let n = kept[i]
                let roomy = depth == 1 ? (inner.width > 70 && inner.height > 56) : (inner.width > 104 && inner.height > 84)
                // A folder that is nearly all one child gains nothing from a third level.
                let lopsided = depth > 1 && Double(n.children.map(\.size).max() ?? 0) > Double(n.size) * 0.85
                let drill = depth < maxDepth && n.canOpen && roomy && !lopsided
                out.append(Tile(node: n, parent: parent, rect: inner, depth: depth, hasChildrenDrawn: drill, otherCount: 0, otherSize: 0))
                if drill {
                    let head = headerHeight(depth: depth)
                    let pad: CGFloat = depth == 1 ? 4 : 3
                    let body = CGRect(x: inner.minX + pad, y: inner.minY + head,
                                      width: inner.width - pad * 2, height: inner.height - head - pad)
                    layout(n, in: body, depth: depth + 1, into: &out)
                }
            } else {
                out.append(Tile(node: nil, parent: parent, rect: inner, depth: depth, hasChildrenDrawn: false, otherCount: restCount, otherSize: rest))
            }
        }
    }

    static func squarify(_ values: [Double], in rect: CGRect, keepLastInPlace: Bool = false) -> [CGRect] {
        guard !values.isEmpty else { return [] }
        let total = values.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
        let scale = Double(rect.width * rect.height) / total
        // Squarify wants descending order; remember original positions.
        var order = Array(values.indices)
        if keepLastInPlace {
            let head = order.dropLast().sorted { values[$0] > values[$1] }
            order = head + [order.last!]
        } else {
            order.sort { values[$0] > values[$1] }
        }
        let areas = order.map { max(values[$0] * scale, 0.0001) }

        var result = [CGRect](repeating: .zero, count: values.count)
        var remaining = rect
        var i = 0
        while i < areas.count {
            let side = Double(min(remaining.width, remaining.height))
            guard side > 0.01 else { break }
            var rowSum = areas[i]
            var rowMax = areas[i]
            var rowMin = areas[i]
            var current = worst(maxA: rowMax, minA: rowMin, sum: rowSum, side: side)
            var j = i + 1
            while j < areas.count {
                let a = areas[j]
                let w = worst(maxA: max(rowMax, a), minA: min(rowMin, a), sum: rowSum + a, side: side)
                if w > current { break }
                rowSum += a; rowMax = max(rowMax, a); rowMin = min(rowMin, a); current = w
                j += 1
            }
            if remaining.width >= remaining.height {
                let colW = rowSum / Double(remaining.height)
                var y = Double(remaining.minY)
                for k in i..<j {
                    let h = areas[k] / colW
                    result[order[k]] = CGRect(x: Double(remaining.minX), y: y, width: colW, height: h)
                    y += h
                }
                remaining = CGRect(x: remaining.minX + colW, y: remaining.minY,
                                   width: max(0, remaining.width - colW), height: remaining.height)
            } else {
                let rowH = rowSum / Double(remaining.width)
                var x = Double(remaining.minX)
                for k in i..<j {
                    let w = areas[k] / rowH
                    result[order[k]] = CGRect(x: x, y: Double(remaining.minY), width: w, height: rowH)
                    x += w
                }
                remaining = CGRect(x: remaining.minX, y: remaining.minY + rowH,
                                   width: remaining.width, height: max(0, remaining.height - rowH))
            }
            i = j
        }
        return result
    }

    private static func worst(maxA: Double, minA: Double, sum: Double, side: Double) -> Double {
        let s2 = sum * sum
        let w2 = side * side
        return max(w2 * maxA / s2, s2 / (w2 * minA))
    }
}
