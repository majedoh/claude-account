#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-icns-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let outputURL = URL(fileURLWithPath: outputPath, isDirectory: false)
let fm = FileManager.default

let iconSpecs: [(name: String, pixels: Int)] = [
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

func makeColorSpace() -> CGColorSpace {
    CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
}

func makeSquirclePath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
    let bezier = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
    return bezier.cgPathCompat
}

extension NSBezierPath {
    var cgPathCompat: CGPath {
        let path = CGMutablePath()
        var points = [NSPoint](repeating: .zero, count: 3)
        for index in 0..<elementCount {
            let type = element(at: index, associatedPoints: &points)
            switch type {
            case .moveTo:
                path.move(to: points[0])
            case .lineTo:
                path.addLine(to: points[0])
            case .curveTo:
                path.addCurve(to: points[2], control1: points[0], control2: points[1])
            case .cubicCurveTo:
                path.addCurve(to: points[2], control1: points[0], control2: points[1])
            case .quadraticCurveTo:
                path.addQuadCurve(to: points[1], control: points[0])
            case .closePath:
                path.closeSubpath()
            @unknown default:
                break
            }
        }
        return path
    }
}

func renderIconPNG(pixels: Int) throws -> Data {
    let colorSpace = makeColorSpace()
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "GenerateIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate CGContext"])
    }

    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    ctx.setAllowsAntialiasing(true)

    let scale = CGFloat(pixels) / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    // macOS standard icon inset & corner proportion on 1024x1024 canvas
    let bodyRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let cornerRadius: CGFloat = 186
    let squirclePath = makeSquirclePath(in: bodyRect, cornerRadius: cornerRadius)

    // Soft outer ambient shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -18),
        blur: 36,
        color: CGColor(colorSpace: colorSpace, components: [0.02, 0.03, 0.06, 0.52])!
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.07, 0.09, 0.14, 1.0])!)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle body
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // Dark obsidian-slate linear gradient
    let bgColors = [
        CGColor(colorSpace: colorSpace, components: [0.145, 0.175, 0.275, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.082, 0.098, 0.165, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.047, 0.059, 0.102, 1.0])!
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: 240, y: 924),
            end: CGPoint(x: 780, y: 100),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Top-left indigo radial glow
    let indigoGlowColors = [
        CGColor(colorSpace: colorSpace, components: [0.388, 0.400, 0.945, 0.34])!,
        CGColor(colorSpace: colorSpace, components: [0.388, 0.400, 0.945, 0.0])!
    ] as CFArray
    if let indigoGlow = CGGradient(colorsSpace: colorSpace, colors: indigoGlowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            indigoGlow,
            startCenter: CGPoint(x: 290, y: 740),
            startRadius: 10,
            endCenter: CGPoint(x: 290, y: 740),
            endRadius: 520,
            options: [.drawsAfterEndLocation]
        )
    }

    // Bottom-right teal radial glow
    let tealGlowColors = [
        CGColor(colorSpace: colorSpace, components: [0.078, 0.722, 0.651, 0.28])!,
        CGColor(colorSpace: colorSpace, components: [0.078, 0.722, 0.651, 0.0])!
    ] as CFArray
    if let tealGlow = CGGradient(colorsSpace: colorSpace, colors: tealGlowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            tealGlow,
            startCenter: CGPoint(x: 740, y: 280),
            startRadius: 10,
            endCenter: CGPoint(x: 740, y: 280),
            endRadius: 480,
            options: [.drawsAfterEndLocation]
        )
    }

    // Subtle diagonal grid sheen lines
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1.0, 1.0, 1.0, 0.035])!)
    ctx.setLineWidth(2)
    for offset in stride(from: 220.0, through: 820.0, by: 120.0) {
        ctx.move(to: CGPoint(x: 100, y: offset))
        ctx.addLine(to: CGPoint(x: 924, y: offset))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle inner rim highlight
    let rimRect = bodyRect.insetBy(dx: 5, dy: 5)
    let rimPath = makeSquirclePath(in: rimRect, cornerRadius: cornerRadius - 4)
    ctx.saveGState()
    ctx.addPath(rimPath)
    ctx.setLineWidth(8)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let rimColors = [
        CGColor(colorSpace: colorSpace, components: [0.85, 0.90, 1.0, 0.28])!,
        CGColor(colorSpace: colorSpace, components: [0.45, 0.58, 0.95, 0.10])!,
        CGColor(colorSpace: colorSpace, components: [0.15, 0.78, 0.72, 0.20])!
    ] as CFArray
    if let rimGradient = CGGradient(colorsSpace: colorSpace, colors: rimColors, locations: [0.0, 0.5, 1.0]) {
        ctx.drawLinearGradient(
            rimGradient,
            start: CGPoint(x: 512, y: 924),
            end: CGPoint(x: 512, y: 100),
            options: []
        )
    }
    ctx.restoreGState()

    // Glowing terminal prompt chevron '>' and underscore '_'
    let promptPath = CGMutablePath()
    // Chevron '>'
    promptPath.move(to: CGPoint(x: 270, y: 632))
    promptPath.addLine(to: CGPoint(x: 454, y: 492))
    promptPath.addLine(to: CGPoint(x: 270, y: 352))

    // Underscore '_'
    promptPath.move(to: CGPoint(x: 510, y: 352))
    promptPath.addLine(to: CGPoint(x: 726, y: 352))

    // Outer glow for prompt
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: 32,
        color: CGColor(colorSpace: colorSpace, components: [0.22, 0.78, 0.85, 0.75])!
    )
    ctx.addPath(promptPath)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(64)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.40, 0.70, 1.0, 0.35])!)
    ctx.strokePath()
    ctx.restoreGState()

    // Gradient stroke for prompt
    ctx.saveGState()
    ctx.addPath(promptPath)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(62)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let promptColors = [
        CGColor(colorSpace: colorSpace, components: [0.58, 0.62, 1.0, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.26, 0.85, 0.88, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.20, 0.90, 0.74, 1.0])!
    ] as CFArray
    if let promptGradient = CGGradient(colorsSpace: colorSpace, colors: promptColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            promptGradient,
            start: CGPoint(x: 250, y: 650),
            end: CGPoint(x: 740, y: 330),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // Top-right multi-account switcher badge accent
    let badgeCenter = CGPoint(x: 744, y: 744)
    let badgeRadius: CGFloat = 88

    // Subtle secondary account pill behind active badge
    ctx.saveGState()
    let secondaryRect = CGRect(x: badgeCenter.x - 122, y: badgeCenter.y - 54, width: 108, height: 108)
    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.39, 0.42, 0.95, 0.35])!)
    ctx.fillEllipse(in: secondaryRect)
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.65, 0.68, 1.0, 0.55])!)
    ctx.setLineWidth(6)
    ctx.strokeEllipse(in: secondaryRect)
    ctx.restoreGState()

    // Active account glowing badge circle
    let badgeRect = CGRect(
        x: badgeCenter.x - badgeRadius,
        y: badgeCenter.y - badgeRadius,
        width: badgeRadius * 2,
        height: badgeRadius * 2
    )
    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: 24,
        color: CGColor(colorSpace: colorSpace, components: [0.12, 0.84, 0.74, 0.65])!
    )
    ctx.addEllipse(in: badgeRect)
    ctx.clip()
    let badgeColors = [
        CGColor(colorSpace: colorSpace, components: [0.22, 0.88, 0.78, 1.0])!,
        CGColor(colorSpace: colorSpace, components: [0.27, 0.46, 0.96, 1.0])!
    ] as CFArray
    if let badgeGradient = CGGradient(colorsSpace: colorSpace, colors: badgeColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            badgeGradient,
            start: CGPoint(x: badgeRect.minX, y: badgeRect.maxY),
            end: CGPoint(x: badgeRect.maxX, y: badgeRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // Crisp dark ring & bright account silhouette inside badge
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [0.06, 0.08, 0.13, 0.85])!)
    ctx.setLineWidth(10)
    ctx.strokeEllipse(in: badgeRect.insetBy(dx: -5, dy: -5))

    ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.06, 0.08, 0.14, 0.92])!)
    let headRect = CGRect(x: badgeCenter.x - 24, y: badgeCenter.y + 4, width: 48, height: 48)
    ctx.fillEllipse(in: headRect)

    let shouldersPath = CGMutablePath()
    shouldersPath.addArc(
        center: CGPoint(x: badgeCenter.x, y: badgeCenter.y - 58),
        radius: 50,
        startAngle: 0.18 * .pi,
        endAngle: 0.82 * .pi,
        clockwise: false
    )
    shouldersPath.closeSubpath()
    ctx.addPath(shouldersPath)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

    guard let cgImage = ctx.makeImage() else {
        throw NSError(domain: "GenerateIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to make CGImage"])
    }
    let bitmapRep = NSBitmapImageRep(cgImage: cgImage)
    bitmapRep.size = NSSize(width: pixels, height: pixels)
    guard let pngData = bitmapRep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GenerateIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    return pngData
}

