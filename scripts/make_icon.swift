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
    let tilePath = CGPath(roundedRect: tile, cornerWidth: 210, cornerHeight: 210, transform: nil)

    context.saveGState()
    context.addPath(tilePath)
    context.clip()
    let colors = [
        CGColor(red: 0.08, green: 0.42, blue: 0.92, alpha: 1),
        CGColor(red: 0.10, green: 0.62, blue: 0.88, alpha: 1),
        CGColor(red: 0.16, green: 0.78, blue: 0.80, alpha: 1),
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]) {
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: 160, y: 900),
            end: CGPoint(x: 860, y: 120),
            options: []
        )
    }
    // Soft highlight in the upper-left.
    if let glow = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.28),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
        ] as CFArray,
        locations: [0, 1]
    ) {
        context.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: 310, y: 780),
            startRadius: 10,
            endCenter: CGPoint(x: 310, y: 780),
            endRadius: 480,
            options: []
        )
    }
    context.restoreGState()

    // Outer highlight border.
    context.addPath(tilePath)
    context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
    context.setLineWidth(10)
    context.strokePath()

    // Magnifying glass lens.
    let lensCenter = CGPoint(x: 470, y: 540)
    let lensRadius: CGFloat = 178
    context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
    context.setLineWidth(52)
    context.setLineCap(.round)
    context.addEllipse(in: CGRect(
        x: lensCenter.x - lensRadius,
        y: lensCenter.y - lensRadius,
        width: lensRadius * 2,
        height: lensRadius * 2
    ))
    context.strokePath()

    // Handle.
    context.setLineWidth(66)
    context.move(to: CGPoint(x: 600, y: 410))
    context.addLine(to: CGPoint(x: 770, y: 240))
    context.strokePath()

    // Sparkle at the upper-right of the lens.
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
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    sparkle(center: CGPoint(x: 704, y: 706), radius: 105, waist: 28)
    sparkle(center: CGPoint(x: 818, y: 806), radius: 42, waist: 11)
    context.setFillColor(CGColor(red: 0.86, green: 1, blue: 1, alpha: 0.95))
    sparkle(center: CGPoint(x: 332, y: 832), radius: 34, waist: 9)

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
