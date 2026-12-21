import AppKit
import CoreAudio

// Fennec's checks, built with the app's own code (./test.sh). They cover what would hurt if it went wrong: an update
// that isn't really Fennec replacing the app, sound coming out wrong, and settings being lost. They make no sound.
// usage: fennec-test <work folder> [published Fennec.zip]

var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "  ok   " : "  FAIL ", what); if !ok { failures += 1 } }
func section(_ title: String) { print("\n\(title)") }

let work = URL(fileURLWithPath: CommandLine.arguments[1])
let published = CommandLine.arguments.count > 2 ? URL(fileURLWithPath: CommandLine.arguments[2]) : nil
let fm = FileManager.default
try? fm.removeItem(at: work)
try! fm.createDirectory(at: work, withIntermediateDirectories: true)

@discardableResult
func run(_ path: String, _ args: [String], in folder: URL? = nil) -> Int32 {
    let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    if let folder { p.currentDirectoryURL = folder }
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try! p.run(); p.waitUntilExit(); return p.terminationStatus
}
func rejects(_ app: URL, _ current: String, as expected: Updater.Problem) -> Bool {
    do { try Updater.verify(app, newerThan: current); return false } catch let e as Updater.Problem { return "\(e)" == "\(expected)" } catch { return false }
}

// MARK: Versions

section("Versions: only a newer version counts as an update")
check(Updater.newer("1.0.1", than: "1.0.0"), "1.0.1 is newer than 1.0.0")
check(Updater.newer("1.10.0", than: "1.9.9"), "1.10.0 is newer than 1.9.9 (numbers, not text)")
check(Updater.newer("2", than: "1.9.9"), "2 is newer than 1.9.9")
check(!Updater.newer("1.0.0", than: "1.0.0"), "the same version isn't newer")
check(!Updater.newer("1.0", than: "1.0.0"), "1.0 and 1.0.0 are the same")
check(!Updater.newer("0.9.9", than: "1.0.0"), "an older version isn't newer (no rolling back)")
check(!Updater.newer("1.0.0-evil", than: "1.0.0"), "junk after a number doesn't make it newer")

// MARK: The download

section("The download: looked inside before anything is unpacked")
func zip(_ name: String, _ build: (URL) -> Void, args: [String] = ["-r", "-q"]) -> URL {
    let folder = work.appendingPathComponent("zip-\(name)")
    try! fm.createDirectory(at: folder, withIntermediateDirectories: true)
    build(folder)
    let out = work.appendingPathComponent("\(name).zip")
    run("/usr/bin/zip", args + [out.path] + (try! fm.contentsOfDirectory(atPath: folder.path)), in: folder)
    return out
}
func app(_ folder: URL, _ name: String = "Fennec.app") {
    let contents = folder.appendingPathComponent("\(name)/Contents/MacOS")
    try! fm.createDirectory(at: contents, withIntermediateDirectories: true)
    try! Data("hello".utf8).write(to: contents.appendingPathComponent("Fennec"))
}
check(Updater.safeArchive(zip("good") { app($0) }), "a plain Fennec.app is accepted")
check(!Updater.safeArchive(zip("other") { app($0, "Other.app") }), "anything not called Fennec.app is refused")
check(!Updater.safeArchive(zip("extra") { app($0); try! Data().write(to: $0.appendingPathComponent("extra.txt")) }), "a second thing beside the app is refused")
check(!Updater.safeArchive(zip("link", { f in
    app(f); try! fm.createSymbolicLink(atPath: f.appendingPathComponent("Fennec.app/Contents/escape").path, withDestinationPath: "/etc")
}, args: ["-r", "-q", "-y"])), "a link inside is refused (it could point anywhere)")
// a name that climbs out of the folder it's unpacked into, written by hand since zip won't make one
let climb = work.appendingPathComponent("climb.zip")
run("/usr/bin/python3", ["-I", "-c", "import zipfile,sys; z=zipfile.ZipFile(sys.argv[1],'w'); z.writestr('Fennec.app/Contents/MacOS/Fennec','x'); z.writestr('Fennec.app/../../evil','x'); z.close()", climb.path])
check(!Updater.safeArchive(climb), "a name with .. in it is refused")
let notZip = work.appendingPathComponent("not.zip"); try! Data("not a zip".utf8).write(to: notZip)
check(!Updater.safeArchive(notZip), "something that isn't a zip is refused")

