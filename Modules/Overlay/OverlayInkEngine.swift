import CoreGraphics
import Foundation
import SwiftUI

public enum OverlayInkColor: String, Codable, Sendable, CaseIterable, Identifiable {
    case red
    case orange
    case yellow
    case green
    case blue
    case cyan
    case purple
    case white

    public var id: String { rawValue }

    public var chineseName: String {
        switch self {
        case .red: return "红"
        case .orange: return "橙"
        case .yellow: return "黄"
        case .green: return "绿"
        case .blue: return "蓝"
        case .cyan: return "青"
        case .purple: return "紫"
        case .white: return "白"
        }
    }

    public static func parse(_ raw: String?) -> OverlayInkColor {
        guard let cleaned = raw?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
            !cleaned.isEmpty
        else {
            return .red
        }
        if let exact = OverlayInkColor(rawValue: cleaned) {
            return exact
        }
        switch cleaned {
        case "红", "红色", "crimson", "coral", "pink": return .red
        case "橙", "橙色", "amber": return .orange
        case "黄", "黄色", "gold": return .yellow
        case "绿", "绿色", "mint": return .green
        case "蓝", "蓝色", "sky": return .blue
        case "青", "青色", "teal": return .cyan
        case "紫", "紫色", "violet", "indigo": return .purple
        case "白", "白色": return .white
        default: return .red
        }
    }

    public var rgba: (r: Double, g: Double, b: Double, a: Double) {
        switch self {
        case .red: return (1.0, 0.23, 0.19, 0.96)       // Apple systemRed
        case .orange: return (1.0, 0.58, 0.0, 0.96)     // Apple systemOrange
        case .yellow: return (1.0, 0.80, 0.0, 0.96)     // Apple systemYellow
        case .green: return (0.20, 0.78, 0.35, 0.96)    // Apple systemGreen
        case .blue: return (0.04, 0.52, 1.0, 0.96)      // Apple systemBlue
        case .cyan: return (0.20, 0.78, 0.98, 0.96)     // Apple systemCyan
        case .purple: return (0.69, 0.32, 0.87, 0.96)   // Apple systemPurple
        case .white: return (1.0, 1.0, 1.0, 0.95)
        }
    }

    public var swiftUIColor: Color {
        let c = rgba
        return Color(red: c.r, green: c.g, blue: c.b, opacity: c.a)
    }

    public var cgColor: CGColor {
        let c = rgba
        return CGColor(red: c.r, green: c.g, blue: c.b, alpha: c.a)
    }
}

public enum OverlayInkStyle: String, Codable, Sendable, CaseIterable {
    case pen
    case highlighter

    public var defaultWidth: CGFloat {
        switch self {
        case .pen: return 4.0
        case .highlighter: return 16.0
        }
    }

    public var opacityMultiplier: Double {
        switch self {
        case .pen: return 1.0
        case .highlighter: return 0.38
        }
    }
}

/// One vector ink stroke in global Quartz top-left screen coordinates.
public struct OverlayInkStroke: Sendable, Equatable, Identifiable {
    public let id: UUID
    public var points: [CGPoint]
    public let color: OverlayInkColor
    public let lineWidth: CGFloat
    public let style: OverlayInkStyle
    public let label: String?
    public let labelAnchor: CGPoint?
    public let createdAt: Date
    /// Nil means persistent until cleared (used for user-drawn annotations).
    public let duration: TimeInterval?
    public let isUserAuthored: Bool

    public init(
        id: UUID = UUID(),
        points: [CGPoint],
        color: OverlayInkColor = .red,
        lineWidth: CGFloat = 4.0,
        style: OverlayInkStyle = .pen,
        label: String? = nil,
        labelAnchor: CGPoint? = nil,
        createdAt: Date = Date(),
        duration: TimeInterval? = 5.0,
        isUserAuthored: Bool = false
    ) {
        self.id = id
        self.points = points
        self.color = color
        self.lineWidth = lineWidth
        self.style = style
        self.label = label
        self.labelAnchor = labelAnchor
        self.createdAt = createdAt
        self.duration = duration
        self.isUserAuthored = isUserAuthored
    }

    public var boundingRect: CGRect {
        guard let first = points.first else { return .null }
        var minX = first.x
        var maxX = first.x
        var minY = first.y
        var maxY = first.y
        for p in points.dropFirst() {
            if p.x < minX { minX = p.x }
            if p.x > maxX { maxX = p.x }
            if p.y < minY { minY = p.y }
            if p.y > maxY { maxY = p.y }
        }
        return CGRect(
            x: minX,
            y: minY,
            width: max(1, maxX - minX),
            height: max(1, maxY - minY)
        )
    }
}

