import SwiftUI
import AppKit

/// Diskie's visual tokens. See DESIGN.md for the rules behind them.
///
/// Chrome is neutral graphite (dark) or warm paper (light) and uses native
/// materials. Colour belongs to the map: every category hue is defined in
/// OKLCH at a matched lightness so the tiles sit together as one family.
enum Theme {
    // MARK: Surfaces

    static let canvas = dynamic(light: 0xF2F1ED, dark: 0x151618)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x1D1E21)
    static let surfaceRaised = dynamic(light: 0xF8F7F4, dark: 0x26272B)
    static let line = Color(nsColor: .separatorColor)
    /// Fill behind a folder group on the map, and behind hovered rows.
    static let wash = Color.primary.opacity(0.06)
    static let washStrong = Color.primary.opacity(0.10)

    // MARK: Text

    static let textDim = Color.secondary
    static let textFaint = Color(nsColor: .tertiaryLabelColor)

    // MARK: Signal colours

    /// Brand lime. Used sparingly: the mark, primary actions, healthy capacity.
    static let accent = dynamic(light: 0x3F7A00, dark: 0xC3F04D)
    /// Text and glyphs drawn on top of `accent`.
    static let accentInk = dynamic(light: 0xFFFFFF, dark: 0x141A04)
    static let good = dynamic(light: 0x2C7A3F, dark: 0x7FD58B)
    static let warn = dynamic(light: 0x9A5B00, dark: 0xF2B84B)
    static let danger = dynamic(light: 0xC2331F, dark: 0xFF6F61)
    static let purgeable = dynamic(light: 0x2F8F96, dark: 0x4FB3BA)
    static let hidden = dynamic(light: 0x9C9A94, dark: 0x4A4B50)

    static func safetyColor(_ s: Safety) -> Color {
        switch s {
        case .safe: good
        case .review: warn
        case .careful: danger
        }
    }

    // MARK: Category colours

    /// One OKLCH tone per appearance.
    private struct Tone {
        var l: Double, c: Double, h: Double
        func shifted(_ dl: Double) -> Tone { Tone(l: min(1, max(0, l + dl)), c: c, h: h) }
        var color: Color { Color(nsColor: nsColor) }
        var nsColor: NSColor {
            let (r, g, b) = Theme.oklch(l, c, h)
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        }
    }

    private static func tone(_ c: FileCategory, dark: Bool) -> Tone {
        switch c {
        case .apps: Tone(l: 0.74, c: 0.14, h: 30)
        case .archives: Tone(l: 0.77, c: 0.12, h: 62)
        case .images: Tone(l: 0.84, c: 0.13, h: 95)
        case .code: Tone(l: 0.78, c: 0.13, h: 150)
        case .documents: Tone(l: 0.74, c: 0.11, h: 240)
        case .video: Tone(l: 0.70, c: 0.13, h: 295)
        case .audio: Tone(l: 0.74, c: 0.13, h: 350)
        // The two neutrals recede: they are "everything else", not a headline.
        case .system: dark ? Tone(l: 0.53, c: 0.04, h: 245) : Tone(l: 0.73, c: 0.04, h: 245)
        case .other: dark ? Tone(l: 0.40, c: 0.008, h: 260) : Tone(l: 0.84, c: 0.006, h: 260)
        }
    }

    private static let categoryColors: [Color] = FileCategory.allCases.map { c in
        let light = tone(c, dark: false).nsColor, dark = tone(c, dark: true).nsColor
        return Color(nsColor: NSColor(name: nil) { $0.isDark ? dark : light })
    }

    static func categoryColor(_ c: FileCategory) -> Color { categoryColors[c.rawValue] }

    static func color(for node: FileNode) -> Color {
        switch node.kind {
        case .hidden: hidden
        case .purgeable: purgeable
        case .directory: categoryColor(node.dominantCategory)
        default: categoryColor(node.category)
        }
    }

    // MARK: Map tiles

    /// Everything the map needs to paint one tile.
    struct TileStyle {
        let top: Color
        let bottom: Color
        let ink: Color
        let inkDim: Color
    }

    static let tileVariants = 3

    private static func style(_ t: Tone) -> TileStyle {
        let darkInk = t.l > 0.62
        return TileStyle(
            top: t.shifted(0.03).color,
            bottom: t.shifted(-0.035).color,
            ink: darkInk ? Color.black.opacity(0.84) : Color.white.opacity(0.95),
            inkDim: darkInk ? Color.black.opacity(0.58) : Color.white.opacity(0.66))
    }

    /// [dark][category][variant]
    private static let tileStyles: [[[TileStyle]]] = [false, true].map { dark in
        FileCategory.allCases.map { c in
            (0..<tileVariants).map { v in style(tone(c, dark: dark).shifted(Double(v - 1) * 0.02)) }
        }
    }
    private static let hiddenStyles = [style(Tone(l: 0.70, c: 0.006, h: 80)), style(Tone(l: 0.33, c: 0.006, h: 260))]
    private static let purgeableStyles = [style(Tone(l: 0.72, c: 0.06, h: 200)), style(Tone(l: 0.50, c: 0.06, h: 200))]

    /// `variant` nudges lightness a touch so neighbouring tiles of one type stay distinct.
    static func tileStyle(for node: FileNode, dark: Bool, variant: Int) -> TileStyle {
        switch node.kind {
        case .hidden: hiddenStyles[dark ? 1 : 0]
        case .purgeable: purgeableStyles[dark ? 1 : 0]
        case .directory: tileStyles[dark ? 1 : 0][node.dominantCategory.rawValue][variant % tileVariants]
        default: tileStyles[dark ? 1 : 0][node.category.rawValue][variant % tileVariants]
        }
    }

    static func tileStyle(for c: FileCategory, dark: Bool) -> TileStyle {
        tileStyles[dark ? 1 : 0][c.rawValue][1]
    }

    // MARK: Helpers

    static func dynamic(light: Int, dark: Int) -> Color {
        let l = NSColor(hex: light), d = NSColor(hex: dark)
        return Color(nsColor: NSColor(name: nil) { $0.isDark ? d : l })
    }

    /// OKLCH (lightness 0–1, chroma, hue in degrees) to gamma-encoded sRGB, clamped.
    static func oklch(_ L: Double, _ C: Double, _ hDeg: Double) -> (Double, Double, Double) {
        let h = hDeg * .pi / 180
        let a = C * cos(h), b = C * sin(h)
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_, m = m_ * m_ * m_, s = s_ * s_ * s_
        func gamma(_ x: Double) -> Double {
            let v = min(1, max(0, x))
            return v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
        }
        return (gamma(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
                gamma(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
                gamma(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s))
    }
}

private extension NSAppearance {
    var isDark: Bool { bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
}

private extension NSColor {
    convenience init(hex: Int) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Font {
    /// Sizes and counts: SF Pro Rounded with fixed-width digits.
    static func figure(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
    /// Paths: SF Mono.
    static func path(_ size: CGFloat = 11) -> Font { .system(size: size, design: .monospaced) }
}

// MARK: - The Diskie mark

/// Geometry of the mark: a letter D cut into four map tiles. Shared by the
/// in-app mark, the menu bar glyph and `scripts/make-icon.swift` (which mirrors
/// these numbers).
enum DiskieMarkGeometry {
    /// The D outline inside `r`.
    static func outline(in r: CGRect) -> Path {
        let x0 = r.minX + r.width * 0.08, x1 = r.minX + r.width * 0.92
        let small = r.width * 0.10, big = r.width * 0.38
        var p = Path()
        p.move(to: CGPoint(x: x0 + small, y: r.minY))
        p.addLine(to: CGPoint(x: x1 - big, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: x1, y: r.minY), tangent2End: CGPoint(x: x1, y: r.minY + big), radius: big)
        p.addLine(to: CGPoint(x: x1, y: r.maxY - big))
        p.addArc(tangent1End: CGPoint(x: x1, y: r.maxY), tangent2End: CGPoint(x: x1 - big, y: r.maxY), radius: big)
        p.addLine(to: CGPoint(x: x0 + small, y: r.maxY))
        p.addArc(tangent1End: CGPoint(x: x0, y: r.maxY), tangent2End: CGPoint(x: x0, y: r.maxY - small), radius: small)
        p.addLine(to: CGPoint(x: x0, y: r.minY + small))
        p.addArc(tangent1End: CGPoint(x: x0, y: r.minY), tangent2End: CGPoint(x: x0 + small, y: r.minY), radius: small)
        p.closeSubpath()
        return p
    }

    /// Stem, bowl top, bowl bottom-left, bowl bottom-right (unit rects).
    static let unitTiles: [CGRect] = [
        CGRect(x: 0.08, y: 0.00, width: 0.27, height: 1.00),
        CGRect(x: 0.42, y: 0.00, width: 0.50, height: 0.53),
        CGRect(x: 0.42, y: 0.60, width: 0.21, height: 0.40),
        CGRect(x: 0.70, y: 0.60, width: 0.22, height: 0.40),
    ]

    static func tiles(in r: CGRect) -> [Path] {
        unitTiles.map { u in
            let t = CGRect(x: r.minX + u.minX * r.width, y: r.minY + u.minY * r.height,
                           width: u.width * r.width, height: u.height * r.height)
            return Path(roundedRect: t, cornerRadius: r.width * 0.05, style: .continuous)
        }
    }

    /// Fixed brand colours of the four tiles, the same in light and dark.
    static let colors: [Color] = [
        Color(red: 0.765, green: 0.941, blue: 0.302),   // lime stem
        Color(red: 0.957, green: 0.949, blue: 0.918),   // paper
        Color(red: 1.000, green: 0.522, blue: 0.392),   // coral
        Color(red: 0.412, green: 0.698, blue: 0.965),   // sky
    ]

    /// Single-colour version for the menu bar.
    static func templateImage(size: CGFloat = 16) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let cg = NSGraphicsContext.current?.cgContext else { return false }
            let r = rect.insetBy(dx: 0.5, dy: 1)
            cg.addPath(outline(in: r).cgPath)
            cg.clip()
            for t in tiles(in: r) { cg.addPath(t.cgPath) }
            cg.setFillColor(NSColor.black.cgColor)
            cg.fillPath()
            return true
        }
        img.isTemplate = true
        return img
    }
}

struct DiskieMark: View {
    var size: CGFloat = 28
    /// Scale 0–1 for each tile, used by the scanning animation.
    var tileScale: [CGFloat] = [1, 1, 1, 1]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, sz in
            let r = CGRect(origin: .zero, size: sz)
            ctx.clip(to: DiskieMarkGeometry.outline(in: r))
            for (i, unit) in DiskieMarkGeometry.unitTiles.enumerated() {
                let s = tileScale.indices.contains(i) ? tileScale[i] : 1
                let t = CGRect(x: unit.minX * sz.width, y: unit.minY * sz.height,
                               width: unit.width * sz.width, height: unit.height * sz.height)
                let scaled = t.insetBy(dx: t.width * (1 - s) / 2, dy: t.height * (1 - s) / 2)
                var color = DiskieMarkGeometry.colors[i]
                // The paper tile would vanish on a light window.
                if i == 1 && scheme == .light { color = Color(red: 0.20, green: 0.21, blue: 0.23) }
                if i == 0 && scheme == .light { color = Color(red: 0.55, green: 0.78, blue: 0.10) }
                ctx.fill(Path(roundedRect: scaled, cornerRadius: sz.width * 0.05, style: .continuous),
                         with: .color(color.opacity(0.35 + 0.65 * Double(s))))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Shared controls

/// Used / purgeable / free on one track. Lime while there is room, amber when
/// the disk is getting full, red when it is nearly out.
struct CapacityBar: View {
    let used: Double
    var purgeable: Double = 0
    var height: CGFloat = 6

    private var level: Color {
        let real = used - purgeable
        return real >= 0.95 ? Theme.danger : (real >= 0.85 ? Theme.warn : Theme.accent)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let usedW = w * CGFloat(max(0, min(1, used)))
            let solidW = w * CGFloat(max(0, min(1, used - purgeable)))
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.primary.opacity(0.12))
                Rectangle().fill(Theme.purgeable.opacity(0.75)).frame(width: usedW)
                Rectangle().fill(level).frame(width: solidW)
            }
            .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Space used")
        .accessibilityValue("\(Int((used * 100).rounded())) percent")
    }
}

/// Small uppercase status word. No capsule: weight and colour carry it.
struct Tag: View {
    let text: String
    var color: Color = Theme.textDim
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9.5, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(color)
    }
}

/// The one filled button per screen.
struct PrimaryButtonStyle: ButtonStyle {
    var large = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: large ? 13 : 12, weight: .semibold))
            .foregroundStyle(enabled ? Theme.accentInk : Theme.textDim)
            .padding(.horizontal, large ? 16 : 11)
            .padding(.vertical, large ? 8 : 4.5)
            .background(enabled ? Theme.accent : Color.primary.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous))
            .opacity(configuration.isPressed ? 0.78 : 1)
            .contentShape(Rectangle())
    }
}

/// Page header shared by Smart finds, Duplicates and What changed.
struct PageHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 26, weight: .bold)).tracking(-0.4)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.textDim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A grouped block: one quiet surface, rows split by hairlines.
struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.5))
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Theme.line).frame(height: 0.5) }
}

extension String {
    /// Home folder shortened to "~".
    var tildePath: String { replacingOccurrences(of: NSHomeDirectory(), with: "~") }
}
