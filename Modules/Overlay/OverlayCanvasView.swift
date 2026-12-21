import SwiftUI

struct OverlayCanvasView: View {
    @ObservedObject var model: OverlayCanvasModel
    let screenFrame: CGRect
    let primaryHeight: CGFloat
    let displayID: UInt32
    let isPrimaryDisplay: Bool
    let onExitAnnotation: () -> Void

    private var shouldShowToolbarHere: Bool {
        if model.toolbarDisplayID != 0 {
            return model.toolbarDisplayID == displayID
        }
        return isPrimaryDisplay
    }

    private var hasTimedInk: Bool {
        model.inkStrokes.contains { $0.duration != nil }
    }

    private var needsAnimation: Bool {
        model.ripple != nil || hasTimedInk
    }

    private var hasStaticContent: Bool {
        model.hint != nil
            || !model.inkStrokes.isEmpty
            || model.activeUserStroke != nil
            || model.isAnnotating
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if needsAnimation {
                TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { timeline in
                    canvasStack(now: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else if hasStaticContent {
                canvasStack(now: Date().timeIntervalSinceReferenceDate)
            } else {
                Color.clear
            }

            if model.isAnnotating {
                // Transparent hit-capture layer for smooth freehand mouse drawing.
                Color.black.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .onChanged { value in
                                let rawGlobal = OverlayGeometry.globalPoint(
                                    forLocalPoint: value.location,
                                    screenFrame: screenFrame,
                                    primaryHeight: primaryHeight
                                )
                                if var current = model.activeUserStroke {
                                    if let last = current.points.last {
                                        if hypot(rawGlobal.x - last.x, rawGlobal.y - last.y) < 1.5 {
                                            return
                                        }
                                        // Exponential moving-average smoothing eliminates mouse jitter.
                                        let alpha: CGFloat = 0.62
                                        let smoothed = CGPoint(
                                            x: last.x + (rawGlobal.x - last.x) * alpha,
                                            y: last.y + (rawGlobal.y - last.y) * alpha
                                        )
                                        current.points.append(smoothed)
                                    } else {
                                        current.points.append(rawGlobal)
                                    }
                                    model.activeUserStroke = current
                                } else {
                                    model.activeUserStroke = OverlayInkStroke(
                                        points: [rawGlobal],
                                        color: model.activeInkColor,
                                        lineWidth: model.activeInkStyle.defaultWidth,
                                        style: model.activeInkStyle,
                                        duration: nil,
                                        isUserAuthored: true
                                    )
                                }
                            }
                            .onEnded { _ in
                                if let finished = model.activeUserStroke, !finished.points.isEmpty {
                                    model.inkStrokes.append(finished)
                                }
                                model.activeUserStroke = nil
                            }
                    )

                if shouldShowToolbarHere {
                    VStack {
                        Spacer()
                        annotationToolbar
                            .padding(.bottom, 34)
                            .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                    }
                    .frame(width: screenFrame.width, height: screenFrame.height)
                    .animation(.spring(response: 0.24, dampingFraction: 0.85), value: model.toolbarDisplayID)
                }
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
        .allowsHitTesting(model.isAnnotating)
        .background(Color.clear)
    }

    private func canvasStack(now: TimeInterval) -> some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, size in
                draw(context: &context, size: size, now: now)
            }
            .allowsHitTesting(false)

            // Floating labels attached to ink strokes.
            ForEach(labeledStrokes(at: now)) { stroke in
                if let label = stroke.label,
                   let anchor = inkLabelPoint(for: stroke)
                {
                    inkLabelPill(label)
                        .position(anchor)
                        .allowsHitTesting(false)
                }
            }

            if let hint = model.hint, let placement = hintPlacement(hint) {
                hintBubble(hint, placement: placement)
                    .allowsHitTesting(false)
            }
        }
    }

