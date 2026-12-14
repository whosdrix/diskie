#!/usr/bin/env swift
// Renders Resources/AppIcon.png (1024×1024) from code.
// Usage: swift scripts/make-icon.swift [output.png]
//
// The icon is the Diskie mark, a letter D cut into four map tiles, on a
// graphite macOS squircle. The mark's geometry mirrors DiskieMarkGeometry in
// Sources/Diskie/Views/Theme.swift; change both together.
import AppKit
import SwiftUI

let side = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.png"

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Work top-left origin, like the app's Canvas.
ctx.translateBy(x: 0, y: CGFloat(side))
ctx.scaleBy(x: 1, y: -1)

func gradient(_ colors: [CGColor], in rect: CGRect) {
    let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    ctx.drawLinearGradient(g, start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
}

// Apple's icon grid: an 824pt body centred on the 1024pt canvas.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let squircle = RoundedRectangle(cornerRadius: 185.4, style: .continuous).path(in: body).cgPath

// Soft shadow under the body.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(squircle)
ctx.setFillColor(rgb(0x1A1B1E))
ctx.fillPath()
ctx.restoreGState()

// Graphite body.
ctx.saveGState()
ctx.addPath(squircle)
ctx.clip()
gradient([rgb(0x34363B), rgb(0x1B1C1F), rgb(0x121315)], in: body)
// A faint lift at the top edge.
ctx.addPath(squircle)
ctx.setLineWidth(6)
ctx.replacePathWithStrokedPath()
ctx.clip()
gradient([rgb(0xFFFFFF, 0.22), rgb(0xFFFFFF, 0.02), rgb(0xFFFFFF, 0.0)], in: body)
ctx.restoreGState()

// The mark.
let mark = CGRect(x: 512 - 250, y: 512 - 250, width: 500, height: 500)

func outline(in r: CGRect) -> CGPath {
    let x0 = r.minX + r.width * 0.08, x1 = r.minX + r.width * 0.92
    let small = r.width * 0.10, big = r.width * 0.38
    let p = CGMutablePath()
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

let unitTiles: [CGRect] = [
    CGRect(x: 0.08, y: 0.00, width: 0.27, height: 1.00),
    CGRect(x: 0.42, y: 0.00, width: 0.50, height: 0.53),
    CGRect(x: 0.42, y: 0.60, width: 0.21, height: 0.40),
    CGRect(x: 0.70, y: 0.60, width: 0.22, height: 0.40),
]
// Top and bottom of each tile's gradient: lime, paper, coral, sky.
let tileColors: [(Int, Int)] = [(0xD2F863, 0xB3E23C), (0xFBF9F2, 0xE6E3D8), (0xFF9478, 0xF2754F), (0x7CBFF9, 0x559FEA)]

let d = outline(in: mark)

// One shadow for the whole mark so the tiles read as a single raised piece.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0x000000, 0.45))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
ctx.addPath(d)
ctx.clip()
for (i, u) in unitTiles.enumerated() {
    let t = CGRect(x: mark.minX + u.minX * mark.width, y: mark.minY + u.minY * mark.height,
                   width: u.width * mark.width, height: u.height * mark.height)
    let path = RoundedRectangle(cornerRadius: mark.width * 0.05, style: .continuous).path(in: t).cgPath
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    gradient([rgb(tileColors[i].0), rgb(tileColors[i].1)], in: t)
    ctx.restoreGState()
}
ctx.endTransparencyLayer()
ctx.restoreGState()

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
