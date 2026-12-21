import Accelerate
import CoreGraphics
import CoreMedia
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

public struct FrameAnalysis: Sendable, Equatable {
    public let mad: Double
    public let changed: Bool
    public let width: Int
    public let height: Int

    public init(mad: Double, changed: Bool, width: Int, height: Int) {
        self.mad = mad
        self.changed = changed
        self.width = width
        self.height = height
    }
}

/// vImage-based downscale/grayscale conversion and pixel mean-absolute-
/// difference. Kept pure so it can be verified without Screen Recording
/// permission.
public enum FrameAnalyzer {
    public static func grayscalePixels(
        from image: CGImage,
        width: Int = 160,
        height: Int = 90
    ) -> [UInt8]? {
        guard width > 0, height > 0 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceGray()
        var format = vImage_CGImageFormat(
            bitsPerComponent: 8,
            bitsPerPixel: 8,
            colorSpace: Unmanaged.passUnretained(colorSpace),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            version: 0,
            decode: nil,
            renderingIntent: .defaultIntent
        )

        var source = vImage_Buffer()
        let initError = vImageBuffer_InitWithCGImage(
            &source,
            &format,
            nil,
            image,
            vImage_Flags(kvImageNoFlags)
        )
        guard initError == kvImageNoError else { return nil }
        defer { free(source.data) }

        let pixelCount = width * height
        let destinationPointer = UnsafeMutableRawPointer.allocate(
            byteCount: pixelCount,
            alignment: 64
        )
        defer { destinationPointer.deallocate() }
        var destination = vImage_Buffer(
            data: destinationPointer,
            height: vImagePixelCount(height),
            width: vImagePixelCount(width),
            rowBytes: width
        )
        let scaleError = vImageScale_Planar8(
            &source,
            &destination,
            nil,
            vImage_Flags(kvImageHighQualityResampling)
        )
        guard scaleError == kvImageNoError else { return nil }

        let pointer = destinationPointer.bindMemory(to: UInt8.self, capacity: pixelCount)
        return Array(UnsafeBufferPointer(start: pointer, count: pixelCount))
    }

    public static func meanAbsoluteDifference(_ lhs: [UInt8], _ rhs: [UInt8]) -> Double {
        guard !lhs.isEmpty, lhs.count == rhs.count else { return 0 }
        let count = vDSP_Length(lhs.count)
        var left = [Float](repeating: 0, count: lhs.count)
        var right = [Float](repeating: 0, count: rhs.count)
        vDSP_vfltu8(lhs, 1, &left, 1, count)
        vDSP_vfltu8(rhs, 1, &right, 1, count)

        var difference = [Float](repeating: 0, count: lhs.count)
        vDSP_vsub(right, 1, left, 1, &difference, 1, count)
        vDSP_vabs(difference, 1, &difference, 1, count)
        var mean: Float = 0
        vDSP_meanv(difference, 1, &mean, count)
        return Double(mean)
    }
}

public struct ScreenCaptureState: Sendable, Equatable {
    public let isMonitoring: Bool
    public let isChanged: Bool
    public let lastMAD: Double
    public let lastSampleAt: Date?
    public let analysisWidth: Int
    public let analysisHeight: Int

    public init(
        isMonitoring: Bool,
        isChanged: Bool,
        lastMAD: Double,
        lastSampleAt: Date?,
        analysisWidth: Int,
        analysisHeight: Int
    ) {
        self.isMonitoring = isMonitoring
        self.isChanged = isChanged
        self.lastMAD = lastMAD
        self.lastSampleAt = lastSampleAt
        self.analysisWidth = analysisWidth
        self.analysisHeight = analysisHeight
    }
}

public struct CapturedWindowImage: @unchecked Sendable {
    public let image: CGImage
    public let windowFrame: CGRect
    public let fromStreamCache: Bool

    public init(image: CGImage, windowFrame: CGRect, fromStreamCache: Bool = false) {
        self.image = image
        self.windowFrame = windowFrame
        self.fromStreamCache = fromStreamCache
    }
}