    private var annotationToolbar: some View {
        HStack(spacing: 10) {
            // Pen / Highlighter switch
            HStack(spacing: 4) {
                toolbarIconButton(
                    systemName: "pencil.tip",
                    active: model.activeInkStyle == .pen,
                    help: "画笔"
                ) {
                    model.activeInkStyle = .pen
                }
                toolbarIconButton(
                    systemName: "highlighter",
                    active: model.activeInkStyle == .highlighter,
                    help: "荧光笔"
                ) {
                    model.activeInkStyle = .highlighter
                }
            }

            Divider()
                .frame(height: 16)
                .overlay(Color.white.opacity(0.22))

            // Curated Apple color swatches
            HStack(spacing: 7) {
                ForEach([OverlayInkColor.red, .orange, .yellow, .green, .blue, .white], id: \.self) { color in
                    let selected = model.activeInkColor == color
                    Button {
                        model.activeInkColor = color
                    } label: {
                        Circle()
                            .fill(color.swiftUIColor)
                            .frame(width: 15, height: 15)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white, lineWidth: selected ? 2.2 : 0.7)
                                    .opacity(selected ? 1 : 0.45)
                            )
                            .scaleEffect(selected ? 1.15 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .help(color.chineseName)
                }
            }

            Divider()
                .frame(height: 16)
                .overlay(Color.white.opacity(0.22))

            toolbarIconButton(
                systemName: "arrow.uturn.backward",
                active: false,
                help: "撤销上一笔"
            ) {
                model.undoLastUserStroke()
            }

            toolbarIconButton(
                systemName: "trash",
                active: false,
                help: "清空笔迹"
            ) {
                model.clearInk(userOnly: false)
            }

            Button {
                onExitAnnotation()
            } label: {
                Text("完成")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.white))
            }
            .buttonStyle(.plain)
            .help("退出批注模式（Esc 退出并清屏，直接说话自动圈哪打哪）")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(Color(white: 0.08).opacity(0.88))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.40), radius: 16, y: 6)
    }

    private func toolbarIconButton(
        systemName: String,
        active: Bool,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(active ? Color.black : Color.white.opacity(0.88))
                .frame(width: 26, height: 26)
                .background(
                    Circle().fill(active ? Color.white : Color.white.opacity(0.10))
                )
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func localRect(for globalRect: CGRect) -> CGRect {
        OverlayGeometry.localRect(
            forGlobalRect: globalRect,
            screenFrame: screenFrame,
            primaryHeight: primaryHeight
        )
    }

    private func localPoint(for globalPoint: CGPoint) -> CGPoint {
        OverlayGeometry.localPoint(
            forGlobalPoint: globalPoint,
            screenFrame: screenFrame,
            primaryHeight: primaryHeight
        )
    }

    private func strokeAlpha(_ stroke: OverlayInkStroke, now: TimeInterval) -> Double {
        guard let duration = stroke.duration else { return 1.0 }
        let elapsed = max(0, now - stroke.createdAt.timeIntervalSinceReferenceDate)
        if elapsed >= duration { return 0 }
        let fadeWindow = min(0.8, duration * 0.25)
        if elapsed <= duration - fadeWindow { return 1.0 }
        let remaining = max(0, duration - elapsed)
        return remaining / max(fadeWindow, 0.05)
    }

    private func labeledStrokes(at now: TimeInterval) -> [OverlayInkStroke] {
        model.inkStrokes.filter { stroke in
            guard let label = stroke.label, !label.isEmpty else { return false }
            return strokeAlpha(stroke, now: now) > 0.05
        }
    }

    private func inkLabelPoint(for stroke: OverlayInkStroke) -> CGPoint? {
        let globalAnchor: CGPoint
        if let explicit = stroke.labelAnchor {
            globalAnchor = explicit
        } else {
            let bounds = stroke.boundingRect
            guard !bounds.isNull else { return nil }
            globalAnchor = CGPoint(x: bounds.midX, y: max(22, bounds.minY - 18))
        }
        let local = localPoint(for: globalAnchor)
        let padded = CGRect(origin: .zero, size: screenFrame.size)
        guard padded.contains(local) else { return nil }
        return CGPoint(
            x: min(max(local.x, 60), max(60, screenFrame.width - 60)),
            y: min(max(local.y, 24), max(24, screenFrame.height - 24))
        )
    }

    private func inkLabelPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.80))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
    }

    private func draw(context: inout GraphicsContext, size: CGSize, now: TimeInterval) {
        // 1. Ink strokes (AI temporary annotations + user freehand ink).
        for stroke in model.inkStrokes {
            let alpha = strokeAlpha(stroke, now: now)
            guard alpha > 0.01 else { continue }
            drawInkStroke(stroke, alpha: alpha, now: now, in: &context, size: size)
        }
        if let active = model.activeUserStroke {
            drawInkStroke(active, alpha: 1.0, now: now, in: &context, size: size)
        }

        // 3. Apple-style brief expanding click ripple (0.38s, crisp & unobtrusive).
        if let ripple = model.ripple {
            let rect = localRect(for: ripple.frame)
            if OverlayGeometry.isVisible(rect, screenSize: size) {
                let elapsed = max(0, now - ripple.createdAt.timeIntervalSinceReferenceDate)
                let progress = min(max(elapsed / max(ripple.duration, 0.08), 0), 1)
                if progress < 1 {
                    let eased = 1.0 - pow(1.0 - progress, 3.0)
                    let center = CGPoint(x: rect.midX, y: rect.midY)
                    // Keep the ripple compact and refined even on wide buttons.
                    let startRadius: CGFloat = 7
                    let expandDistance: CGFloat = 28
                    let radius = startRadius + CGFloat(eased) * expandDistance
                    let ringRect = CGRect(
                        x: center.x - radius,
                        y: center.y - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                    let outerAlpha = (1.0 - eased) * 0.88
                    let strokeWidth = max(0.8, 2.4 * (1.0 - eased * 0.65))

                    // Soft translucent glass halo fill inside the ring.
                    context.fill(
                        Path(ellipseIn: ringRect),
                        with: .color(Color(red: 0.42, green: 0.82, blue: 1.0).opacity((1.0 - eased) * 0.14))
                    )
                    // Subtle outer glow.
                    context.stroke(
                        Path(ellipseIn: ringRect),
                        with: .color(Color(red: 0.36, green: 0.80, blue: 1.0).opacity(outerAlpha * 0.35)),
                        lineWidth: strokeWidth + 3.2
                    )
                    // Crisp Apple-white main ring.
                    context.stroke(
                        Path(ellipseIn: ringRect),
                        with: .color(Color.white.opacity(outerAlpha)),
                        lineWidth: strokeWidth
                    )
                    // Brief center tap dot that fades out in the first half.
                    if progress < 0.5 {
                        let dotProgress = progress / 0.5
                        let dotRadius = max(1.0, 3.6 * (1.0 - dotProgress * 0.55))
                        let dotRect = CGRect(
                            x: center.x - dotRadius,
                            y: center.y - dotRadius,
                            width: dotRadius * 2,
                            height: dotRadius * 2
                        )
                        context.fill(
                            Path(ellipseIn: dotRect),
                            with: .color(.white.opacity((1.0 - dotProgress) * 0.92))
                        )
                    }
                }
            }
        }

        // 4. Teaching hint arrow.
        if let hint = model.hint, let placement = hintPlacement(hint) {
            drawArrow(context: &context, hint: hint, placement: placement)
        }
    }

    private func drawInkStroke(
        _ stroke: OverlayInkStroke,
        alpha: Double,
        now: TimeInterval,
        in context: inout GraphicsContext,
        size: CGSize
    ) {
        guard !stroke.points.isEmpty else { return }
        let localBounds = localRect(for: stroke.boundingRect.insetBy(dx: -24, dy: -24))
        guard OverlayGeometry.isVisible(localBounds, screenSize: size) else { return }

        let localPoints = stroke.points.map { localPoint(for: $0) }
        let fullPath = OverlayInkEngine.smoothPath(from: localPoints)

        // Progressive cubic ease-out write-on animation (0.26s) for AI strokes
        // so circles, arrows, and shapes glide onto screen like Apple Pencil.
        let path: Path
        if !stroke.isUserAuthored, stroke.points.count >= 2 {
            let elapsed = max(0, now - stroke.createdAt.timeIntervalSinceReferenceDate)
            let t = min(max(elapsed / 0.26, 0.02), 1.0)
            let eased = 1.0 - pow(1.0 - t, 3.0)
            path = eased < 0.999 ? fullPath.trimmedPath(from: 0, to: CGFloat(eased)) : fullPath
        } else {
            path = fullPath
        }

        let baseOpacity = alpha * stroke.style.opacityMultiplier
        let strokeStyle = StrokeStyle(
            lineWidth: stroke.lineWidth,
            lineCap: .round,
            lineJoin: .round
        )

        if stroke.style == .pen {
            // Soft colored ambient glow + subtle dark contrast halo for crisp legibility.
            let glowStyle = StrokeStyle(
                lineWidth: stroke.lineWidth + 5.2,
                lineCap: .round,
                lineJoin: .round
            )
            context.stroke(
                path,
                with: .color(stroke.color.swiftUIColor.opacity(0.18 * alpha)),
                style: glowStyle
            )
            let shadowStyle = StrokeStyle(
                lineWidth: stroke.lineWidth + 2.0,
                lineCap: .round,
                lineJoin: .round
            )
            context.stroke(path, with: .color(.black.opacity(0.22 * alpha)), style: shadowStyle)
        }
        context.stroke(
            path,
            with: .color(stroke.color.swiftUIColor.opacity(baseOpacity)),
            style: strokeStyle
        )
        if stroke.style == .pen {
            // Subtle inner specular core gives strokes a refined Apple Markup sheen.
            let coreStyle = StrokeStyle(
                lineWidth: max(1.0, stroke.lineWidth * 0.30),
                lineCap: .round,
                lineJoin: .round
            )
            context.stroke(path, with: .color(.white.opacity(0.24 * alpha)), style: coreStyle)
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
