#!/usr/bin/env swift
import AppKit
import SwiftUI

let outputDir = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "Melo/Resources/Assets.xcassets/AppIcon.appiconset"

let fm = FileManager.default
try? fm.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: srgb, components: [
        CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha
    ])!
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: srgb, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}

/// Turntable with MeloTheme.play (#30D158) as the record label. Drawn on a 1024-unit canvas, origin at the top left.
func renderIcon(size: Int) -> Data {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    ctx.interpolationQuality = .high
    ctx.translateBy(x: 0, y: CGFloat(size))
    ctx.scaleBy(x: scale, y: -scale)

    // Small sizes get a larger label, a thicker arm and no fine lines.
    let small = size <= 64
    let tiny = size <= 32
    let center = CGPoint(x: 512, y: 512)

    func circle(_ c: CGPoint, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), transform: nil)
    }
    // Shadows ignore the transform, so scale them here.
    func shadowed(_ alpha: CGFloat, y: CGFloat, blur: CGFloat, _ draw: () -> Void) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -y * scale), blur: blur * scale, color: color(0x000000, alpha))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
    func fill(_ path: CGPath, top: CGColor, bottom: CGColor) {
        let box = path.boundingBoxOfPath
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.drawLinearGradient(gradient([(0, top), (1, bottom)]), start: CGPoint(x: 0, y: box.minY),
                               end: CGPoint(x: 0, y: box.maxY), options: [])
        ctx.restoreGState()
    }
    func stroke(_ path: CGPath, _ c: CGColor, _ width: CGFloat) {
        ctx.addPath(path)
        ctx.setStrokeColor(c)
        ctx.setLineWidth(width)
        ctx.strokePath()
    }

    // Plate, on the macOS icon grid: 824 units with continuous corners.
    let plateRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let plate = RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: plateRect).cgPath
    shadowed(0.32, y: 10, blur: 24) { fill(plate, top: color(0xF7F3F2), bottom: color(0xD3D2D2)) }
    ctx.saveGState()
    ctx.addPath(plate)
    ctx.clip()
    for (dy, c) in [(CGFloat(5), color(0xFFFFFF, 0.95)), (-6, color(0x8E8C8C, 0.55))] {
        // Light top edge and darker bottom edge.
        let edge = CGMutablePath()
        edge.addRect(plateRect.insetBy(dx: -50, dy: -50))
        edge.addPath(plate, transform: CGAffineTransform(translationX: 0, y: dy))
        ctx.addPath(edge)
        ctx.setFillColor(c)
        ctx.fillPath(using: .evenOdd)
    }
    ctx.restoreGState()

    // Platter rim
    shadowed(0.42, y: 14, blur: 26) { fill(circle(center, 298), top: color(0xF1EEEE), bottom: color(0xB4B2B2)) }

    // Vinyl
    let vinylRadius: CGFloat = tiny ? 284 : 278
    ctx.saveGState()
    ctx.addPath(circle(center, vinylRadius))
    ctx.clip()
    // Two soft reflections, above and below the label, swept as thin wedges.
    ctx.setShouldAntialias(false)
    let wedges = 1440
    for i in 0..<wedges {
        let angle = CGFloat(i) / CGFloat(wedges) * 2 * .pi
        let sheen = pow(abs(sin(angle + 0.12)), 7) * 0.30 + pow(abs(sin(angle + 0.75)), 24) * 0.07
        let wedge = CGMutablePath()
        wedge.move(to: center)
        wedge.addArc(center: center, radius: 300, startAngle: angle, endAngle: angle + 0.01, clockwise: false)
        ctx.addPath(wedge)
        ctx.setFillColor(CGColor(colorSpace: srgb, components: [0.05 + sheen, 0.05 + sheen, 0.053 + sheen, 1])!)
        ctx.fillPath()
    }
    ctx.setShouldAntialias(true)
    if !small {
        for r in stride(from: CGFloat(146), to: 274, by: 5) {
            stroke(circle(center, r), color(0x000000, 0.17), 1.6)
            stroke(circle(center, r + 2), color(0xFFFFFF, 0.045), 1.4)
        }
        for r in [CGFloat(186), 229] { stroke(circle(center, r), color(0x000000, 0.45), 4) }
    }
    ctx.restoreGState()
    if !small { stroke(circle(center, 277), color(0x000000, 0.7), 3) }

    // Green label
    let labelRadius: CGFloat = tiny ? 134 : small ? 122 : 112
    if !small {
        ctx.addPath(circle(center, 136))
        ctx.setFillColor(color(0x0A0A0B))
        ctx.fillPath()
        stroke(circle(center, 136), color(0xFFFFFF, 0.10), 2)
    }
    fill(circle(center, labelRadius), top: color(0x3FDE68), bottom: color(0x22BC4A))
    if !tiny {
        fill(circle(center, 64), top: color(0x2BC552), bottom: color(0x4BE577))
        stroke(circle(center, labelRadius - 1.5), color(0xFFFFFF, 0.22), 3)
        shadowed(0.5, y: 3, blur: 4) {
            fill(circle(center, small ? 16 : 11), top: color(0xFFFFFF), bottom: color(0x9A9A9A))
        }
    }

    // Tonearm
    let pivot = CGPoint(x: 786, y: 236)
    let arm = CGMutablePath()
    arm.move(to: pivot)
    arm.addLine(to: CGPoint(x: 709, y: 309))
    arm.addLine(to: CGPoint(x: 671, y: 596))
    arm.addLine(to: CGPoint(x: 630, y: 638))
    let armWidth: CGFloat = tiny ? 40 : small ? 32 : 22
    if !small {
        fill(circle(pivot, 64), top: color(0xDEDBDB), bottom: color(0xF3F1F1))
        stroke(circle(pivot, 64), color(0x000000, 0.10), 2)
    }
    func strokeArm(_ c: CGColor, _ width: CGFloat) {
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        stroke(arm, c, width)
    }
    shadowed(0.5, y: 10, blur: 14) {
        strokeArm(color(tiny ? 0xE6E5E5 : 0x8F8E90), armWidth)
        if !tiny {
            strokeArm(color(0xD2D1D2), armWidth - 6)
            strokeArm(color(0xFFFFFF), armWidth * 0.3)
        }
    }

    // Headshell
    var tilt = CGAffineTransform(translationX: 622, y: 645).rotated(by: -.pi * 0.215)
    let shellSize = tiny ? CGSize(width: 116, height: 64) : CGSize(width: 98, height: 46)
    let shell = CGPath(roundedRect: CGRect(x: -shellSize.width / 2, y: -shellSize.height / 2,
                                           width: shellSize.width, height: shellSize.height),
                       cornerWidth: 12, cornerHeight: 12, transform: &tilt)
    shadowed(0.5, y: 8, blur: 12) { fill(shell, top: color(0xFFFFFF), bottom: color(0xC4C2C2)) }

    // Pivot cap
    let capRadius: CGFloat = small ? 58 : 43
    shadowed(0.38, y: 8, blur: 14) { fill(circle(pivot, capRadius), top: color(0xFFFFFF), bottom: color(0xD9D6D6)) }
    if small { stroke(circle(pivot, capRadius), color(0x000000, 0.22), tiny ? 14 : 6) }

    // Power light
    let led = CGPoint(x: 208, y: 816)
    let ledRadius: CGFloat = tiny ? 38 : small ? 30 : 21
    if !small { fill(circle(led, 30), top: color(0xB3B1B1), bottom: color(0xFFFFFF)) }
    fill(circle(led, ledRadius), top: color(0x35D65E), bottom: color(0x128A33))
    if !small { fill(circle(CGPoint(x: 205, y: 809), 8), top: color(0xFFFFFF, 0.75), bottom: color(0xFFFFFF, 0.05)) }

    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let specs: [(String, Int, String, String)] = [
    ("icon_16x16.png", 16, "16x16", "1x"),
    ("icon_16x16@2x.png", 32, "16x16", "2x"),
    ("icon_32x32.png", 32, "32x32", "1x"),
    ("icon_32x32@2x.png", 64, "32x32", "2x"),
    ("icon_128x128.png", 128, "128x128", "1x"),
    ("icon_128x128@2x.png", 256, "128x128", "2x"),
    ("icon_256x256.png", 256, "256x256", "1x"),
    ("icon_256x256@2x.png", 512, "256x256", "2x"),
    ("icon_512x512.png", 512, "512x512", "1x"),
    ("icon_512x512@2x.png", 1024, "512x512", "2x")
]

var imagesJSON: [[String: String]] = []
for (filename, px, ptSize, scale) in specs {
    let data = renderIcon(size: px)
    let dest = URL(fileURLWithPath: outputDir).appendingPathComponent(filename)
    try! data.write(to: dest)
    imagesJSON.append([
        "filename": filename,
        "idiom": "mac",
        "scale": scale,
        "size": ptSize
    ])
}

let contents: [String: Any] = [
    "images": imagesJSON,
    "info": ["author": "xcode", "version": 1]
]
let jsonData = try! JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try! jsonData.write(to: URL(fileURLWithPath: outputDir).appendingPathComponent("Contents.json"))

// Also write root Assets.xcassets/Contents.json
let assetRoot = URL(fileURLWithPath: outputDir).deletingLastPathComponent()
let rootJSON = try! JSONSerialization.data(withJSONObject: ["info": ["author": "xcode", "version": 1]], options: [.prettyPrinted])
try! rootJSON.write(to: assetRoot.appendingPathComponent("Contents.json"))

print("Generated AppIcon.appiconset in \(outputDir)")