/// ScreenCaptureKit-backed active-window visual fallback.
///
/// Background analysis captures at 2 FPS; frames are converted to a 160×90
/// grayscale buffer with vImage and compared via MAD. Full-resolution JPEGs are
/// captured only on demand.
public actor ScreenCaptureDiffMonitor {
    public struct Configuration: Sendable {
        public var fps: Double
        public var analysisWidth: Int
        public var analysisHeight: Int
        /// Analysis frames are captured at this long edge first, then vImage
        /// scales them down to 160×90.
        public var analysisLongEdge: Int
        public var changeThreshold: Double
        public var maxScreenshotDimension: Int
        public var jpegQuality: Double

        public init(
            fps: Double = 2,
            analysisWidth: Int = 160,
            analysisHeight: Int = 90,
            analysisLongEdge: Int = 320,
            changeThreshold: Double = 2.0,
            maxScreenshotDimension: Int = 1280,
            jpegQuality: Double = 0.68
        ) {
            self.fps = fps
            self.analysisWidth = analysisWidth
            self.analysisHeight = analysisHeight
            self.analysisLongEdge = analysisLongEdge
            self.changeThreshold = changeThreshold
            self.maxScreenshotDimension = maxScreenshotDimension
            self.jpegQuality = jpegQuality
        }
    }

    private let configuration: Configuration
    private var lastPixels: [UInt8]?
    private var lastMAD: Double = 0
    private var lastChanged = false
    private var lastSampleAt: Date?
    private var monitoringTask: Task<Void, Never>?
    private var monitoring = false

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public func startMonitoring(
        activeAppProvider: @escaping @Sendable () async -> ActiveApplicationInfo?,
        privacyPolicyProvider: @escaping @Sendable () async -> PrivacyPolicy
    ) {
        monitoringTask?.cancel()
        monitoring = true
        let intervalMs = Int(1000.0 / max(configuration.fps, 0.1))
        monitoringTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sampleTick(
                    activeAppProvider: activeAppProvider,
                    privacyPolicyProvider: privacyPolicyProvider
                )
                try? await Task.sleep(for: .milliseconds(intervalMs))
            }
        }
    }

    public func stopMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = nil
        monitoring = false
    }

    public func reset() {
        lastPixels = nil
        lastMAD = 0
        lastChanged = false
        lastSampleAt = nil
    }

    public func state() -> ScreenCaptureState {
        ScreenCaptureState(
            isMonitoring: monitoring,
            isChanged: lastChanged,
            lastMAD: lastMAD,
            lastSampleAt: lastSampleAt,
            analysisWidth: configuration.analysisWidth,
            analysisHeight: configuration.analysisHeight
        )
    }

    /// Takes one immediate analysis sample, respecting privacy and permission.
    public func sampleNow(
        activeApp: ActiveApplicationInfo,
        privacyPolicy: PrivacyPolicy
    ) async -> FrameAnalysis? {
        guard !privacyPolicy.isBlocked(bundleID: activeApp.bundleID, appName: activeApp.name) else {
            return nil
        }
        return await sample(app: activeApp)
    }

    private func sampleTick(
        activeAppProvider: @escaping @Sendable () async -> ActiveApplicationInfo?,
        privacyPolicyProvider: @escaping @Sendable () async -> PrivacyPolicy
    ) async {
        let app = await activeAppProvider()
        let policy = await privacyPolicyProvider()
        guard let app,
              !policy.isBlocked(bundleID: app.bundleID, appName: app.name)
        else {
            return
        }
        _ = await sample(app: app)
    }

    private func sample(app: ActiveApplicationInfo) async -> FrameAnalysis? {
        guard let image = await captureWindowImage(
            pid: app.pid,
            targetLongEdge: configuration.analysisLongEdge
        ) else {
            lastChanged = false
            lastMAD = 0
            lastSampleAt = Date()
            return nil
        }
        guard let pixels = FrameAnalyzer.grayscalePixels(
            from: image,
            width: configuration.analysisWidth,
            height: configuration.analysisHeight
        ) else {
            return nil
        }
        let mad: Double
        if let lastPixels {
            mad = FrameAnalyzer.meanAbsoluteDifference(lastPixels, pixels)
        } else {
            mad = 0
        }
        let changed = lastPixels != nil && mad > configuration.changeThreshold
        lastPixels = pixels
        lastMAD = mad
        lastChanged = changed
        lastSampleAt = Date()
        return FrameAnalysis(
            mad: mad,
            changed: changed,
            width: configuration.analysisWidth,
            height: configuration.analysisHeight
        )
    }

    /// Captures the active application's main window, scales the long edge to
    /// at most 1280 px by default, and returns compressed JPEG data.
    public func captureActiveWindowScreenshot(
        activeApp: ActiveApplicationInfo,
        privacyPolicy: PrivacyPolicy,
        maxDimension: Int? = nil,
        jpegQuality: Double? = nil
    ) async -> Data? {
        guard !privacyPolicy.isBlocked(bundleID: activeApp.bundleID, appName: activeApp.name) else {
            return nil
        }
        guard let image = await captureWindowImage(
            pid: activeApp.pid,
            targetLongEdge: maxDimension ?? configuration.maxScreenshotDimension
        ) else {
            return nil
        }
        return Self.encodeJPEG(image, quality: jpegQuality ?? configuration.jpegQuality)
    }

    /// Captures the same window the AX extractor is looking at (when a
    /// preferred frame is supplied) and returns the unscaled CGImage so the
    /// visual pipeline can run OCR and draw Set-of-Mark boxes.
    public func captureActiveWindowImage(
        activeApp: ActiveApplicationInfo,
        privacyPolicy: PrivacyPolicy,
        preferredFrame: CGRect? = nil,
        maxDimension: Int? = nil
    ) async -> CapturedWindowImage? {
        guard !privacyPolicy.isBlocked(bundleID: activeApp.bundleID, appName: activeApp.name) else {
            return nil
        }
        guard let captured = await captureWindow(
            pid: activeApp.pid,
            targetLongEdge: maxDimension ?? configuration.maxScreenshotDimension,
            preferredFrame: preferredFrame
        ) else {
            return nil
        }
        return CapturedWindowImage(image: captured.image, windowFrame: captured.frame)
    }

    private func captureWindowImage(pid: pid_t, targetLongEdge: Int) async -> CGImage? {
        await captureWindow(pid: pid, targetLongEdge: targetLongEdge, preferredFrame: nil)?.image
    }

    private func captureWindow(
        pid: pid_t,
        targetLongEdge: Int,
        preferredFrame: CGRect?
    ) async -> (image: CGImage, frame: CGRect)? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.current
        } catch {
            return nil
        }
        let candidates = content.windows.filter { window in
            guard let owner = window.owningApplication else { return false }
            return owner.processID == pid
                && window.isOnScreen
                && window.frame.width >= 40
                && window.frame.height >= 40
        }
        guard let window = selectWindow(from: candidates, preferredFrame: preferredFrame) else {
            return nil
        }

        let captureRect = window.frame
        let aspect = max(captureRect.width / max(captureRect.height, 1), 0.01)
        let longEdge = max(16, targetLongEdge)
        let width: Int
        let height: Int
        if aspect >= 1 {
            width = longEdge
            height = max(1, Int(CGFloat(longEdge) / aspect))
        } else {
            height = longEdge
            width = max(1, Int(CGFloat(longEdge) * aspect))
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let streamConfiguration = SCStreamConfiguration()
        streamConfiguration.width = width
        streamConfiguration.height = height
        streamConfiguration.minimumFrameInterval = CMTime(value: 1, timescale: 2)
        streamConfiguration.showsCursor = false
        streamConfiguration.capturesAudio = false
        streamConfiguration.pixelFormat = kCVPixelFormatType_32BGRA
        streamConfiguration.scalesToFit = true

        do {
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: filter,
                configuration: streamConfiguration
            )
            return (image, captureRect)
        } catch {
            return nil
        }
    }

    private func selectWindow(
        from candidates: [SCWindow],
        preferredFrame: CGRect?
    ) -> SCWindow? {
        guard let preferredFrame,
              preferredFrame.width > 0,
              preferredFrame.height > 0
        else {
            return candidates.max { lhs, rhs in
                lhs.frame.width * lhs.frame.height < rhs.frame.width * rhs.frame.height
            }
        }
        // The AX focused window and the captured window should be the same.
        // Match frame geometry first, then fall back to the largest window.
        let best = candidates.min { lhs, rhs in
            frameDistance(lhs.frame, preferredFrame) < frameDistance(rhs.frame, preferredFrame)
        }
        if let best, frameDistance(best.frame, preferredFrame) < 400 {
            return best
        }
        return candidates.max { lhs, rhs in
            lhs.frame.width * lhs.frame.height < rhs.frame.width * rhs.frame.height
        }
    }

    private func frameDistance(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        abs(lhs.minX - rhs.minX) + abs(lhs.minY - rhs.minY)
            + abs(lhs.width - rhs.width) + abs(lhs.height - rhs.height)
    }

    private static func encodeJPEG(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.1, min(quality, 1.0)),
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
