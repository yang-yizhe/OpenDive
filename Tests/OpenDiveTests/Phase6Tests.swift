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

    await reporter.test("叠加层状态模型：瞄准框/涟漪/教学气泡可设置并统一清理") {
        let model = OverlayCanvasModel()
        model.aim = OverlayAim(
            frame: CGRect(x: 10, y: 20, width: 80, height: 30),
            label: "按钮",
            duration: 1.0
        )
        model.ripple = OverlayRipple(frame: CGRect(x: 10, y: 20, width: 80, height: 30))
        model.hint = OverlayHint(
            frame: CGRect(x: 10, y: 20, width: 80, height: 30),
            label: "点这里新建",
            persistent: true
        )
        try TestReporter.expect(model.aim != nil && model.ripple != nil && model.hint != nil)
        model.clearAll()
        try TestReporter.expect(model.aim == nil && model.ripple == nil && model.hint == nil)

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
}
