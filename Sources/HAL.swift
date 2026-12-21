import CoreAudio
import Foundation

/// Short ways to read and watch Core Audio's properties.
enum HAL {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    /// A plain number (or a struct of them).
    static func value<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ start: T) -> T? {
        var a = address(selector, scope), size = UInt32(MemoryLayout<T>.size), v = start
        return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : nil
    }
    static func list<T: BitwiseCopyable>(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ empty: T) -> [T] {
        var a = address(selector, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var all = [T](repeating: empty, count: Int(size) / MemoryLayout<T>.stride)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &all) == noErr else { return [] }
        return Array(all.prefix(Int(size) / MemoryLayout<T>.stride)) // it can shrink between the two calls
    }
    static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var a = address(selector), size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size), v: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr else { return nil }
        return v?.takeRetainedValue() as String?
    }
    static func channels(_ id: AudioObjectID, _ scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        return UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self)).reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}

/// Something you can hear an app through.
struct Device: Equatable, Identifiable {
    let object: AudioObjectID
    let id: String            // Core Audio's UID, which stays the same when it's unplugged and plugged back in
    let name: String
    let transport: UInt32
    let rate: Double

    var symbol: String {
        let n = name.lowercased()
        if n.contains("airpods") { return "airpods" }
        if n.contains("headphone") || n.contains("headset") { return "headphones" }
        switch transport {
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "display"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        default: return "hifispeaker"
        }
    }

    static func all() -> [Device] {
        HAL.list(HAL.system, kAudioHardwarePropertyDevices, AudioObjectID(0)).compactMap { id in
            guard HAL.channels(id, kAudioObjectPropertyScopeOutput) > 0,
                  HAL.value(id, kAudioDevicePropertyIsHidden, UInt32(0)) ?? 0 == 0,
                  let uid = HAL.string(id, kAudioDevicePropertyDeviceUID), !uid.hasPrefix(Route.prefix), !uid.hasPrefix("CADefaultDeviceAggregate")
            else { return nil }
            return Device(object: id, id: uid, name: HAL.string(id, kAudioObjectPropertyName) ?? "Unnamed",
                          transport: HAL.value(id, kAudioDevicePropertyTransportType, UInt32(0)) ?? 0,
                          rate: HAL.value(id, kAudioDevicePropertyNominalSampleRate, Double(0)) ?? 0)
        }
    }
    static func defaultUID(_ which: AudioObjectPropertySelector = kAudioHardwarePropertyDefaultOutputDevice) -> String? {
        HAL.value(HAL.system, which, AudioObjectID(0)).flatMap { HAL.string($0, kAudioDevicePropertyDeviceUID) }
    }
}
