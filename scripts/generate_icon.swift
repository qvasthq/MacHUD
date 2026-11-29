#!/usr/bin/env swift
// Generates deterministic macOS AppIcon.iconset (16..1024px) for MacHUD using CoreGraphics.
// Style: Obsidian-titanium squircle + subtle Apple Silicon chip frame + mint-cyan-violet telemetry pulse + 3 indicator bars.

import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let outDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data {
    let s = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // macOS HIG icon canvas margin (~10% inset so Dock size matches system apps)
    let inset = s * 0.098
    let iconRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = iconRect.width * 0.225

    // 1. Subtle outer drop shadow + titanium bezel squircle
    ctx.saveGState()
    let outerPath = CGPath(roundedRect: iconRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.04, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    ctx.addPath(outerPath)
    ctx.setFillColor(CGColor(red: 0.16, green: 0.18, blue: 0.22, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Metallic titanium rim gradient
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.clip()
    let rimGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.42, green: 0.46, blue: 0.53, alpha: 1.0),
            CGColor(red: 0.22, green: 0.24, blue: 0.29, alpha: 1.0),
            CGColor(red: 0.12, green: 0.13, blue: 0.17, alpha: 1.0)
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    )!
    ctx.drawLinearGradient(rimGrad, start: CGPoint(x: s * 0.5, y: iconRect.maxY), end: CGPoint(x: s * 0.5, y: iconRect.minY), options: [])
    ctx.restoreGState()

    // 2. Inner recessed obsidian glass surface
    let bezel = iconRect.width * 0.048
    let innerRect = iconRect.insetBy(dx: bezel, dy: bezel)
    let innerRadius = radius * 0.84
    let innerPath = CGPath(roundedRect: innerRect, cornerWidth: innerRadius, cornerHeight: innerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(innerPath)
    ctx.clip()
    let bgGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1.0),
            CGColor(red: 0.05, green: 0.06, blue: 0.09, alpha: 1.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: s * 0.5, y: innerRect.maxY), end: CGPoint(x: s * 0.5, y: innerRect.minY), options: [])

    // Subtle top glass sheen arc
    let sheenRect = CGRect(x: innerRect.minX - innerRect.width * 0.15, y: innerRect.midY + innerRect.height * 0.05, width: innerRect.width * 1.3, height: innerRect.height * 0.7)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.045))
    ctx.fillEllipse(in: sheenRect)
    ctx.restoreGState()

    // Inner specular hairline
    ctx.saveGState()
    ctx.addPath(innerPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.setLineWidth(max(1.0, s * 0.004))
    ctx.strokePath()
    ctx.restoreGState()

    // 3. Minimalist Apple Silicon processor pins (subtle ticks around chip frame)
    let chipSize = innerRect.width * 0.44
    let chipCenterY = innerRect.midY + innerRect.height * 0.04
    let chipRect = CGRect(x: innerRect.midX - chipSize / 2, y: chipCenterY - chipSize / 2, width: chipSize, height: chipSize)
    let chipRadius = chipSize * 0.14

    if pixelSize >= 64 {
        let pinCount = 10
        let pinLen = chipSize * 0.085
        let pinGap = chipSize * 0.055
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0.65, green: 0.72, blue: 0.85, alpha: 0.35))
        ctx.setLineWidth(max(1.0, s * 0.0055))
        ctx.setLineCap(.round)
        for i in 0..<pinCount {
            let t = CGFloat(i + 1) / CGFloat(pinCount + 1)
            let px = chipRect.minX + chipSize * t
            let py = chipRect.minY + chipSize * t
            // Top & bottom pins
            ctx.move(to: CGPoint(x: px, y: chipRect.maxY + pinGap))
            ctx.addLine(to: CGPoint(x: px, y: chipRect.maxY + pinGap + pinLen))
            ctx.move(to: CGPoint(x: px, y: chipRect.minY - pinGap))
            ctx.addLine(to: CGPoint(x: px, y: chipRect.minY - pinGap - pinLen))
            // Left & right pins
            ctx.move(to: CGPoint(x: chipRect.minX - pinGap, y: py))
            ctx.addLine(to: CGPoint(x: chipRect.minX - pinGap - pinLen, y: py))
            ctx.move(to: CGPoint(x: chipRect.maxX + pinGap, y: py))
            ctx.addLine(to: CGPoint(x: chipRect.maxX + pinGap + pinLen, y: py))
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Shared mint -> cyan -> violet horizontal gradient
    let waveGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [
            CGColor(red: 0.30, green: 0.90, blue: 0.60, alpha: 1.0), // Mint
            CGColor(red: 0.38, green: 0.82, blue: 0.98, alpha: 1.0), // Cyan
            CGColor(red: 0.62, green: 0.50, blue: 0.98, alpha: 1.0)  // Violet
        ] as CFArray,
        locations: [0.0, 0.5, 1.0]
    )!

    // 4. Chip outline stroked with gradient
    let chipPath = CGPath(roundedRect: chipRect, cornerWidth: chipRadius, cornerHeight: chipRadius, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.025, color: CGColor(red: 0.40, green: 0.78, blue: 0.98, alpha: 0.35))
    ctx.addPath(chipPath)
    ctx.setLineWidth(max(1.5, s * 0.024))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(waveGrad, start: CGPoint(x: chipRect.minX, y: chipCenterY), end: CGPoint(x: chipRect.maxX, y: chipCenterY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // 5. Crisp telemetry pulse wave slicing across the chip
    let pulse = CGMutablePath()
    let leftX = innerRect.minX + innerRect.width * 0.14
    let rightX = innerRect.maxX - innerRect.width * 0.14
    let midX = innerRect.midX
    let amp = chipSize * 0.34
    pulse.move(to: CGPoint(x: leftX, y: chipCenterY))
    pulse.addLine(to: CGPoint(x: midX - chipSize * 0.24, y: chipCenterY))
    pulse.addLine(to: CGPoint(x: midX - chipSize * 0.15, y: chipCenterY - amp * 0.28))
    pulse.addLine(to: CGPoint(x: midX - chipSize * 0.05, y: chipCenterY + amp))
    pulse.addLine(to: CGPoint(x: midX + chipSize * 0.07, y: chipCenterY - amp * 0.85))
    pulse.addLine(to: CGPoint(x: midX + chipSize * 0.17, y: chipCenterY + amp * 0.32))
    pulse.addLine(to: CGPoint(x: midX + chipSize * 0.25, y: chipCenterY))
    pulse.addLine(to: CGPoint(x: rightX, y: chipCenterY))

    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.028, color: CGColor(red: 0.35, green: 0.85, blue: 0.95, alpha: 0.60))
    ctx.addPath(pulse)
    ctx.setLineWidth(max(1.6, s * 0.022))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(waveGrad, start: CGPoint(x: leftX, y: chipCenterY), end: CGPoint(x: rightX, y: chipCenterY), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()

    // 6. Three precision indicator pills underneath (CPU Mint, GPU Amber-Cyan, Memory Violet)
    let pillW = innerRect.width * 0.10
    let pillH = innerRect.height * 0.032
    let pillGap = innerRect.width * 0.04
    let totalPillsW = pillW * 3 + pillGap * 2
    let pillStartX = innerRect.midX - totalPillsW / 2
    let pillY = innerRect.minY + innerRect.height * 0.125

    let pillColors: [CGColor] = [
        CGColor(red: 0.35, green: 0.88, blue: 0.58, alpha: 0.95),
        CGColor(red: 0.45, green: 0.82, blue: 0.98, alpha: 0.95),
        CGColor(red: 0.62, green: 0.54, blue: 0.98, alpha: 0.95)
    ]
    for i in 0..<3 {
        let r = CGRect(x: pillStartX + CGFloat(i) * (pillW + pillGap), y: pillY, width: pillW, height: pillH)
        let p = CGPath(roundedRect: r, cornerWidth: pillH / 2, cornerHeight: pillH / 2, transform: nil)
        ctx.saveGState()
        ctx.addPath(p)
        ctx.setFillColor(pillColors[i])
        ctx.fillPath()
        ctx.restoreGState()
    }

    let cgImg = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImg)
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (name, px) in specs {
    let data = renderIcon(pixelSize: px)
    try data.write(to: outDir.appendingPathComponent(name))
}
print("Generated AppIcon.iconset at \(outDir.path)")
