import Accelerate
import CoreAudio
import Foundation

/// What the audio thread works from. It only ever reads and writes these numbers: no locks, no memory allocated.
struct Mix {
    var target: Float = 1             // the gain being asked for
    var now: Float = 1                // the gain in use, gliding to the target so a drag doesn't crackle
    var glide: Float = 0.002
    var left = 0, right = 1           // which of the device's channels are its stereo pair
    var metering = false
    var heard: Float = 0, sent: Float = 0 // loudest sample in and out, while metering (--env FENNEC_LOG=1)
}

/// One app's sound on its way through Fennec: a tap takes it from the app (macOS stops playing it directly), and it's
/// played again at the app's own volume on the device it was given.
///
/// The tap belongs to this process, so if Fennec quits or crashes macOS removes it and the app plays as normal.
final class Route {
    static let prefix = "earth.nick.fennec.route."

    let device: Device
    private(set) var processes: [AudioObjectID]
    private(set) var running = false
    var stale = false // made before the Mac slept: to be replaced, but not dropped until it has been
    private var tap = AudioObjectID(0), aggregate = AudioObjectID(0)
    private var proc: AudioDeviceIOProcID?
    private let description: CATapDescription
    private let mix = UnsafeMutablePointer<Mix>.allocate(capacity: 1)

    struct Failure: Error { let step: String, status: OSStatus }

