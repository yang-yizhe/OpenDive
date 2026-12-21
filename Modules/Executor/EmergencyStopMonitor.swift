import CoreGraphics
import Foundation

public enum EmergencyMonitorError: Error, LocalizedError, Equatable, Sendable {
    case eventTapUnavailable

    public var errorDescription: String? {
        switch self {
        case .eventTapUnavailable:
            return "无法创建全局事件监听（请授予辅助功能权限）。"
        }
    }
}

/// Two Esc key presses within `interval` seconds trigger an emergency stop.
public struct DoubleEscapeDetector: Sendable {
    public let interval: CFTimeInterval
    private var lastTime: CFTimeInterval?

    public init(interval: CFTimeInterval = 0.4) {
        self.interval = interval
    }

    /// Returns true when the new press completes a double-Esc chord.
    public mutating func register(at time: CFTimeInterval) -> Bool {
        if let lastTime {
            let elapsed = time - lastTime
            if elapsed >= 0, elapsed < interval {
                self.lastTime = nil
                return true
            }
        }
        lastTime = time
        return false
    }

    public mutating func reset() {
        lastTime = nil
    }
}

/// Distinguishes physical mouse movement from OpenDive's marked synthetic
/// events and accumulates physical travel until it exceeds `threshold`.
public struct HumanMovementTracker: Sendable {
    public let threshold: CGFloat
    public private(set) var lastPoint: CGPoint?
    public private(set) var accumulatedDistance: CGFloat = 0

    public init(threshold: CGFloat = 30) {
        self.threshold = threshold
    }

    public mutating func ingest(point: CGPoint, isSynthetic: Bool, armed: Bool) -> Bool {
        // Our own synthetic cursor movements update the reference point so a
        // later physical movement is measured from where the AI left the cursor.
        if isSynthetic {
            lastPoint = point
            accumulatedDistance = 0
            return false
        }
        guard armed, let lastPoint else {
            lastPoint = point
            accumulatedDistance = 0
            return false
        }
        let distance = hypot(point.x - lastPoint.x, point.y - lastPoint.y)
        self.lastPoint = point
        accumulatedDistance += distance
        if accumulatedDistance > threshold {
            accumulatedDistance = 0
            return true
        }
        return false
    }

    public mutating func reset() {
        lastPoint = nil
        accumulatedDistance = 0
    }
}

/// Global CGEventTap on a dedicated high-priority thread.
///
/// - double Esc (< 400 ms) → `.emergencyStop` + forced modifier key-ups
/// - physical mouse travel > 30 px in Drive mode → `.humanTakeover`
public final class EmergencyStopMonitor: EmergencyMonitorProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var subscribers: [UUID: AsyncStream<EmergencySignal>.Continuation] = [:]
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var monitorRunLoop: CFRunLoop?
    private var running = false
    private var mode: ExecutionMode = .drive
    private var isAnnotating = false
    private var escapeDetector = DoubleEscapeDetector(interval: 0.4)
    private var movementTracker = HumanMovementTracker(threshold: 30)

    public init() {}

    deinit {
        stopSync()
    }

    public func events() -> AsyncStream<EmergencySignal> {
        AsyncStream { continuation in
            let id = UUID()
            lock.lock()
            subscribers[id] = continuation
            lock.unlock()
            continuation.onTermination = { [weak self] _ in
                self?.removeSubscriber(id)
            }
        }
    }

    public func start() async throws {
        try startSync()
    }

    public func stop() async {
        stopSync()
    }

    public func setMode(_ mode: ExecutionMode) async {
        setModeSync(mode)
    }

    public func setAnnotating(_ annotating: Bool) async {
        setAnnotatingSync(annotating)
    }

    private func setModeSync(_ mode: ExecutionMode) {
        lock.lock()
        self.mode = mode
        movementTracker.reset()
        lock.unlock()
    }

    private func setAnnotatingSync(_ annotating: Bool) {
        lock.lock()
        self.isAnnotating = annotating
        movementTracker.reset()
        lock.unlock()
    }

    private func startSync() throws {
        lock.lock()
        if running {
            lock.unlock()
            return
        }
        lock.unlock()

        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.mouseMoved.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: openDiveEventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            throw EmergencyMonitorError.eventTapUnavailable
        }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            throw EmergencyMonitorError.eventTapUnavailable
        }

        lock.lock()
        eventTap = tap
        runLoopSource = source
        running = true
        lock.unlock()

        let thread = Thread { [weak self] in
            self?.runEventTapLoop()
        }
        thread.name = "OpenDive.EmergencyStopMonitor"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func stopSync() {
        lock.lock()
        guard running else {
            lock.unlock()
            return
        }
        running = false
        let tap = eventTap
        let runLoop = monitorRunLoop
        eventTap = nil
        runLoopSource = nil
        monitorRunLoop = nil
        lock.unlock()

        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop {
            CFRunLoopStop(runLoop)
            CFRunLoopWakeUp(runLoop)
        }
    }

    private func runEventTapLoop() {
        lock.lock()
        guard let source = runLoopSource, let tap = eventTap else {
            lock.unlock()
            return
        }
        let runLoop = CFRunLoopGetCurrent()
        monitorRunLoop = runLoop
        lock.unlock()

        CFRunLoopAddSource(runLoop, source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        CFRunLoopRun()
        CFRunLoopRemoveSource(runLoop, source, .commonModes)

        lock.lock()
        monitorRunLoop = nil
        lock.unlock()
    }

    fileprivate func handleTapEvent(
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        let passThrough = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = eventTap
            lock.unlock()
            if let tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return passThrough
        }

        if type == .keyDown {
            let keyCode = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
            guard keyCode == SyntheticInput.escapeKeyCode else {
                return passThrough
            }
            if event.getIntegerValueField(.eventSourceUserData) == SyntheticEventMarker.magic {
                return passThrough
            }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
                return passThrough
            }
            let now = CFAbsoluteTimeGetCurrent()
            var fire = false
            lock.lock()
            if running {
                fire = escapeDetector.register(at: now)
            }
            lock.unlock()
            if fire {
                SyntheticInput.releaseAllModifiers()
                broadcast(.emergencyStop)
            }
            return passThrough
        }

        if type == .mouseMoved {
            let isSynthetic = event.getIntegerValueField(.eventSourceUserData) == SyntheticEventMarker.magic
            let point = event.location
            var fire = false
            lock.lock()
            if running {
                fire = movementTracker.ingest(
                    point: point,
                    isSynthetic: isSynthetic,
                    armed: mode == .drive && !isAnnotating
                )
            }
            lock.unlock()
            if fire {
                SyntheticInput.releaseAllModifiers()
                broadcast(.humanTakeover)
            }
            return passThrough
        }

        return passThrough
    }

    private func broadcast(_ signal: EmergencySignal) {
        lock.lock()
        let continuations = Array(subscribers.values)
        lock.unlock()
        for continuation in continuations {
            continuation.yield(signal)
        }
    }

    private func removeSubscriber(_ id: UUID) {
        lock.lock()
        subscribers.removeValue(forKey: id)
        lock.unlock()
    }
}

private func openDiveEventTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else {
        return Unmanaged.passUnretained(event)
    }
    let monitor = Unmanaged<EmergencyStopMonitor>.fromOpaque(refcon).takeUnretainedValue()
    return monitor.handleTapEvent(type: type, event: event)
}
