import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Draws numbered Set-of-Mark boxes (AX controls + Vision OCR text) and any
/// active user-authored ink annotations onto the current window screenshot.
enum SetOfMarkRenderer {
    static func render(
        image: CGImage,
        windowFrame: CGRect,
        targets: [AXElementSnapshot],
        userAnnotations: [OverlayInkStroke] = [],
        maximumMarks: Int = 90
    ) -> Data? {
        guard windowFrame.width > 0, windowFrame.height > 0 else { return nil }
        let pixelWidth = image.width
        let pixelHeight = image.height
        guard pixelWidth > 0, pixelHeight > 0 else { return nil }

        let visible = targets.filter { target in
            (target.isInteractable || target.role == "OCR")
                && target.frame.width >= 3
                && target.frame.height >= 3
                && target.frame.intersects(windowFrame)
        }
        let axTargets = visible.filter { $0.role != "OCR" }.sorted { $0.id < $1.id }
        let ocrTargets = visible.filter { $0.role == "OCR" }.sorted { $0.id < $1.id }
        var selected: [AXElementSnapshot] = []
        let axLimit = maximumMarks >= 80 ? maximumMarks - 24 : maximumMarks
        selected.append(contentsOf: axTargets.prefix(max(1, axLimit)))
        let remaining = maximumMarks - selected.count
        if remaining > 0 {
            selected.append(contentsOf: ocrTargets.prefix(remaining))
        }

        guard let context = CGContext(
            data: nil,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        context.draw(image, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))

        let scaleX = CGFloat(pixelWidth) / windowFrame.width
        let scaleY = CGFloat(pixelHeight) / windowFrame.height
        if !userAnnotations.isEmpty {
            drawUserAnnotations(
                userAnnotations,
                in: context,
                windowFrame: windowFrame,
                pixelHeight: CGFloat(pixelHeight),
                scaleX: scaleX,
                scaleY: scaleY
            )
        }

        guard !selected.isEmpty else {
            return encodeJPEG(context.makeImage())
        }

        let fontSize = max(11, min(16, CGFloat(max(pixelWidth, pixelHeight)) / 85))
        let badgeHeight = fontSize + 7

        for target in selected {
            let global = target.frame.intersection(windowFrame)
            guard !global.isNull, global.width >= 2, global.height >= 2 else { continue }
            let localX = (global.minX - windowFrame.minX) * scaleX
            let localTop = (global.minY - windowFrame.minY) * scaleY
            let localW = max(2, global.width * scaleX)
            let localH = max(2, global.height * scaleY)
            let rect = CGRect(
                x: localX,
                y: CGFloat(pixelHeight) - localTop - localH,
                width: localW,
                height: localH
            )

            let isOCR = target.role == "OCR"
            let color = isOCR
                ? CGColor(red: 1.0, green: 0.82, blue: 0.16, alpha: 0.95)
                : CGColor(red: 0.0, green: 0.88, blue: 1.0, alpha: 0.95)

            context.saveGState()
            context.setStrokeColor(color)
            context.setLineWidth(max(1.5, fontSize / 8))
            context.setLineJoin(.round)
            let rounded = CGPath(
                roundedRect: rect,
                cornerWidth: min(4, localW / 4),
                cornerHeight: min(4, localH / 4),
                transform: nil
            )
            context.addPath(rounded)
            context.strokePath()

            let badgeText = "#\(target.id)"
            let badgeSize = textSize(badgeText, fontSize: fontSize)
            let badgeWidth = badgeSize.width + 8
            let badgeRect = CGRect(
                x: min(max(0, localX), CGFloat(pixelWidth) - badgeWidth),
                y: min(max(0, CGFloat(pixelHeight) - localTop), CGFloat(pixelHeight) - badgeHeight),
                width: badgeWidth,
                height: badgeHeight
            )
            context.setFillColor(color)
            context.addPath(CGPath(
                roundedRect: badgeRect,
                cornerWidth: 3,
                cornerHeight: 3,
                transform: nil
            ))
            context.fillPath()
            drawText(
                badgeText,
                in: context,
                origin: CGPoint(
                    x: badgeRect.minX + 4,
                    y: badgeRect.minY + 3
                ),
                fontSize: fontSize,
                color: CGColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 1)
            )
            context.restoreGState()
        }
        return encodeJPEG(context.makeImage())
    }

    private static func drawUserAnnotations(
        _ strokes: [OverlayInkStroke],
        in context: CGContext,
        windowFrame: CGRect,
        pixelHeight: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat
    ) {
        let avgScale = (scaleX + scaleY) * 0.5
        for stroke in strokes where stroke.points.count >= 2 {
            context.saveGState()
            context.setLineCap(.round)
            context.setLineJoin(.round)
            let lineWidth = max(3.0, stroke.lineWidth * avgScale)
            let mapped: [CGPoint] = stroke.points.map { p in
                let lx = (p.x - windowFrame.minX) * scaleX
                let ly = pixelHeight - (p.y - windowFrame.minY) * scaleY
                return CGPoint(x: lx, y: ly)
            }
            let path = CGMutablePath()
            path.move(to: mapped[0])
            for pt in mapped.dropFirst() {
                path.addLine(to: pt)
            }
            context.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.32))
            context.setLineWidth(lineWidth + 2.5)
            context.addPath(path)
            context.strokePath()

            let rgba = stroke.color.rgba
            let alpha = rgba.a * stroke.style.opacityMultiplier
            context.setStrokeColor(CGColor(red: rgba.r, green: rgba.g, blue: rgba.b, alpha: alpha))
            context.setLineWidth(lineWidth)
            context.addPath(path)
            context.strokePath()
            context.restoreGState()
        }
    }

    private static func encodeJPEG(_ image: CGImage?) -> Data? {
        guard let image else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private static func attributed(_ text: String, fontSize: CGFloat, color: CGColor) -> NSAttributedString {
        let font = CTFontCreateWithName("SFProText-Semibold" as CFString, fontSize, nil)
        return NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ])
    }

    private static func textSize(_ text: String, fontSize: CGFloat) -> CGSize {
        let line = CTLineCreateWithAttributedString(
            attributed(text, fontSize: fontSize, color: CGColor(gray: 0, alpha: 1))
        )
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        return CGSize(width: width, height: ascent + descent + leading)
    }

    private static func drawText(
        _ text: String,
        in context: CGContext,
        origin: CGPoint,
        fontSize: CGFloat,
        color: CGColor
    ) {
        let line = CTLineCreateWithAttributedString(
            attributed(text, fontSize: fontSize, color: color)
        )
        context.textMatrix = .identity
        context.textPosition = origin
        CTLineDraw(line, context)
    }
}
