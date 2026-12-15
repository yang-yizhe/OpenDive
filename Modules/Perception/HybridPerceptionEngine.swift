import CoreGraphics
import CryptoKit
import Foundation

public enum ScreenshotTriggerReason: String, Sendable, Equatable {
    case modelRequest = "model_request"
    case visualContext = "visual_context"
    case sparseAXTree = "sparse_ax_tree"
    case noChangeFallback = "no_change_fallback"
}

public enum ScreenshotTriggerPolicy {
    /// The three explicit visual-fallback conditions from the specification.
    public static func reason(
        for request: PerceptionRequest,
        nodeCount: Int,
        hasSecureInput: Bool = false,
        isVisualContext: Bool = false
    ) -> ScreenshotTriggerReason? {
        guard !hasSecureInput else { return nil }
        if request.forceScreenshot {
            return .modelRequest
        }
        if isVisualContext {
            return .visualContext
        }
        if nodeCount < 5 {
            return .sparseAXTree
        }
        if request.consecutiveNoChange >= 2 {
            return .noChangeFallback
        }
        return nil
    }
}

/// Combines AX tree diffing with privacy-aware, on-demand window screenshots.
public actor HybridPerceptionEngine: PerceptionProtocol {
    private let extractor: any AXTreeExtracting
    private let diffEngine: AXDiffEngine
    private let screenMonitor: ScreenCaptureDiffMonitor
    private let privacyPolicyProvider: @Sendable () async -> PrivacyPolicy
    private let frontmostAppProvider: @Sendable () async -> ActiveApplicationInfo?

    public init(
        extractor: any AXTreeExtracting,
        diffEngine: AXDiffEngine = AXDiffEngine(),
        screenMonitor: ScreenCaptureDiffMonitor = ScreenCaptureDiffMonitor(),
        privacyPolicyProvider: @escaping @Sendable () async -> PrivacyPolicy = {
            PrivacyPolicy(bundleIDs: PrivacyDefaults.bundleIDs)
        },
        frontmostAppProvider: @escaping @Sendable () async -> ActiveApplicationInfo? = {
            await MainActor.run { ActiveApplicationInfo.currentFrontmost() }
        }
    ) {
        self.extractor = extractor
        self.diffEngine = diffEngine
        self.screenMonitor = screenMonitor
        self.privacyPolicyProvider = privacyPolicyProvider
        self.frontmostAppProvider = frontmostAppProvider
    }

    public func capture(_ request: PerceptionRequest) async throws -> PerceptionPayload {
        try Task.checkCancellation()

        let policy = await privacyPolicyProvider()
        guard let app = await frontmostAppProvider() else {
            await diffEngine.reset()
            await screenMonitor.reset()
            return .blocked(.noFocusedWindow)
        }

        // Privacy gate is before any AX read and before any screenshot.
        if policy.isBlocked(bundleID: app.bundleID, appName: app.name) {
            await diffEngine.reset()
            await screenMonitor.reset()
            return .blocked(.privacyBlocked)
        }

        let extraction = await extractor.extract(activeApp: app, privacyPolicy: policy)
        guard extraction.status == .ok else {
            if extraction.status == .privacyBlocked {
                await diffEngine.reset()
                await screenMonitor.reset()
            }
            return PerceptionPayload(
                status: extraction.status,
                appName: extraction.appName,
                bundleID: extraction.bundleID,
                windowTitle: extraction.windowTitle,
                viewportSize: extraction.viewportSize,
                diffText: "[Perception: \(extraction.status.rawValue)]",
                nodeMap: [:],
                nodeCount: 0,
                screenshotJPEG: nil,
                screenshotReason: nil,
                privacyBlocked: extraction.status == .privacyBlocked,
                capturedAt: Date(),
                isFullSnapshot: false
            )
        }

        let diff = await diffEngine.process(
            nodes: extraction.nodes,
            appName: extraction.appName,
            bundleID: extraction.bundleID,
            windowTitle: extraction.windowTitle,
            windowFrame: extraction.windowFrame,
            viewportSize: extraction.viewportSize,
            forceFull: request.bypassDiff
        )

        let visualContext = Self.isVisualContext(extraction)
        var screenshot: Data?
        var screenshotReason: String?
        var visualFingerprint: String?
        var mergedNodeMap = diff.nodeMap
        if let reason = ScreenshotTriggerPolicy.reason(
            for: request,
            nodeCount: diff.nodeMap.count,
            hasSecureInput: extraction.hasFocusedSecureInput,
            isVisualContext: visualContext
        ),
            let captured = await screenMonitor.captureActiveWindowImage(
                activeApp: app,
                privacyPolicy: policy,
                preferredFrame: extraction.windowFrame
            )
        {
            let ocrTargets = VisionOCRService.recognize(
                image: captured.image,
                windowFrame: captured.windowFrame
            )
            mergedNodeMap = Self.mergeOCRTargets(
                axNodes: diff.nodeMap,
                ocr: ocrTargets,
                windowFrame: captured.windowFrame
            )
            let targets = mergedNodeMap.values
                .filter { $0.isInteractable || $0.role == "OCR" }
                .sorted { $0.id < $1.id }
            if let marked = SetOfMarkRenderer.render(
                image: captured.image,
                windowFrame: captured.windowFrame,
                targets: targets
            ) {
                screenshot = marked
                screenshotReason = reason.rawValue
                visualFingerprint = Self.fingerprint(marked)
            }
        }

        return PerceptionPayload(
            status: .ok,
            appName: extraction.appName,
            bundleID: extraction.bundleID,
            windowTitle: extraction.windowTitle,
            viewportSize: extraction.viewportSize,
            windowFrame: extraction.windowFrame,
            diffText: diff.formattedText,
            nodeMap: mergedNodeMap,
            nodeCount: mergedNodeMap.count,
            screenshotJPEG: screenshot,
            screenshotReason: screenshotReason,
            privacyBlocked: false,
            capturedAt: Date(),
            isFullSnapshot: diff.isFirstSnapshot,
            isVisualContext: visualContext,
            visualFingerprint: visualFingerprint
        )
    }

    /// Computes whether the page is mostly canvas/video/game (sparse or
    /// low-coverage AX). Such contexts get a fresh screenshot every step.
    static func isVisualContext(_ extraction: AXExtractionResult) -> Bool {
        let window = extraction.windowFrame
        guard window.width > 0, window.height > 0 else { return true }
        let interactive = extraction.nodes.filter {
            $0.isInteractable && $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.intersects(window)
        }
        if interactive.count < 5 { return true }
        let windowArea = window.width * window.height
        var covered: CGFloat = 0
        for node in interactive {
            let clipped = node.frame.intersection(window)
            guard !clipped.isNull else { continue }
            covered += clipped.width * clipped.height
        }
        return covered / windowArea < 0.22
    }

    private static func mergeOCRTargets(
        axNodes: [Int: AXElementSnapshot],
        ocr: [OCRTextTarget],
        windowFrame: CGRect
    ) -> [Int: AXElementSnapshot] {
        guard !ocr.isEmpty else { return axNodes }
        var result = axNodes
        let axTargets = axNodes.values.filter { $0.isInteractable && $0.role != "OCR" }
        var nextID = (axNodes.keys.max() ?? 0) + 1
        for target in ocr {
            let center = CGPoint(x: target.frame.midX, y: target.frame.midY)
            if axTargets.contains(where: { $0.frame.contains(center) }) {
                continue
            }
            let clip = target.frame.intersection(windowFrame)
            guard clip.width >= 3, clip.height >= 3 else { continue }
            let node = AXElementSnapshot(
                id: nextID,
                role: "OCR",
                title: target.text,
                value: "",
                identifier: "",
                frame: clip,
                isInteractable: true,
                isSecure: false,
                isEnabled: true,
                element: nil
            )
            result[nextID] = node
            nextID += 1
        }
        return result
    }

    private static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public func reset() async {
        await diffEngine.reset()
        await screenMonitor.reset()
    }

    public func captureScreenshot() async -> Data? {
        let policy = await privacyPolicyProvider()
        guard let app = await frontmostAppProvider(),
              !policy.isBlocked(bundleID: app.bundleID, appName: app.name)
        else {
            return nil
        }
        return await screenMonitor.captureActiveWindowScreenshot(
            activeApp: app,
            privacyPolicy: policy
        )
    }

    public func startBackgroundMonitoring() async {
        await screenMonitor.startMonitoring(
            activeAppProvider: frontmostAppProvider,
            privacyPolicyProvider: privacyPolicyProvider
        )
    }

    public func stopBackgroundMonitoring() async {
        await screenMonitor.stopMonitoring()
    }

    public func currentScreenState() async -> ScreenCaptureState? {
        await screenMonitor.state()
    }
}
