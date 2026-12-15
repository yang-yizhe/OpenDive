import CoreGraphics
import Foundation
@testable import OpenDiveKit

private final class MockAXExtractor: AXTreeExtracting, @unchecked Sendable {
    private let lock = NSLock()
    private var invocationCount = 0
    let result: AXExtractionResult

    init(result: AXExtractionResult) {
        self.result = result
    }

    var calls: Int {
        lock.lock()
        defer { lock.unlock() }
        return invocationCount
    }

    func extract(activeApp: ActiveApplicationInfo, privacyPolicy: PrivacyPolicy) async -> AXExtractionResult {
        lock.withLock {
            invocationCount += 1
        }
        return result
    }
}

private func snapshot(
    _ role: String,
    _ title: String,
    _ frame: CGRect,
    value: String = "",
    secure: Bool = false
) -> AXElementSnapshot {
    AXElementSnapshot(
        id: 0,
        role: role,
        title: title,
        value: value,
        frame: frame,
        isSecure: secure,
        isEnabled: true,
        element: nil
    )
}

private func processDiff(
    _ engine: AXDiffEngine,
    nodes: [AXElementSnapshot],
    appName: String = "Finder",
    bundleID: String = "com.apple.finder"
) async -> AXDiffPayload {
    await engine.process(
        nodes: nodes,
        appName: appName,
        bundleID: bundleID,
        windowTitle: "Test Window",
        windowFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        viewportSize: CGSize(width: 1440, height: 900)
    )
}

private func makeTestImage(
    width: Int,
    height: Int,
    pixel: (_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8)
) -> CGImage? {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let offset = (y * width + x) * 4
            let (r, g, b) = pixel(x, y)
            bytes[offset] = r
            bytes[offset + 1] = g
            bytes[offset + 2] = b
            bytes[offset + 3] = 255
        }
    }
    let data = Data(bytes)
    guard let provider = CGDataProvider(data: data as CFData) else { return nil }
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )
}