let tempDir = fm.temporaryDirectory.appendingPathComponent("ClaudeAccountBarIcon-\(UUID().uuidString)", isDirectory: true)
let iconsetDir = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)

defer {
    try? fm.removeItem(at: tempDir)
}

do {
    try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)
    for spec in iconSpecs {
        let pngData = try renderIconPNG(pixels: spec.pixels)
        let targetFile = iconsetDir.appendingPathComponent(spec.name, isDirectory: false)
        try pngData.write(to: targetFile, options: .atomic)
    }

    try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    if fm.fileExists(atPath: outputURL.path) {
        try fm.removeItem(at: outputURL)
    }

    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    process.arguments = ["-c", "icns", iconsetDir.path, "-o", outputURL.path]
    process.standardInput = FileHandle.nullDevice
    let stderrPipe = Pipe()
    process.standardError = stderrPipe
    try process.run()
    process.waitUntilExit()

    guard process.terminationStatus == 0 else {
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrMessage = String(decoding: stderrData, as: UTF8.self)
        fputs("iconutil failed with exit code \(process.terminationStatus): \(stderrMessage)\n", stderr)
        exit(1)
    }

    guard fm.fileExists(atPath: outputURL.path) else {
        fputs("Expected generated icns at \(outputURL.path)\n", stderr)
        exit(1)
    }
} catch {
    fputs("Failed to generate AppIcon.icns: \(error.localizedDescription)\n", stderr)
    exit(1)
}
