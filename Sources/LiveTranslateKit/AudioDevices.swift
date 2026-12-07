import CoreAudio
import Foundation
import Observation

/// An audio device of this Mac's, as Core Audio lists it.
public struct AudioDevice: Identifiable, Hashable, Sendable {
    /// Core Audio's id: changes when the device is plugged in again.
    public let objectID: AudioDeviceID
    /// Stays the same across replugging and restarts: what settings store.
    public let uid: String
    public let name: String
    public let inputChannels: Int
    public let outputChannels: Int

    public var id: String { uid }
    public var isInput: Bool { inputChannels > 0 }
    public var isOutput: Bool { outputChannels > 0 }
}

/// The Mac's audio devices, kept current as they come and go and as the
/// defaults change.
@MainActor @Observable
public final class AudioDeviceList {
    public private(set) var devices: [AudioDevice] = []
    public private(set) var defaultInput: String?
    public private(set) var defaultOutput: String?

    public var inputs: [AudioDevice] { devices.filter(\.isInput) }
    public var outputs: [AudioDevice] { devices.filter(\.isOutput) }

    @ObservationIgnored private var listening = false

    public init() { refresh() }

    public func refresh() {
        devices = Self.all()
        defaultInput = Self.defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
            .flatMap { id in devices.first { $0.objectID == id }?.uid }
        defaultOutput = Self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
            .flatMap { id in devices.first { $0.objectID == id }?.uid }
    }

    /// Follows Core Audio's own notifications from now on.
    public func watch() {
        guard !listening else { return }
        listening = true
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice,
                         kAudioHardwarePropertyDefaultOutputDevice] {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    // MARK: Core Audio

    nonisolated static func all() -> [AudioDevice] {
        var address = address(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            guard let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName) else { return nil }
            let device = AudioDevice(objectID: id, uid: uid, name: name,
                                     inputChannels: channels(id, kAudioObjectPropertyScopeInput),
                                     outputChannels: channels(id, kAudioObjectPropertyScopeOutput))
            return device.isInput || device.isOutput ? device : nil
        }
    }

    nonisolated private static func address(_ selector: AudioObjectPropertySelector,
                                            scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    nonisolated private static func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID? {
        var address = address(selector)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return status == noErr && id != 0 ? id : nil
    }

    nonisolated private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    nonisolated private static func channels(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var address = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        let buffers = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