@MainActor
func runPhase3Tests(reporter: TestReporter) async {
    await reporter.test("AX Diff：首次快照全量 ADDED、ID 单调且稳定") {
        let engine = AXDiffEngine()
        let nodes = [
            snapshot("Button", "保存", CGRect(x: 100, y: 200, width: 80, height: 30)),
            snapshot("TextField", "搜索", CGRect(x: 220, y: 200, width: 240, height: 30), value: "OpenDive"),
        ]
        let first = await processDiff(engine, nodes: nodes)
        try TestReporter.expect(first.isFirstSnapshot)
        try TestReporter.expectEqual(first.activeNodeCount, 2)
        try TestReporter.expectEqual(first.entries.count, 2)
        try TestReporter.expect(first.entries.allSatisfy { $0.kind == .added })
        let firstIDs = Set(first.nodeMap.keys)
        try TestReporter.expectEqual(firstIDs, [1, 2])
        try TestReporter.expect(first.formattedText.contains("ADDED #"))
        try TestReporter.expect(first.formattedText.contains("[Button] \"保存\" (100, 200, 80x30)"))
        try TestReporter.expect(first.formattedText.contains("[TextField] \"OpenDive\" (220, 200, 240x30)"))

        let second = await processDiff(engine, nodes: nodes)
        try TestReporter.expect(!second.isFirstSnapshot)
        try TestReporter.expect(second.entries.isEmpty)
        try TestReporter.expectEqual(Set(second.nodeMap.keys), firstIDs)
        try TestReporter.expect(second.formattedText.contains("no interactive changes"))
    }

    await reporter.test("AX Diff：修改保留旧 ID，移除与新增分别标记") {
        let engine = AXDiffEngine()
        let save = snapshot("Button", "保存", CGRect(x: 100, y: 200, width: 80, height: 30))
        let cancel = snapshot("Button", "取消", CGRect(x: 200, y: 200, width: 80, height: 30))
        let first = await processDiff(engine, nodes: [save, cancel])
        let saveID = first.nodeMap.values.first { $0.title == "保存" }?.id
        let cancelID = first.nodeMap.values.first { $0.title == "取消" }?.id
        try TestReporter.require(saveID != nil)
        try TestReporter.require(cancelID != nil)

        let modifiedSave = snapshot("Button", "另存为", CGRect(x: 100, y: 200, width: 80, height: 30))
        let help = snapshot("Button", "帮助", CGRect(x: 400, y: 200, width: 80, height: 30))
        let second = await processDiff(engine, nodes: [modifiedSave, help])

        let modified = second.entries.filter { $0.kind == .modified }
        let removed = second.entries.filter { $0.kind == .removed }
        let added = second.entries.filter { $0.kind == .added }
        try TestReporter.expectEqual(modified.count, 1)
        try TestReporter.expectEqual(modified.first?.snapshot.id, saveID)
        try TestReporter.expectEqual(modified.first?.snapshot.title, "另存为")
        try TestReporter.expectEqual(removed.count, 1)
        try TestReporter.expectEqual(removed.first?.snapshot.id, cancelID)
        try TestReporter.expectEqual(added.count, 1)
        try TestReporter.expect((added.first?.snapshot.id ?? 0) > (saveID ?? 0))
        try TestReporter.expect(second.formattedText.contains("MODIFIED #"))
        try TestReporter.expect(second.formattedText.contains("REMOVED #"))
        try TestReporter.expect(second.formattedText.contains("ADDED #"))
    }

    await reporter.test("AX Diff：纯统一纵向滚动位移被去噪，不产生 MODIFIED") {
        let engine = AXDiffEngine()
        let firstNodes = [
            snapshot("Link", "文档", CGRect(x: 100, y: 100, width: 200, height: 24)),
            snapshot("Link", "定价", CGRect(x: 100, y: 300, width: 200, height: 24)),
            snapshot("Button", "登录", CGRect(x: 1100, y: 100, width: 90, height: 32)),
        ]
        let first = await processDiff(engine, nodes: firstNodes)
        let shifted = firstNodes.map { node -> AXElementSnapshot in
            AXElementSnapshot(
                id: 0,
                role: node.role,
                title: node.title,
                value: node.value,
                frame: node.frame.offsetBy(dx: 0, dy: -60),
                element: nil
            )
        }
        let second = await processDiff(engine, nodes: shifted)
        try TestReporter.expect(second.didSuppressScrollShift)
        try TestReporter.expect(second.entries.isEmpty)
        try TestReporter.expectEqual(Set(second.nodeMap.keys), Set(first.nodeMap.keys))
        try TestReporter.expect(second.formattedText.contains("uniform vertical shift"))
    }

    await reporter.test("AX Diff：非统一坐标变化或语义变更不会被误当作滚动噪声") {
        let engine = AXDiffEngine()
        let firstNodes = [
            snapshot("Button", "A", CGRect(x: 100, y: 100, width: 80, height: 30)),
            snapshot("Button", "B", CGRect(x: 100, y: 300, width: 80, height: 30)),
        ]
        _ = await processDiff(engine, nodes: firstNodes)
        let uneven = [
            snapshot("Button", "A", CGRect(x: 100, y: 150, width: 80, height: 30)),
            snapshot("Button", "B", CGRect(x: 100, y: 375, width: 80, height: 30)),
        ]
        let result = await processDiff(engine, nodes: uneven)
        try TestReporter.expect(!result.didSuppressScrollShift)
        try TestReporter.expectEqual(result.entries.filter { $0.kind == .modified }.count, 2)
    }

    await reporter.test("AX Diff：切换应用时重置为全量快照，不混入旧应用节点") {
        let engine = AXDiffEngine()
        let nodes = [snapshot("Button", "OK", CGRect(x: 10, y: 10, width: 80, height: 30))]
        _ = await processDiff(engine, nodes: nodes, appName: "Finder", bundleID: "com.apple.finder")
        let second = await processDiff(engine, nodes: nodes, appName: "Safari", bundleID: "com.apple.Safari")
        try TestReporter.expect(second.isFirstSnapshot)
        try TestReporter.expectEqual(second.entries.count, 1)
        try TestReporter.expectEqual(second.entries.first?.kind, .added)
        try TestReporter.expect(second.entries.allSatisfy { $0.kind != .removed })
    }

    await reporter.test("隐私黑名单在感知引擎与 AX 提取器入口即阻断，不调用 AX、不输出数据") {
        let blockedApp = ActiveApplicationInfo(
            pid: 1,
            bundleID: "com.1password.1password",
            name: "1Password"
        )
        let extractor = MockAXExtractor(result: AXExtractionResult(
            status: .ok,
            appName: "1Password",
            bundleID: blockedApp.bundleID ?? "",
            windowTitle: "Vault",
            windowFrame: CGRect(x: 0, y: 0, width: 900, height: 600),
            viewportSize: CGSize(width: 900, height: 600),
            nodes: [snapshot("TextField", "secret", CGRect(x: 10, y: 10, width: 100, height: 30), value: "hunter2")]
        ))
        let engine = HybridPerceptionEngine(
            extractor: extractor,
            privacyPolicyProvider: {
                PrivacyPolicy(bundleIDs: PrivacyDefaults.bundleIDs)
            },
            frontmostAppProvider: { blockedApp }
        )
        let payload = try await engine.capture(PerceptionRequest(forceScreenshot: true))
        try TestReporter.expectEqual(payload.status, .privacyBlocked)
        try TestReporter.expect(payload.privacyBlocked)
        try TestReporter.expectEqual(payload.nodeCount, 0)
        try TestReporter.expect(payload.diffText.contains("privacy_blocked"))
        try TestReporter.expect(payload.screenshotJPEG == nil)
        try TestReporter.expectEqual(extractor.calls, 0)

        let directExtractor = AXTreeExtractor()
        let direct = await directExtractor.extract(
            activeApp: ActiveApplicationInfo(
                pid: 2,
                bundleID: "com.bitwarden.desktop",
                name: "Bitwarden"
            ),
            privacyPolicy: PrivacyPolicy(bundleIDs: PrivacyDefaults.bundleIDs)
        )
        try TestReporter.expectEqual(direct.status, .privacyBlocked)
        try TestReporter.expect(direct.nodes.isEmpty)
    }

    await reporter.test("混合感知：隐私门放行后返回 AX Diff 文本，无变化时输出简洁提示") {
        let app = ActiveApplicationInfo(pid: 42, bundleID: "com.google.Chrome", name: "Google Chrome")
        let nodes = (0..<6).map { index in
            snapshot(
                "Button",
                "按钮 \(index)",
                CGRect(x: 100 + index * 90, y: 200, width: 80, height: 30)
            )
        }
        let extractor = MockAXExtractor(result: AXExtractionResult(
            status: .ok,
            appName: "Google Chrome",
            bundleID: "com.google.Chrome",
            windowTitle: "OpenDive",
            windowFrame: CGRect(x: 0, y: 0, width: 1440, height: 900),
            viewportSize: CGSize(width: 1440, height: 900),
            nodes: nodes
        ))
        let engine = HybridPerceptionEngine(
            extractor: extractor,
            privacyPolicyProvider: { PrivacyPolicy(bundleIDs: PrivacyDefaults.bundleIDs) },
            frontmostAppProvider: { app }
        )
        let first = try await engine.capture(PerceptionRequest())
        try TestReporter.expectEqual(first.status, .ok)
        try TestReporter.expectEqual(first.nodeCount, 6)
        try TestReporter.expect(first.isFullSnapshot)
        try TestReporter.expect(first.diffText.contains("ADDED #"))
        try TestReporter.expect(first.diffText.contains("[App: Google Chrome | Window: OpenDive"))
        try TestReporter.expect(first.screenshotJPEG == nil)
        try TestReporter.expectEqual(extractor.calls, 1)

        let second = try await engine.capture(PerceptionRequest())
        try TestReporter.expect(second.diffText.contains("no interactive changes"))
        try TestReporter.expect(second.screenshotJPEG == nil)
    }

    await reporter.test("截图触发三条件与安全输入屏蔽规则") {
        try TestReporter.expectEqual(
            ScreenshotTriggerPolicy.reason(for: PerceptionRequest(forceScreenshot: true), nodeCount: 20),
            .modelRequest
        )
        try TestReporter.expectEqual(
            ScreenshotTriggerPolicy.reason(for: PerceptionRequest(), nodeCount: 4),
            .sparseAXTree
        )
        try TestReporter.expectEqual(
            ScreenshotTriggerPolicy.reason(
                for: PerceptionRequest(consecutiveNoChange: 2),
                nodeCount: 20
            ),
            .noChangeFallback
        )
        try TestReporter.expect(
            ScreenshotTriggerPolicy.reason(
                for: PerceptionRequest(consecutiveNoChange: 1),
                nodeCount: 20
            ) == nil
        )
        try TestReporter.expect(
            ScreenshotTriggerPolicy.reason(
                for: PerceptionRequest(forceScreenshot: true),
                nodeCount: 20,
                hasSecureInput: true
            ) == nil
        )
        try TestReporter.expectEqual(
            ScreenshotTriggerPolicy.reason(
                for: PerceptionRequest(),
                nodeCount: 40,
                isVisualContext: true
            ),
            .visualContext
        )
    }

    await reporter.test("Set-of-Mark 渲染器可在截图上绘制带编号的标记") {
        let width = 240
        let height = 120
        let context = try TestReporter.require(
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        context.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try TestReporter.require(context.makeImage())
        let target = AXElementSnapshot(
            id: 42,
            role: "Button",
            title: "保存",
            frame: CGRect(x: 30, y: 20, width: 70, height: 28)
        )
        let data = SetOfMarkRenderer.render(
            image: image,
            windowFrame: CGRect(x: 0, y: 0, width: width, height: height),
            targets: [target]
        )
        let rendered = try TestReporter.require(data, "Set-of-Mark 渲染失败")
        try TestReporter.expect(rendered.count > 100)
        // JPEG SOI marker.
        try TestReporter.expect(rendered.starts(with: [0xFF, 0xD8]))
    }

    await reporter.test("vImage 灰度缩放与 MAD 计算") {
        guard let white = makeTestImage(width: 160, height: 90, pixel: { _, _ in (255, 255, 255) }),
              let black = makeTestImage(width: 160, height: 90, pixel: { _, _ in (0, 0, 0) }),
              let half = makeTestImage(width: 320, height: 180, pixel: { x, _ in
                  x < 160 ? (0, 0, 0) : (255, 255, 255)
              })
        else {
            throw TestFailure(message: "无法创建测试 CGImage", file: #filePath, line: #line)
        }
        let whitePixels = try TestReporter.require(
            FrameAnalyzer.grayscalePixels(from: white, width: 160, height: 90),
            "white grayscale failed"
        )
        let blackPixels = try TestReporter.require(
            FrameAnalyzer.grayscalePixels(from: black, width: 160, height: 90),
            "black grayscale failed"
        )
        let halfPixels = try TestReporter.require(
            FrameAnalyzer.grayscalePixels(from: half, width: 160, height: 90),
            "half grayscale failed"
        )
        try TestReporter.expectEqual(whitePixels.count, 160 * 90)
        try TestReporter.expect(whitePixels.allSatisfy { $0 >= 250 })
        try TestReporter.expect(blackPixels.allSatisfy { $0 <= 5 })
        try TestReporter.expect((whitePixels.first ?? 0) >= 250)
        try TestReporter.expect((halfPixels.first ?? 255) <= 5, "左侧应为黑色")
        try TestReporter.expect((halfPixels.last ?? 0) >= 250, "右侧应为白色")

        let identical = FrameAnalyzer.meanAbsoluteDifference(whitePixels, whitePixels)
        try TestReporter.expectNear(identical, 0)
        let full = FrameAnalyzer.meanAbsoluteDifference(whitePixels, blackPixels)
        try TestReporter.expectNear(full, 255, tolerance: 1.0)
        let halfMAD = FrameAnalyzer.meanAbsoluteDifference(
            [0, 255, 100],
            [0, 0, 100]
        )
        try TestReporter.expectNear(halfMAD, 85.0)
    }
}
