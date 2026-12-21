#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : FileManager.default.currentDirectoryPath)
let iconset = outputDirectory.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

func drawIcon(size: Int) -> CGImage? {
    let side = CGFloat(size)
    guard let context = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }
    context.scaleBy(x: side / 1024.0, y: side / 1024.0)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    let tile = CGRect(x: 64, y: 64, width: 896, height: 896)
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 214, cornerHeight: 214, transform: nil)

    // Deep-ocean midnight-blue -> cobalt -> luminous cyan-teal glass backdrop.
    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    let bgColors = [
        CGColor(red: 0.04, green: 0.11, blue: 0.30, alpha: 1),
        CGColor(red: 0.09, green: 0.30, blue: 0.72, alpha: 1),
        CGColor(red: 0.15, green: 0.74, blue: 0.86, alpha: 1),
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0, 0.54, 1]) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 150, y: 920),
            end: CGPoint(x: 880, y: 110),
            options: []
        )
    }

    // Soft upper-left atmospheric bloom.
    if let bloom = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            CGColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 0.34),
            CGColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0, 1]
    ) {
        context.drawRadialGradient(
            bloom,
            startCenter: CGPoint(x: 290, y: 800),
            startRadius: 12,
            endCenter: CGPoint(x: 290, y: 800),
            endRadius: 500,
            options: []
        )
    }

    // Subtle bottom-center ambient glow behind the waveform.
    if let waveGlow = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            CGColor(red: 0.25, green: 0.90, blue: 1.0, alpha: 0.32),
            CGColor(red: 0.25, green: 0.90, blue: 1.0, alpha: 0.0),
        ] as CFArray,
        locations: [0, 1]
    ) {
        context.drawRadialGradient(
            waveGlow,
            startCenter: CGPoint(x: 512, y: 500),
            startRadius: 20,
            endCenter: CGPoint(x: 512, y: 500),
            endRadius: 340,
            options: []
        )
    }
    context.restoreGState()

    // Specular rim border.
    context.addPath(tilePath)
    context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.26))
    context.setLineWidth(10)
    context.strokePath()

    // Five centered frosted-white rounded voice waveform bars.
    let barWidth: CGFloat = 78
    let barSpacing: CGFloat = 52
    let barHeights: [CGFloat] = [196, 368, 520, 368, 196]
    let totalWidth = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
    let startX = (1024.0 - totalWidth) / 2.0
    let centerY: CGFloat = 508.0

    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -14),
        blur: 28,
        color: CGColor(red: 0.02, green: 0.09, blue: 0.26, alpha: 0.36)
    )
    for (index, height) in barHeights.enumerated() {
        let x = startX + CGFloat(index) * (barWidth + barSpacing)
        let y = centerY - height / 2.0
        let rect = CGRect(x: x, y: y, width: barWidth, height: height)
        let path = CGPath(roundedRect: rect, cornerWidth: barWidth / 2.0, cornerHeight: barWidth / 2.0, transform: nil)
        let alpha: CGFloat = index == 2 ? 0.99 : (index == 1 || index == 3 ? 0.93 : 0.85)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
        context.addPath(path)
        context.fillPath()
    }
    context.restoreGState()

    // Subtle four-point sparkle in the upper-right to convey AI intelligence.
    func sparkle(center: CGPoint, radius: CGFloat, waist: CGFloat) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x, y: center.y + radius))
        path.addQuadCurve(to: CGPoint(x: center.x + radius, y: center.y), control: CGPoint(x: center.x + waist, y: center.y + waist))
        path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - radius), control: CGPoint(x: center.x + waist, y: center.y - waist))
        path.addQuadCurve(to: CGPoint(x: center.x - radius, y: center.y), control: CGPoint(x: center.x - waist, y: center.y - waist))
        path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + radius), control: CGPoint(x: center.x - waist, y: center.y + waist))
        path.closeSubpath()
        context.addPath(path)
        context.fillPath()
    }

    context.setFillColor(CGColor(red: 0.88, green: 0.99, blue: 1.0, alpha: 0.96))
    sparkle(center: CGPoint(x: 780, y: 786), radius: 66, waist: 16)
    context.setFillColor(CGColor(red: 0.80, green: 0.96, blue: 1.0, alpha: 0.85))
    sparkle(center: CGPoint(x: 848, y: 710), radius: 26, waist: 7)

    return context.makeImage()
}

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw NSError(domain: "Icon", code: 1)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw NSError(domain: "Icon", code: 2)
    }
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
    ("icon_512x512@2x.png", 1024),
]

for (name, size) in specs {
    guard let image = drawIcon(size: size) else {
        fatalError("Could not render icon size \(size)")
    }
    try writePNG(image, to: iconset.appendingPathComponent(name))
}
print("Iconset written to \(iconset.path)")
