import Foundation
import CoreAudio
import Observation

struct AudioOutputDevice: Identifiable, Equatable, Hashable, Sendable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isDefault: Bool
}

@MainActor
@Observable
final class AudioDeviceManager {
    private(set) var devices: [AudioOutputDevice] = []
    private(set) var selectedDeviceID: AudioDeviceID? = nil // nil means follow System Default

    var onDeviceSelected: ((AudioDeviceID?) -> Void)?

    private var defaultDeviceID: AudioDeviceID?
    /// Choosing a device stops the audio engine from following the system default by itself.
    private var hasPinnedDevice = false
    private var listenerBlock: AudioObjectPropertyListenerBlock?

    init() {
        refreshDevices()
        installHotplugListener()
    }

    deinit {
        // Listener removal handled via stopListening() when app terminates
    }

    func selectDevice(_ deviceID: AudioDeviceID?) {
        selectedDeviceID = deviceID
        if deviceID != nil { hasPinnedDevice = true }
        onDeviceSelected?(deviceID)
    }

    func effectiveDeviceName() -> String {
        if let id = selectedDeviceID, let match = devices.first(where: { $0.id == id }) {
            return match.name
        }
        if let def = devices.first(where: { $0.isDefault }) {
            return "System Default (\(def.name))"
        }
        return "System Default"
    }

    func refreshDevices() {
        let defaultID = Self.systemDefaultOutputDeviceID()
        let allIDs = Self.allAudioDeviceIDs()

        var outputs: [AudioOutputDevice] = []
        for devID in allIDs {
            guard Self.hasOutputStreams(deviceID: devID) else { continue }
            let name = Self.deviceName(deviceID: devID) ?? "Audio Device \(devID)"
            let uid = Self.deviceUID(deviceID: devID) ?? "\(devID)"
            outputs.append(AudioOutputDevice(
                id: devID,
                uid: uid,
                name: name,
                isDefault: devID == defaultID
            ))
        }

        devices = outputs
        // If user selected a device that was unplugged, fall back gracefully to system default
        if let selected = selectedDeviceID, !outputs.contains(where: { $0.id == selected }) {
            selectedDeviceID = nil
            onDeviceSelected?(nil)
        } else if selectedDeviceID == nil, hasPinnedDevice, defaultDeviceID != defaultID {
            onDeviceSelected?(nil)
        }
        defaultDeviceID = defaultID
    }

    private func installHotplugListener() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refreshDevices()
            }
        }
        listenerBlock = block

        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            DispatchQueue.main,
            block
        )

        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultAddr,
            DispatchQueue.main,
            block
        )
    }

    // MARK: - CoreAudio HAL Queries

    nonisolated static func systemDefaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        return deviceID
    }

    nonisolated private static func allAudioDeviceIDs() -> [AudioDeviceID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize
        )
        guard status == noErr, dataSize > 0 else { return [] }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        let getStatus = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &dataSize,
            &ids
        )
        return getStatus == noErr ? ids : []
    }

    nonisolated private static func hasOutputStreams(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        guard status == noErr, dataSize > 0 else { return false }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(dataSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        let getStatus = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawPtr)
        guard getStatus == noErr else { return false }

        let bufferList = UnsafeMutableAudioBufferListPointer(rawPtr.assumingMemoryBound(to: AudioBufferList.self))
        var channels: UInt32 = 0
        for buffer in bufferList {
            channels += buffer.mNumberChannels
        }
        return channels > 0
    }

    nonisolated private static func deviceName(deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfName: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfName)
        guard status == noErr, let str = cfName?.takeRetainedValue() else { return nil }
        return str as String
    }

    nonisolated private static func deviceUID(deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUID: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfUID)
        guard status == noErr, let str = cfUID?.takeRetainedValue() else { return nil }
        return str as String
    }
}
