import SwiftUI

struct OverlayCanvasView: View {
    @ObservedObject var model: OverlayCanvasModel
    let screenFrame: CGRect
    let primaryHeight: CGFloat

    private let accent = Color(red: 0.16, green: 0.72, blue: 1.0)
    private let rippleColor = Color(red: 0.36, green: 0.86, blue: 1.0)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    draw(
                        context: &context,
                        size: size,
                        now: timeline.date.timeIntervalSinceReferenceDate
                    )
                }
                if let hint = model.hint, let placement = hintPlacement(hint) {
                    hintBubble(hint, placement: placement)
                }
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
        .allowsHitTesting(false)
        .background(Color.clear)
    }

    private func localRect(for globalRect: CGRect) -> CGRect {
        OverlayGeometry.localRect(
            forGlobalRect: globalRect,
            screenFrame: screenFrame,
            primaryHeight: primaryHeight
        )
    }

    private func draw(context: inout GraphicsContext, size: CGSize, now: TimeInterval) {
        if let aim = model.aim {
            let rect = localRect(for: aim.frame)
            if OverlayGeometry.isVisible(rect, screenSize: size) {
                let elapsed = max(0, now - aim.createdAt.timeIntervalSinceReferenceDate)
                let pulse = 0.78 + 0.22 * (0.5 + 0.5 * sin(elapsed * 7))
                let path = Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 9)
                context.stroke(path, with: .color(accent.opacity(0.22)), lineWidth: 12)
                context.stroke(path, with: .color(.white.opacity(0.95)), lineWidth: 2.2)
                context.stroke(path, with: .color(accent.opacity(pulse)), lineWidth: 3.6)

                let corner = Path { p in
                    let inset = rect.insetBy(dx: -3, dy: -3)
                    let length: CGFloat = 14
                    for cornerPoint in [
                        CGPoint(x: inset.minX, y: inset.minY),
                        CGPoint(x: inset.maxX, y: inset.minY),
                        CGPoint(x: inset.minX, y: inset.maxY),
                        CGPoint(x: inset.maxX, y: inset.maxY),
                    ] {
                        let sx: CGFloat = cornerPoint.x == inset.minX ? 1 : -1
                        let sy: CGFloat = cornerPoint.y == inset.minY ? 1 : -1
                        p.move(to: cornerPoint)
                        p.addLine(to: CGPoint(x: cornerPoint.x + sx * length, y: cornerPoint.y))
                        p.move(to: cornerPoint)
                        p.addLine(to: CGPoint(x: cornerPoint.x, y: cornerPoint.y + sy * length))
                    }
                }
                context.stroke(corner, with: .color(.white), lineWidth: 3)
            }
        }

        if let ripple = model.ripple {
            let rect = localRect(for: ripple.frame)
            if OverlayGeometry.isVisible(rect, screenSize: size) {
                let elapsed = max(0, now - ripple.createdAt.timeIntervalSinceReferenceDate)
                let progress = min(max(elapsed / max(ripple.duration, 0.1), 0), 1)
                let baseRadius = max(rect.width, rect.height) * 0.5 + 4
                let center = CGPoint(x: rect.midX, y: rect.midY)
                for ring in 0..<3 {
                    let offset = Double(ring) * 0.22
                    let phase = (progress + offset).truncatingRemainder(dividingBy: 1)
                    let radius = baseRadius + CGFloat(phase) * 52
                    let alpha = (1 - phase) * 0.9
                    let ringRect = CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                    context.stroke(
                        Path(ellipseIn: ringRect),
                        with: .color(rippleColor.opacity(alpha)),
                        lineWidth: 3
                    )
                }
                let dotRect = CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10)
                context.fill(Path(ellipseIn: dotRect), with: .color(.white.opacity(0.95)))
            }
        }

        if let hint = model.hint, let placement = hintPlacement(hint) {
            drawArrow(context: &context, hint: hint, placement: placement)
        }
    }

    private struct HintPlacement {
        let targetRect: CGRect
        let bubbleCenter: CGPoint
        let bubbleSize: CGSize
        let bubbleIsAbove: Bool
    }

    private func hintPlacement(_ hint: OverlayHint) -> HintPlacement? {
        let size = screenFrame.size
        let target = localRect(for: hint.frame)
        guard OverlayGeometry.isVisible(target, screenSize: size) else { return nil }
        let textWidth = CGFloat(hint.label.count) * 13.5 + 34
        let bubbleWidth = min(max(126, textWidth), 280)
        let bubbleHeight: CGFloat = 36
        let horizontalMargin: CGFloat = 14
        let maxX = size.width - bubbleWidth / 2 - horizontalMargin
        let centerX = min(max(target.midX, bubbleWidth / 2 + horizontalMargin), max(bubbleWidth / 2 + horizontalMargin, maxX))
        let gap: CGFloat = 18
        let aboveAvailable = target.minY - bubbleHeight - gap > 8
        let belowAvailable = target.maxY + bubbleHeight + gap < size.height - 8
        let above = aboveAvailable || !belowAvailable
        var centerY: CGFloat
        if above {
            centerY = target.minY - bubbleHeight / 2 - gap
        } else {
            centerY = target.maxY + bubbleHeight / 2 + gap
        }
        centerY = min(max(centerY, bubbleHeight / 2 + 8), max(bubbleHeight / 2 + 8, size.height - bubbleHeight / 2 - 8))
        return HintPlacement(
            targetRect: target,
            bubbleCenter: CGPoint(x: centerX, y: centerY),
            bubbleSize: CGSize(width: bubbleWidth, height: bubbleHeight),
            bubbleIsAbove: above
        )
    }

    private func drawArrow(context: inout GraphicsContext, hint: OverlayHint, placement: HintPlacement) {
        let target = placement.targetRect
        let bubble = placement.bubbleCenter
        let start = CGPoint(
            x: min(max(target.midX, bubble.x - placement.bubbleSize.width / 2 + 14), bubble.x + placement.bubbleSize.width / 2 - 14),
            y: placement.bubbleIsAbove
                ? bubble.y + placement.bubbleSize.height / 2
                : bubble.y - placement.bubbleSize.height / 2
        )
        let end = CGPoint(
            x: target.midX,
            y: placement.bubbleIsAbove ? target.minY : target.maxY
        )
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength: CGFloat = 8
        var arrow = Path()
        arrow.move(to: start)
        arrow.addLine(to: end)
        arrow.move(to: end)
        arrow.addLine(to: CGPoint(
            x: end.x - headLength * cos(angle - .pi / 6),
            y: end.y - headLength * sin(angle - .pi / 6)
        ))
        arrow.move(to: end)
        arrow.addLine(to: CGPoint(
            x: end.x - headLength * cos(angle + .pi / 6),
            y: end.y - headLength * sin(angle + .pi / 6)
        ))
        context.stroke(arrow, with: .color(.black.opacity(0.45)), lineWidth: 4)
        context.stroke(arrow, with: .color(.white.opacity(0.95)), lineWidth: 1.8)
    }

    private func hintBubble(_ hint: OverlayHint, placement: HintPlacement) -> some View {
        Text(hint.label)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(width: placement.bubbleSize.width, height: placement.bubbleSize.height)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.82))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            .position(x: placement.bubbleCenter.x, y: placement.bubbleCenter.y)
    }
}