/// Parametric curve and smooth spline generator so the model emits compact
/// semantic parameters while OpenDive renders accurate, crisp hand-drawn paths.
public enum OverlayInkEngine {
    /// Generates an organic hand-drawn oval circling `rect` (slightly
    /// overlapped start/end like a real pen).
    public static func handDrawnCirclePoints(
        around rect: CGRect,
        padding: CGFloat = 8,
        segments: Int = 44
    ) -> [CGPoint] {
        let expanded = rect.insetBy(dx: -padding, dy: -padding)
        let rx = max(14, expanded.width * 0.5)
        let ry = max(14, expanded.height * 0.5)
        let cx = expanded.midX
        let cy = expanded.midY
        // Start slightly past top-left and overshoot by ~18 degrees for natural ink closure.
        let startAngle: CGFloat = -CGFloat.pi * 0.62
        let sweep: CGFloat = CGFloat.pi * 2.10
        var pts: [CGPoint] = []
        pts.reserveCapacity(segments + 1)
        for i in 0...segments {
            let t = CGFloat(i) / CGFloat(segments)
            let theta = startAngle + sweep * t
            let wobble = 1.0 + 0.025 * sin(theta * 3.0 + 0.4) + 0.015 * cos(theta * 2.0)
            let x = cx + rx * wobble * cos(theta)
            let y = cy + ry * wobble * sin(theta)
            pts.append(CGPoint(x: x, y: y))
        }
        return pts
    }

    /// Generates a slightly arched shaft + crisp V-shaped arrowhead from `start` to `end`.
    public static func arrowStrokePointSets(
        from start: CGPoint,
        to end: CGPoint
    ) -> [[CGPoint]] {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length >= 2 else { return [[start, end]] }

        let nx = -dy / length
        let ny = dx / length
        let bow = min(22, length * 0.09)
        let control = CGPoint(
            x: (start.x + end.x) * 0.5 + nx * bow,
            y: (start.y + end.y) * 0.5 + ny * bow
        )
        let steps = max(12, min(32, Int(length / 10)))
        var shaft: [CGPoint] = []
        shaft.reserveCapacity(steps + 1)
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let inv = 1 - t
            let x = inv * inv * start.x + 2 * inv * t * control.x + t * t * end.x
            let y = inv * inv * start.y + 2 * inv * t * control.y + t * t * end.y
            shaft.append(CGPoint(x: x, y: y))
        }