// MARK: The signature

section("The signature: only Fennec, signed by its developer and notarized, can replace it")
check(rejects(URL(fileURLWithPath: "/System/Applications/Calculator.app"), "0", as: .notOurs), "an app signed by someone else (Apple's Calculator) is refused")
let unsigned = work.appendingPathComponent("unsigned/Fennec.app"); app(work.appendingPathComponent("unsigned"))
check(rejects(unsigned, "0", as: .notOurs), "an unsigned app is refused")
let adhoc = work.appendingPathComponent("adhoc/Fennec.app")
try! fm.createDirectory(at: adhoc.deletingLastPathComponent(), withIntermediateDirectories: true)
try! fm.copyItem(at: URL(fileURLWithPath: "build/Fennec.app"), to: adhoc)
run("/usr/bin/codesign", ["--force", "--sign", "-", adhoc.path])
check(rejects(adhoc, "0", as: .notOurs), "Fennec signed by anyone but its developer (a local build) is refused")
let link = work.appendingPathComponent("link.app"); try! fm.createSymbolicLink(at: link, withDestinationURL: adhoc)
check(rejects(link, "0", as: .notOurs), "a link to an app is refused (it could be swapped after the check)")

if let published, fm.fileExists(atPath: published.path) {
    // the real thing: the newest published release, signed and notarized
    let out = work.appendingPathComponent("published")
    run("/usr/bin/ditto", ["-x", "-k", published.path, out.path])
    let real = out.appendingPathComponent("Fennec.app")
    let version = (NSDictionary(contentsOf: real.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String) ?? "?"
    check(Updater.safeArchive(published), "the published Fennec.zip passes the look inside")
    check((try? Updater.verify(real, newerThan: "0.0.1")) != nil, "the published Fennec \(version) is accepted as an update to an older copy")
    check(rejects(real, version, as: .notNewer), "the same version isn't installed over itself")
    check(rejects(real, "99.0.0", as: .notNewer), "an older release can't replace a newer copy (no rolling back)")
    // change one file inside: the signature no longer holds
    let tampered = work.appendingPathComponent("tampered/Fennec.app")
    try! fm.createDirectory(at: tampered.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! fm.copyItem(at: real, to: tampered)
    let icon = tampered.appendingPathComponent("Contents/Resources/Fennec.icns")
    var bytes = try! Data(contentsOf: icon); bytes[bytes.count / 2] ^= 0xFF; try! bytes.write(to: icon)
    check(rejects(tampered, "0.0.1", as: .notOurs), "a published Fennec with one byte changed is refused")
} else {
    print("  skip  the published Fennec.zip wasn't downloaded (no network?), so the checks against a real release didn't run")
}

// MARK: Sound

/// Runs one block through. `inputs` and `outputs` are channel counts per buffer; the tap (last input) holds left 0.5, right -0.25.
func mixed(inputs: [Int], outputs: [Int], mix: UnsafeMutablePointer<Mix>, frames: Int = 512) -> [[Float]] {
    func buffers(_ channels: [Int], fill: Float) -> UnsafeMutableAudioBufferListPointer {
        let l = AudioBufferList.allocate(maximumBuffers: channels.count)
        for (i, n) in channels.enumerated() {
            let d = UnsafeMutablePointer<Float>.allocate(capacity: n * frames); d.initialize(repeating: fill, count: n * frames)
            l[i] = AudioBuffer(mNumberChannels: UInt32(n), mDataByteSize: UInt32(n * frames * 4), mData: d)
        }
        return l
    }
    let i = buffers(inputs, fill: 0.9), o = buffers(outputs, fill: 7) // 7: rubbish that must be cleared
    let tap = i.last!.mData!.assumingMemoryBound(to: Float.self)
    for f in 0..<frames { tap[f * 2] = 0.5; tap[f * 2 + 1] = -0.25 }
    Route.render(mix, i.unsafePointer, o.unsafeMutablePointer)
    return o.map { b in Array(UnsafeBufferPointer(start: b.mData!.assumingMemoryBound(to: Float.self), count: Int(b.mDataByteSize) / 4)) }
}
func mix(_ gain: Float, from: Float? = nil, left: Int = 0, right: Int = 1) -> UnsafeMutablePointer<Mix> {
    let m = UnsafeMutablePointer<Mix>.allocate(capacity: 1)
    m.initialize(to: Mix(target: gain, now: from ?? gain, left: left, right: right)); return m
}
func near(_ a: Float, _ b: Float) -> Bool { abs(a - b) < 0.0001 }

section("Mixing: every way a device lays out its channels")
var out = mixed(inputs: [2], outputs: [2], mix: mix(1))
check(near(out[0][0], 0.5) && near(out[0][1], -0.25) && near(out[0][1022], 0.5), "full volume is unchanged")
out = mixed(inputs: [2], outputs: [2], mix: mix(0.25))
check(near(out[0][0], 0.125) && near(out[0][1023], -0.0625), "quarter gain, both channels")
out = mixed(inputs: [2], outputs: [2], mix: mix(0))
check(out[0].allSatisfy { $0 == 0 }, "muted is true silence")
out = mixed(inputs: [2], outputs: [1, 1], mix: mix(1))
check(near(out[0][5], 0.5) && near(out[1][5], -0.25), "a device with a buffer per channel")
out = mixed(inputs: [2], outputs: [8], mix: mix(1, left: 2, right: 3))
check(out[0][0] == 0 && near(out[0][2], 0.5) && near(out[0][3], -0.25) && out[0][4] == 0, "8 channels: only its stereo pair plays")
out = mixed(inputs: [2], outputs: [1], mix: mix(1, left: 0, right: 0))
check(near(out[0][0], 0.125), "a mono speaker gets both sides")
out = mixed(inputs: [1, 2], outputs: [2], mix: mix(1))
check(near(out[0][0], 0.5), "a headset's own microphone is never used")
out = mixed(inputs: [2], outputs: [2], mix: mix(1, left: 4, right: 5))
check(out[0].allSatisfy { $0 == 0 }, "channels the device doesn't have are skipped")
let m = mix(0, from: 1)
out = mixed(inputs: [2], outputs: [2], mix: m)
let left = stride(from: 0, to: 1024, by: 2).map { out[0][$0] }
check(zip(left, left.dropFirst()).allSatisfy { $0 >= $1 && $0 - $1 < 0.002 }, "a sudden change glides, no clicks")
for _ in 0..<20 { out = mixed(inputs: [2], outputs: [2], mix: m) }
check(out[0].allSatisfy { $0 == 0 }, "and gets all the way there")

section("Choices, groups and alerts")
check(Choice().isNormal && !Choice(muted: true).isNormal && !Choice(deviceUID: "x").isNormal, "only changed apps count as changed")
check(Choice(volume: 1).gain == 1 && Choice(volume: 0).gain == 0 && Choice(volume: 0.8, muted: true).gain == 0, "slider to gain")
let chrome = Owner.of(getpid(), bundleID: nil)
check(!chrome.id.isEmpty && !chrome.name.isEmpty, "a process always has an owner")

// Which group something goes in.
check(Owner.kind("/Applications/Spotify.app") == .app && Owner.kind("/System/Applications/Music.app") == .app, "apps, Apple's too")
check(Owner.kind("/System/Cryptexes/App/System/Applications/Safari.app") == .app, "Safari, wherever macOS keeps it")
check(Owner.kind("/Applications/Meerkat.app", hidden: true) == .background, "a menu bar app is background")
check(Owner.kind("/opt/homebrew/bin/ffplay") == .background && Owner.kind("/usr/local/bin/mpv") == .background, "command-line tools are background")
check(Owner.kind("/System/Library/CoreServices/Finder.app") == .system && Owner.kind("/usr/libexec/avconferenced") == .system, "macOS itself is system")

// Alerts: put back when macOS moves them, let go when a person does.
let speakers = Device(object: 1, id: "spk", name: "Speakers", transport: 0, rate: 48000), phones = Device(object: 2, id: "ear", name: "Earphones", transport: 0, rate: 48000)
func snap(_ d: [Device], _ out: String, _ alerts: String) -> Snapshot { Snapshot(devices: d, defaultUID: out, alertsUID: alerts) }
let plugged = snap([speakers, phones], "ear", "spk"), before = snap([speakers], "spk", "spk"), settled = snap([speakers, phones], "ear", "ear")
check(AlertOutput.follow.step(from: before, to: plugged, outputsJustChanged: true) == .set("ear"), "earphones in: alerts follow")
check(AlertOutput.follow.step(from: plugged, to: settled, outputsJustChanged: true) == .leave, "already right: nothing to do")
check(AlertOutput.follow.step(from: nil, to: plugged, outputsJustChanged: false) == .set("ear"), "put right when Fennec opens")
check(AlertOutput.follow.step(from: settled, to: plugged, outputsJustChanged: false) == .letGo, "changed in System Settings: let go")
check(AlertOutput.follow.step(from: plugged, to: plugged, outputsJustChanged: false) == .leave, "nothing moved: no fighting")
let chosen = AlertOutput.device(uid: "ear", name: "Earphones")
check(chosen.target(before) == "spk" && chosen.target(plugged) == "ear", "a chosen device falls back while unplugged, and comes back")

// The volume holding still takes a quicker path than the volume moving; both have to give the same sound.
for (outputs, l, r) in [([2], 0, 1), ([1, 1], 0, 1), ([8], 2, 3), ([1], 0, 0), ([2], 1, 0)] {
    let still = mixed(inputs: [2], outputs: outputs, mix: mix(0.3, left: l, right: r)), moving = mixed(inputs: [2], outputs: outputs, mix: mix(0.3, from: 0.300011, left: l, right: r))
    check(zip(still, moving).allSatisfy { zip($0, $1).allSatisfy { near($0, $1) } }, "still and moving volumes match on \(outputs) at \(l),\(r)")
}
let meter = mix(0.5); meter.pointee.metering = true
_ = mixed(inputs: [2], outputs: [2], mix: meter)
check(near(meter.pointee.heard, 0.5) && near(meter.pointee.sent, 0.25), "the meter reads what came in and what went out")

let speaker = Device(object: 1, id: "spk", name: "Speakers", transport: 0, rate: 48000)
func want(_ playing: Bool, _ gain: Float) -> Bool { Want(app: AppAudio(id: "a", name: "A", path: "", processes: [1], playing: playing), device: speaker, gain: gain).isHeard }
check(want(true, 0.5) && !want(true, 0) && !want(false, 0.5), "the device is only used while there's something to hear")
let twins = ["b", "a"].map { AppAudio(id: $0, name: "Same", path: "", processes: [], playing: false) }.sorted(by: AppAudio.byName)
check(twins.map(\.id) == ["a", "b"], "two things with one name keep their order")

// What someone chose must survive an update to Fennec: these are the settings as the first build saved them.
let saved = #"{"com.example":{"muted":true,"volume":0.25},"b":{"muted":false,"volume":1,"deviceUID":"ear","deviceName":"Earphones"}}"#
let read = try? JSONDecoder().decode([String: Choice].self, from: Data(saved.utf8))
check(read?["com.example"] == Choice(volume: 0.25, muted: true) && read?["b"]?.deviceUID == "ear", "settings saved by an older Fennec still read")

section("Release notes in the update window")
let notes = ReleaseNotes.parse("## What's Changed\n* Faster by @nick-earth in https://github.com/nick-earth/fennec/pull/1\n\n**Full Changelog**: x\n## Check your download\n```\nabc\n```")
check(notes.count == 1 && notes[0].lines.count == 1 && String(notes[0].lines[0].text.characters) == "Faster", "only what's new is shown")

section("The menu bar face")
func ink(_ perk: CGFloat) -> Int {
    let c = CGContext(data: nil, width: 48, height: 34, bitsPerComponent: 8, bytesPerRow: 48 * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: 34); c.scaleBy(x: 2, y: -2); Art.drawBar(c, ink: CGColor(gray: 0, alpha: 1), perk: perk)
    let d = c.data!.assumingMemoryBound(to: UInt8.self); return (0..<48 * 34).filter { d[$0 * 4 + 3] > 128 }.count
}
check(Art.barSize.height <= 18 && ink(0) > 200 && ink(1) > 200, "it's drawn with its ears down and up, inside the menu bar's height")

print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check\(failures == 1 ? "" : "s") failed.")
exit(failures == 0 ? 0 : 1)