    init(name: String, processes: [AudioObjectID], device: Device, gain: Float) throws {
        self.device = device
        self.processes = processes
        mix.initialize(to: Mix(target: gain, now: gain))
        description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "Fennec: \(name)"
        description.isPrivate = true
        // Always muted, not only while Fennec is reading, so an app turned down never starts with a burst at full volume.
        description.muteBehavior = .muted
        do {
            try check("tap", AudioHardwareCreateProcessTap(description, &tap))
            let parts: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Fennec: \(name)",
                kAudioAggregateDeviceUIDKey: Self.prefix + UUID().uuidString,
                kAudioAggregateDeviceMainSubDeviceKey: device.id,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: device.id]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
            ]
            try check("device", AudioHardwareCreateAggregateDevice(parts as CFDictionary, &aggregate))
            let pair = HAL.list(device.object, kAudioDevicePropertyPreferredChannelsForStereo, scope: kAudioObjectPropertyScopeOutput, UInt32(0))
            let count = HAL.channels(device.object, kAudioObjectPropertyScopeOutput)
            if pair.count == 2, pair.allSatisfy({ $0 >= 1 && Int($0) <= count }) { mix.pointee.left = Int(pair[0]) - 1; mix.pointee.right = Int(pair[1]) - 1 }
            if count == 1 { mix.pointee.left = 0; mix.pointee.right = 0 }
            // About 10 ms to most of the way there, whatever the sample rate.
            if device.rate > 0 { mix.pointee.glide = Float(1 - exp(-1 / (0.01 * device.rate))) }
            let mix = mix
            try check("callback", AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate, nil) { _, input, _, output, _ in
                Route.render(mix, input, output)
            })
            ignoreMicrophones()
        } catch {
            tearDown()
            throw error
        }
    }

    deinit { tearDown(); mix.deinitialize(count: 1); mix.deallocate() }

    private func check(_ step: String, _ status: OSStatus) throws { if status != noErr { throw Failure(step: step, status: status) } }

    var gain: Float {
        get { mix.pointee.target }
        set { mix.pointee.target = newValue }
    }
    var metering: Bool {
        get { mix.pointee.metering }
        set { mix.pointee.metering = newValue }
    }
    /// The loudest samples since last asked.
    func peaks() -> (heard: Float, sent: Float) {
        defer { mix.pointee.heard = 0; mix.pointee.sent = 0 }
        return (mix.pointee.heard, mix.pointee.sent)
    }

    /// Follows the app as its helper processes come and go. False if macOS wouldn't, so the route has to be made again.
    func follow(_ now: [AudioObjectID]) -> Bool {
        guard now != processes else { return true }
        description.processes = now
        var a = HAL.address(kAudioTapPropertyDescription), d = Unmanaged.passUnretained(description)
        guard AudioObjectSetPropertyData(tap, &a, 0, nil, UInt32(MemoryLayout.size(ofValue: d)), &d) == noErr else { return false }
        processes = now
        return true
    }

    func start() throws {
        guard !running, let proc else { return }
        try check("start", AudioDeviceStart(aggregate, proc))
        running = true
    }
    /// Lets the speakers rest while the app is quiet. The tap stays, so the app stays at its volume when it starts again.
    func stop() {
        guard running, let proc else { return }
        AudioDeviceStop(aggregate, proc)
        running = false
    }

    private func tearDown() {
        if let proc {
            AudioDeviceStop(aggregate, proc)
            AudioDeviceDestroyIOProcID(aggregate, proc)
        }
        proc = nil
        if aggregate != 0 { AudioHardwareDestroyAggregateDevice(aggregate); aggregate = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }

    /// Some devices (USB headsets) have a microphone too. Only the last input, the tap, is wanted: the rest stay off.
    private func ignoreMicrophones() {
        guard let proc else { return }
        let count = HAL.list(aggregate, kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput, AudioObjectID(0)).count
        guard count > 1 else { return }
        // AudioHardwareIOProcStreamUsage: the callback, how many streams, then an on/off number for each.
        let flags = MemoryLayout<UnsafeRawPointer>.size + MemoryLayout<UInt32>.size, size = flags + count * MemoryLayout<UInt32>.size
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 8)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(proc, to: UnsafeRawPointer.self), as: UnsafeRawPointer.self)
        raw.storeBytes(of: UInt32(count), toByteOffset: 8, as: UInt32.self)
        for i in 0..<count { raw.storeBytes(of: i == count - 1 ? 1 : 0, toByteOffset: flags + i * 4, as: UInt32.self) }
        var a = HAL.address(kAudioDevicePropertyIOProcStreamUsage, kAudioObjectPropertyScopeInput)
        AudioObjectSetPropertyData(aggregate, &a, 0, nil, UInt32(size), raw)
    }

    /// Runs on the audio thread for every few milliseconds of sound.
    static func render(_ mix: UnsafeMutablePointer<Mix>, _ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>) {
        let outs = UnsafeMutableAudioBufferListPointer(output)
        for b in outs { if let d = b.mData { memset(d, 0, Int(b.mDataByteSize)) } }
        let ins = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let source = ins.last, let from = source.mData?.assumingMemoryBound(to: Float.self), source.mNumberChannels > 0 else { return }
        let width = Int(source.mNumberChannels), frames = Int(source.mDataByteSize) / 4 / width

        // Where a channel of the device lives: devices give their channels together in one buffer or spread over several.
        func place(_ channel: Int) -> (UnsafeMutablePointer<Float>, Int, Int)? {
            var first = 0
            for b in outs {
                let n = Int(b.mNumberChannels)
                if channel < first + n, let d = b.mData?.assumingMemoryBound(to: Float.self) { return (d + (channel - first), n, Int(b.mDataByteSize) / 4 / n) }
                first += n
            }
            return nil
        }
        let mono = mix.pointee.left == mix.pointee.right
        guard let l = place(mix.pointee.left), let r = place(mix.pointee.right) else { return }
        let target = mix.pointee.target, glide = mix.pointee.glide
        let count = min(frames, l.2, r.2), second = width > 1 ? from + 1 : from
        var g = mix.pointee.now
        if mix.pointee.metering {
            var peak: Float = 0
            vDSP_maxmgv(from, 1, &peak, vDSP_Length(frames * width))
            mix.pointee.heard = max(mix.pointee.heard, peak); mix.pointee.sent = max(mix.pointee.sent, peak * max(g, target))
        }
        // Nearly always the volume isn't moving, and the whole block can be done at once.
        if g == target {
            if g == 0 { return } // silence is already there
            let n = vDSP_Length(count)
            if mono {
                var half = g / 2
                vDSP_vasm(from, width, second, width, &half, l.0, l.1, n)
            } else if width == 2, l.1 == 2, r.1 == 2, r.0 == l.0 + 1 {
                vDSP_vsmul(from, 1, &g, l.0, 1, n * 2)
            } else {
                vDSP_vsmul(from, width, &g, l.0, l.1, n)
                vDSP_vsmul(second, width, &g, r.0, r.1, n)
            }
            return
        }
        for i in 0..<count {
            g += (target - g) * glide
            let a = from[i * width], b = second[i * width]
            if mono { l.0[i * l.1] = (a + b) / 2 * g } else { l.0[i * l.1] = a * g; r.0[i * r.1] = b * g }
        }
        mix.pointee.now = abs(target - g) < 0.00001 ? target : g
    }
}