        // Tangent at t = 1 is end - control.
        let angle = atan2(end.y - control.y, end.x - control.x)
        let headLen = min(22, max(11, length * 0.16))
        let spread: CGFloat = .pi / 6.2
        let leftWing = CGPoint(
            x: end.x - headLen * cos(angle - spread),
            y: end.y - headLen * sin(angle - spread)
        )
        let rightWing = CGPoint(
            x: end.x - headLen * cos(angle + spread),
            y: end.y - headLen * sin(angle + spread)
        )
        return [shaft, [leftWing, end, rightWing]]
    }

    /// Generates clean parametric strokes for common shapes and digits (0–9,
    /// including a smooth figure-8), centered at `center` within `size`.
    public static func shapeStrokePointSets(
        shape rawShape: String,
        center: CGPoint,
        size: CGSize
    ) -> [[CGPoint]] {
        let key = rawShape.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let w = max(24, size.width)
        let h = max(24, size.height)
        let rect = CGRect(x: center.x - w * 0.5, y: center.y - h * 0.5, width: w, height: h)

        switch key {
        case "circle", "oval", "ellipse", "圆", "圆圈", "圈":
            return [handDrawnCirclePoints(around: rect, padding: 0)]

        case "rect", "rectangle", "box", "square", "框", "方框", "矩形":
            let pts: [CGPoint] = [
                CGPoint(x: rect.minX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.minY),
                CGPoint(x: rect.maxX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.maxY),
                CGPoint(x: rect.minX, y: rect.minY),
            ]
            return [resample(points: pts, spacing: 10)]

        case "check", "checkmark", "tick", "勾", "对勾":
            let pts = [
                CGPoint(x: rect.minX + w * 0.14, y: rect.minY + h * 0.54),
                CGPoint(x: rect.minX + w * 0.42, y: rect.maxY - h * 0.16),
                CGPoint(x: rect.maxX - w * 0.10, y: rect.minY + h * 0.18),
            ]
            return [resample(points: pts, spacing: 8)]

        case "cross", "x", "叉", "叉号":
            let a = resample(points: [
                CGPoint(x: rect.minX + w * 0.16, y: rect.minY + h * 0.16),
                CGPoint(x: rect.maxX - w * 0.16, y: rect.maxY - h * 0.16),
            ], spacing: 8)
            let b = resample(points: [
                CGPoint(x: rect.maxX - w * 0.16, y: rect.minY + h * 0.16),
                CGPoint(x: rect.minX + w * 0.16, y: rect.maxY - h * 0.16),
            ], spacing: 8)
            return [a, b]

        case "underline", "line", "下划线", "横线":
            let y = rect.maxY
            var pts: [CGPoint] = []
            let steps = 20
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps)
                let x = rect.minX + w * t
                let wave = sin(t * .pi) * -2.2
                pts.append(CGPoint(x: x, y: y + wave))
            }
            return [pts]

        case "star", "星", "五角星":
            var pts: [CGPoint] = []
            let rOuter = min(w, h) * 0.5
            let rInner = rOuter * 0.42
            for i in 0...10 {
                let angle = -CGFloat.pi / 2 + CGFloat(i) * (.pi / 5)
                let r = (i % 2 == 0) ? rOuter : rInner
                pts.append(CGPoint(x: center.x + r * cos(angle), y: center.y + r * sin(angle)))
            }
            return [resample(points: pts, spacing: 8)]

        case "8", "digit_8", "figure_8", "figure8", "八":
            // Vertical figure-8 (Lissajous-like continuous loop, slightly wider bottom loop).
            let segments = 56
            var pts: [CGPoint] = []
            pts.reserveCapacity(segments + 1)
            let rxTop = w * 0.34
            let rxBot = w * 0.40
            let ry = h * 0.46
            for i in 0...segments {
                let t = CGFloat(i) / CGFloat(segments) * (.pi * 2)
                let yNorm = -cos(t) // -1 (top) -> +1 (bottom) -> -1
                let rx = yNorm < 0 ? rxTop : rxBot
                let x = center.x + rx * sin(2 * t)
                let y = center.y + ry * yNorm
                pts.append(CGPoint(x: x, y: y))
            }
            return [pts]

        case "0", "digit_0", "零":
            let ovalRect = CGRect(x: center.x - w * 0.34, y: center.y - h * 0.46, width: w * 0.68, height: h * 0.92)
            return [handDrawnCirclePoints(around: ovalRect, padding: 0)]

        case "1", "digit_1", "一":
            return [resample(points: [
                CGPoint(x: center.x - w * 0.14, y: rect.minY + h * 0.20),
                CGPoint(x: center.x + w * 0.02, y: rect.minY + h * 0.06),
                CGPoint(x: center.x + w * 0.02, y: rect.maxY - h * 0.06),
            ], spacing: 8)]

        case "2", "digit_2", "二":
            return [resample(points: [
                CGPoint(x: rect.minX + w * 0.20, y: rect.minY + h * 0.24),
                CGPoint(x: center.x, y: rect.minY + h * 0.08),
                CGPoint(x: rect.maxX - w * 0.20, y: rect.minY + h * 0.24),
                CGPoint(x: rect.maxX - w * 0.22, y: rect.minY + h * 0.46),
                CGPoint(x: rect.minX + w * 0.18, y: rect.maxY - h * 0.08),
                CGPoint(x: rect.maxX - w * 0.16, y: rect.maxY - h * 0.08),
            ], spacing: 8)]

        case "3", "digit_3", "三":
            return [resample(points: [
                CGPoint(x: rect.minX + w * 0.22, y: rect.minY + h * 0.18),
                CGPoint(x: center.x + w * 0.06, y: rect.minY + h * 0.08),
                CGPoint(x: rect.maxX - w * 0.20, y: rect.minY + h * 0.26),
                CGPoint(x: center.x, y: center.y),
                CGPoint(x: rect.maxX - w * 0.18, y: rect.maxY - h * 0.26),
                CGPoint(x: center.x + w * 0.04, y: rect.maxY - h * 0.08),
                CGPoint(x: rect.minX + w * 0.20, y: rect.maxY - h * 0.18),
            ], spacing: 8)]

        case "4", "digit_4", "四":
            return [
                resample(points: [
                    CGPoint(x: rect.maxX - w * 0.26, y: rect.minY + h * 0.08),
                    CGPoint(x: rect.minX + w * 0.18, y: rect.minY + h * 0.62),
                    CGPoint(x: rect.maxX - w * 0.14, y: rect.minY + h * 0.62),
                ], spacing: 8),
                resample(points: [
                    CGPoint(x: rect.maxX - w * 0.26, y: rect.minY + h * 0.08),
                    CGPoint(x: rect.maxX - w * 0.26, y: rect.maxY - h * 0.08),
                ], spacing: 8),
            ]

        case "5", "digit_5", "五":
            return [resample(points: [
                CGPoint(x: rect.maxX - w * 0.20, y: rect.minY + h * 0.10),
                CGPoint(x: rect.minX + w * 0.22, y: rect.minY + h * 0.10),
                CGPoint(x: rect.minX + w * 0.20, y: rect.minY + h * 0.46),
                CGPoint(x: center.x + w * 0.08, y: rect.minY + h * 0.42),
                CGPoint(x: rect.maxX - w * 0.18, y: rect.maxY - h * 0.28),
                CGPoint(x: center.x, y: rect.maxY - h * 0.08),
                CGPoint(x: rect.minX + w * 0.20, y: rect.maxY - h * 0.16),
            ], spacing: 8)]

        case "6", "digit_6", "六":
            return [resample(points: [
                CGPoint(x: rect.maxX - w * 0.24, y: rect.minY + h * 0.12),
                CGPoint(x: rect.minX + w * 0.24, y: rect.minY + h * 0.36),
                CGPoint(x: rect.minX + w * 0.20, y: rect.maxY - h * 0.24),
                CGPoint(x: center.x + w * 0.04, y: rect.maxY - h * 0.08),
                CGPoint(x: rect.maxX - w * 0.20, y: rect.maxY - h * 0.26),
                CGPoint(x: center.x + w * 0.02, y: center.y),
                CGPoint(x: rect.minX + w * 0.22, y: rect.maxY - h * 0.34),
            ], spacing: 8)]

        case "7", "digit_7", "七":
            return [resample(points: [
                CGPoint(x: rect.minX + w * 0.18, y: rect.minY + h * 0.12),
                CGPoint(x: rect.maxX - w * 0.18, y: rect.minY + h * 0.12),
                CGPoint(x: center.x - w * 0.06, y: rect.maxY - h * 0.08),
            ], spacing: 8)]

        case "9", "digit_9", "九":
            return [resample(points: [
                CGPoint(x: rect.maxX - w * 0.22, y: rect.minY + h * 0.34),
                CGPoint(x: center.x - w * 0.02, y: center.y),
                CGPoint(x: rect.minX + w * 0.20, y: rect.minY + h * 0.28),
                CGPoint(x: center.x, y: rect.minY + h * 0.08),
                CGPoint(x: rect.maxX - w * 0.20, y: rect.minY + h * 0.26),
                CGPoint(x: rect.maxX - w * 0.24, y: rect.maxY - h * 0.28),
                CGPoint(x: center.x - w * 0.06, y: rect.maxY - h * 0.08),
                CGPoint(x: rect.minX + w * 0.24, y: rect.maxY - h * 0.14),
            ], spacing: 8)]

        default:
            return [handDrawnCirclePoints(around: rect, padding: 0)]
        }
    }

    /// Builds a smooth quadratic-midpoint SwiftUI `Path` from local points.
    public static func smoothPath(from points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y + 0.5))
            return path
        }
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for i in 1..<(points.count - 1) {
            let current = points[i]
            let next = points[i + 1]
            let mid = CGPoint(x: (current.x + next.x) * 0.5, y: (current.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: current)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }

    /// Resamples a polyline to uniform spacing for smooth `drag_path` CGEvents.
    public static func resample(points: [CGPoint], spacing: CGFloat = 8) -> [CGPoint] {
        guard points.count >= 2, spacing > 0.5 else { return points }
        var result: [CGPoint] = [points[0]]
        for i in 1..<points.count {
            let a = points[i - 1]
            let b = points[i]
            let dist = hypot(b.x - a.x, b.y - a.y)
            if dist < 0.5 { continue }
            let steps = max(1, Int(ceil(dist / spacing)))
            for s in 1...steps {
                let t = CGFloat(s) / CGFloat(steps)
                result.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            }
        }
        return result
    }
}
