import AudioToolbox
import CoreAudio
import Foundation

enum SystemAudioError: LocalizedError {
    case noOutputDevice
    case unsupported
    case osStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .noOutputDevice: return "没有可用的输出设备"
        case .unsupported: return "当前输出设备不支持此音量控制"
        case .osStatus(let status): return "音量控制失败（OSStatus \(status)）"
        }
    }
}

/// Uses CoreAudio directly instead of GUI keys so the local fast path can
/// adjust system volume in milliseconds without creating a model request.
struct SystemAudioController {
    static func adjust(_ operation: VolumeOperation) throws {
        let deviceID = try defaultOutputDevice()
        switch operation {
        case .up:
            try changeVolume(deviceID: deviceID, delta: 0.1)
        case .down:
            try changeVolume(deviceID: deviceID, delta: -0.1)
        case .mute:
            try setMute(deviceID: deviceID, muted: true)
        case .unmute:
            try setMute(deviceID: deviceID, muted: false)
        }
    }

    private static func defaultOutputDevice() throws -> AudioDeviceID {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
        )
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != 0 else { throw SystemAudioError.noOutputDevice }
        return deviceID
    }

    private static let candidateElements: [AudioObjectPropertyElement] = [
        AudioObjectPropertyElement(kAudioObjectPropertyElementMain),
        1,
        2,
    ]

    private static func volumeAddress(_ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
    }

    private static func muteAddress(_ element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: element
        )
    }

    private static func changeVolume(deviceID: AudioDeviceID, delta: Float) throws {
        // Prefer the master element; it applies to every output channel.
        var masterAddress = volumeAddress(candidateElements[0])
        if AudioObjectHasProperty(deviceID, &masterAddress) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(deviceID, &masterAddress, &settable) == noErr,
               settable.boolValue
            {
                var current: Float = 0
                var size = UInt32(MemoryLayout<Float>.size)
                if AudioObjectGetPropertyData(deviceID, &masterAddress, 0, nil, &size, &current) == noErr {
                    var target = min(1.0, max(0.0, current + delta))
                    if AudioObjectSetPropertyData(deviceID, &masterAddress, 0, nil, size, &target) == noErr {
                        return
                    }
                }
            }
        }
        // Some devices expose per-channel volume without master volume.
        var setAnyChannel = false
        for element in candidateElements.dropFirst() {
            var address = volumeAddress(element)
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            var settable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr,
                  settable.boolValue
            else { continue }
            var current: Float = 0
            var size = UInt32(MemoryLayout<Float>.size)
            if AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &current) == noErr {
                var target = min(1.0, max(0.0, current + delta))
                if AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &target) == noErr {
                    setAnyChannel = true
                }
            }
        }
        guard setAnyChannel else { throw SystemAudioError.unsupported }
    }

    private static func setMute(deviceID: AudioDeviceID, muted: Bool) throws {
        for element in candidateElements {
            var address = muteAddress(element)
            guard AudioObjectHasProperty(deviceID, &address) else { continue }
            var settable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr,
                  settable.boolValue
            else { continue }
            var target: UInt32 = muted ? 1 : 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &target) == noErr
            else { continue }
            if element == candidateElements[0] { return }
        }
        throw SystemAudioError.unsupported
    }
}
