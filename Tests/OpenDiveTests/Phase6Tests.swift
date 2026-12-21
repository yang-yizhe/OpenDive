import CoreGraphics
import Foundation
@testable import OpenDiveKit

@MainActor
func runPhase6Tests(reporter: TestReporter) async {
    await reporter.test("多屏坐标转换：主屏、右侧副屏与上方副屏的 CG→SwiftUI 局部坐标") {
        let primaryHeight: CGFloat = 900

        let primaryLocal = OverlayGeometry.localRect(
            forGlobalRect: CGRect(x: 100, y: 50, width: 120, height: 40),
            screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            primaryHeight: primaryHeight
        )
        try TestReporter.expectEqual(primaryLocal, CGRect(x: 100, y: 50, width: 120, height: 40))

        let rightLocal = OverlayGeometry.localRect(
            forGlobalRect: CGRect(x: 1600, y: 100, width: 240, height: 80),
            screenFrame: CGRect(x: 1440, y: -200, width: 1920, height: 1080),
            primaryHeight: primaryHeight
        )
        try TestReporter.expectEqual(rightLocal, CGRect(x: 160, y: 80, width: 240, height: 80))

        let aboveLocal = OverlayGeometry.localRect(
            forGlobalRect: CGRect(x: 200, y: -1000, width: 100, height: 60),
            screenFrame: CGRect(x: 0, y: 900, width: 1440, height: 1080),
            primaryHeight: primaryHeight
        )
        try TestReporter.expectEqual(aboveLocal, CGRect(x: 200, y: 80, width: 100, height: 60))
    }

    await reporter.test("叠加层可见性裁剪：跨屏目标仅在相交屏幕上绘制") {
        let screen = CGSize(width: 1440, height: 900)
        try TestReporter.expect(OverlayGeometry.isVisible(
            CGRect(x: -20, y: -10, width: 100, height: 100),
            screenSize: screen
        ))
        try TestReporter.expect(OverlayGeometry.isVisible(
            CGRect(x: 1400, y: 880, width: 100, height: 100),
            screenSize: screen
        ))
        try TestReporter.expect(!OverlayGeometry.isVisible(
            CGRect(x: 1500, y: 100, width: 100, height: 100),
            screenSize: screen
        ))
        try TestReporter.expect(!OverlayGeometry.isVisible(CGRect.null, screenSize: screen))
        try TestReporter.expect(!OverlayGeometry.isVisible(
            CGRect(x: 10, y: 10, width: 0, height: 0),
            screenSize: screen
        ))
    }

    await reporter.test("叠加层状态模型：水波纹/手绘墨水/教学气泡可设置并统一清理") {
        let model = OverlayCanvasModel()
        model.ripple = OverlayRipple(frame: CGRect(x: 10, y: 20, width: 80, height: 30))
        model.hint = OverlayHint(
            frame: CGRect(x: 10, y: 20, width: 80, height: 30),
            label: "点这里新建",
            persistent: true
        )
        model.inkStrokes = [
            OverlayInkStroke(
                points: [CGPoint(x: 10, y: 20), CGPoint(x: 90, y: 50)],
                color: .red,
                duration: nil,
                isUserAuthored: true
            ),
        ]
        try TestReporter.expect(model.ripple != nil && model.hint != nil && model.inkStrokes.count == 1)
        model.clearAll()
        try TestReporter.expect(model.ripple == nil && model.hint == nil && model.inkStrokes.isEmpty)

        let store = OverlayHUDStore()
        let request = ConfirmationRequest(message: "确认删除？", source: .safetyGuard)
        store.confirmation = request
        store.hud.pendingConfirmation = request
        try TestReporter.expectEqual(store.confirmation, request)
        try TestReporter.expectEqual(store.hud.pendingConfirmation, request)
    }

    await reporter.test("运行模式的胶囊短标题与顺序") {
        try TestReporter.expectEqual(ExecutionMode.allCases.map(\.compactTitle), ["Dry", "BG", "Drive"])
        try TestReporter.expectEqual(ExecutionMode.allCases.map(\.title), ["Dry-run", "Background", "Drive"])
    }

    await reporter.test("参数化绘图引擎：手绘圆圈、箭头与数字 8 生成平滑轨迹") {
        let circlePoints = OverlayInkEngine.handDrawnCirclePoints(
            around: CGRect(x: 200, y: 200, width: 120, height: 40)
        )
        try TestReporter.expect(circlePoints.count >= 24)

        let arrowSets = OverlayInkEngine.arrowStrokePointSets(
            from: CGPoint(x: 100, y: 100),
            to: CGPoint(x: 300, y: 220)
        )
        try TestReporter.expectEqual(arrowSets.count, 2, "箭头应包含弧线箭身与箭头两笔")

        let eightSets = OverlayInkEngine.shapeStrokePointSets(
            shape: "8",
            center: CGPoint(x: 500, y: 400),
            size: CGSize(width: 120, height: 120)
        )
        try TestReporter.expectEqual(eightSets.count, 1)
        try TestReporter.expect(eightSets[0].count >= 30)
        try TestReporter.expect(!OverlayInkEngine.smoothPath(from: eightSets[0]).isEmpty)
    }
}
