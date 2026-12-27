import AppKit
import AudioToolbox
import CoreAudio
import Darwin
import IOBluetooth
import Observation

/// The app a program belongs to: the outermost bundle around it, so helpers count as the app they help (Skylight's rule).
func appOf(_ path: String) -> String {
    guard let r = path.range(of: ".app/") else { return path }
    return String(path[..<r.upperBound].dropLast())
}

/// The name shown for an app path ("/Applications/FaceTime.app" gives "FaceTime").
func appName(_ path: String) -> String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }

/// The program file of a running process, or nil when the Mac does not say (other users' processes).
func programPath(_ pid: pid_t) -> String? {
    var buf = [CChar](repeating: 0, count: 4096)   // PROC_PIDPATHINFO_MAXSIZE
    return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
}

// MARK: calls

/// A call: an app other than the system records from a microphone. Mute turns off the Mac's microphone itself
/// (a Mac cannot mute one app), and it is always turned back on when the call ends.
@Observable
final class CallWatch {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    struct Call: Equatable { var app: String; var path: String; var since: Date }
    private(set) var call: Call?
    private(set) var muted = false
    @ObservationIgnored var enabled: () -> Bool = { true }
    /// A call began (true) or ended (false).
    @ObservationIgnored var onChange: ((Bool) -> Void)?
    @ObservationIgnored private var weMuted = false
    @ObservationIgnored private var timer: Timer?
    private let live: Bool

    init(live: Bool) {
        self.live = live
        guard live else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
        // quitting while muted must not leave the Mac's microphone off
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.update(app: nil) }
    }

    func check() { update(app: enabled() ? Self.listeningApp() : nil) }

    /// One look: `app` is the path of the app recording now, nil when none is.
    func update(app: String?, now: Date = Date()) {
        if let app {
            if call == nil { call = Call(app: appName(app), path: app, since: now); muted = live ? Mic.muted() : false; onChange?(true) }
            else if call?.path != app { call?.path = app; call?.app = appName(app) }
        } else if call != nil {
            if weMuted, live { _ = Mic.setMuted(false) }   // never leave the microphone off after the call
            weMuted = false; muted = false; call = nil
            onChange?(false)
        }
    }

    func toggleMute() {
        guard call != nil else { return }
        let on = !muted
        if !live || Mic.setMuted(on) { muted = on; weMuted = on }
    }

    /// How long the call has run: "12:04", or "1:02:04" after an hour.
    static func clock(_ s: TimeInterval) -> String {
        let n = max(0, Int(s))
        return n < 3600 ? String(format: "%d:%02d", n / 60, n % 60) : String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
    }

    /// Parts of the system that listen for their own reasons (Siri, dictation); the system's own calling apps still count.
    static func isSystem(_ path: String) -> Bool {
        ["/System/", "/usr/", "/Library/Apple/"].contains { path.hasPrefix($0) } && !path.hasPrefix("/System/Applications/")
    }

    /// The app recording from a microphone now. Before macOS 14.2 the Mac only says that the microphone is in use.
    static func listeningApp() -> String? {
        let sys = AudioObjectID(kAudioObjectSystemObject)
        if #available(macOS 14.2, *) {
            for obj in audioList(sys, kAudioHardwarePropertyProcessObjectList) {
                guard let on: UInt32 = SoundOutput.get(obj, kAudioProcessPropertyIsRunningInput), on != 0,
                      let pid: pid_t = SoundOutput.get(obj, kAudioProcessPropertyPID), pid != getpid(),
                      let path = programPath(pid), !isSystem(path) else { continue }
                return appOf(path)
            }
            return nil
        }
        guard let mic = Mic.device, let on: UInt32 = SoundOutput.get(mic, kAudioDevicePropertyDeviceIsRunningSomewhere), on != 0 else { return nil }
        return "Microphone"
    }

    static func audioList(_ obj: AudioObjectID, _ s: AudioObjectPropertySelector) -> [AudioObjectID] {
        var a = SoundOutput.address(s)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &ids) == noErr ? ids : []
    }
}

/// The Mac's default microphone: its mute switch, or its level on one without a switch (Skylight's way).
enum Mic {
    static var device: AudioDeviceID? {
        let id: AudioDeviceID? = SoundOutput.get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice)
        return id == 0 ? nil : id
    }
    private static let input = kAudioDevicePropertyScopeInput
    private static var levelBefore: Float32 = 1

    private static func settable(_ d: AudioDeviceID, _ s: AudioObjectPropertySelector) -> Bool {
        var a = SoundOutput.address(s, scope: input)
        var yes: DarwinBoolean = false
        return AudioObjectHasProperty(d, &a) && AudioObjectIsPropertySettable(d, &a, &yes) == noErr && yes.boolValue
    }

    private static func set<T>(_ d: AudioDeviceID, _ s: AudioObjectPropertySelector, _ value: T) -> Bool {
        var a = SoundOutput.address(s, scope: input)
        var v = value
        return AudioObjectSetPropertyData(d, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr
    }

    static func muted() -> Bool {
        guard let d = device else { return false }
        if settable(d, kAudioDevicePropertyMute) { return (SoundOutput.get(d, kAudioDevicePropertyMute, scope: input) as UInt32? ?? 0) != 0 }
        return (SoundOutput.get(d, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: input) as Float32? ?? 1) <= 0
    }

    /// False when the microphone can be neither muted nor turned down.
    static func setMuted(_ on: Bool) -> Bool {
        guard let d = device else { return false }
        if settable(d, kAudioDevicePropertyMute) { return set(d, kAudioDevicePropertyMute, UInt32(on ? 1 : 0)) }
        let level = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
        guard settable(d, level) else { return false }
        if on {
            let now: Float32 = SoundOutput.get(d, level, scope: input) ?? 1
            levelBefore = now > 0 ? now : 1
            return set(d, level, Float32(0))
        }
        return set(d, level, levelBefore)
    }
}

// MARK: earbuds and Bluetooth

/// Tells the island when a Bluetooth device connects, with each earbud's and the case's battery when the device says.
/// Devices already connected at the start are no news (Skylight's rule).
final class BluetoothWatch {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    var onAlert: ((IslandAlert) -> Void)?
    var enabled: () -> Bool = { true }
    private var known: Set<String>?
    private var timer: Timer?

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
        check()
    }

    private func check() {
        guard enabled() else { known = nil; return }   // turned back on later: what is connected then is no news either
        let on = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []).filter { $0.isConnected() }
        let now = Set(on.compactMap(\.addressString))
        defer { known = now }
        guard let before = known else { return }
        for d in on where !before.contains(d.addressString ?? "") {
            // AirPods report their levels a moment after connecting
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                self?.onAlert?(Self.alert(name: d.name ?? "Bluetooth device", levels: Self.levels(d)))
            }
        }
    }

    /// Left, right and case for earbuds; one level for other devices; none when the device does not say.
    static func levels(_ d: IOBluetoothDevice) -> [IslandAlert.Level] {
        levels { key in d.responds(to: NSSelectorFromString(key)) ? (d.value(forKey: key) as? NSNumber)?.intValue : nil }
    }

    /// `raw` gives what the device says for a key; 0 and anything over 100 mean it does not know.
    static func levels(raw: (String) -> Int?) -> [IslandAlert.Level] {
        func read(_ key: String) -> Int? { raw(key).flatMap { (1...100).contains($0) ? $0 : nil } }
        let buds = [("Left", "batteryPercentLeft"), ("Right", "batteryPercentRight"), ("Case", "batteryPercentCase")]
            .compactMap { label, key in read(key).map { IslandAlert.Level(label: label, percent: $0) } }
        if !buds.isEmpty { return buds }
        return (read("batteryPercentCombined") ?? read("batteryPercentSingle")).map { [IslandAlert.Level(label: "Battery", percent: $0)] } ?? []
    }

    static func alert(name: String, levels: [IslandAlert.Level]) -> IslandAlert {
        IslandAlert(kind: .device, title: name, status: "Connected", big: levels.count == 1 ? "\(levels[0].percent)%" : "",
                    levels: levels.count > 1 ? levels : [],
                    symbol: levels.count > 1 ? "airpodspro" : "dot.radiowaves.left.and.right")
    }
}

// MARK: memory

/// How full memory is, the Mac's own memory pressure (what Activity Monitor shows), and the apps using most.
@Observable
final class MemoryWatch {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    struct AppUse: Identifiable, Equatable { var id: String { path }; let path: String; let name: String; let bytes: UInt64 }
    enum Chip: String, CaseIterable { case whenLow = "When low", always = "Always", never = "Never" }

    var used: UInt64 = 0
    var total: UInt64 = ProcessInfo.processInfo.physicalMemory
    /// 1 normal, 2 warning, 4 critical (kern.memorystatus_vm_pressure_level).
    var pressure: Int32 = 1
    var top: [AppUse] = []
    /// Set while the Memory page shows, so the app list is only gathered when someone looks.
    @ObservationIgnored var wantsTop = false { didSet { if wantsTop { refresh() } } }
    @ObservationIgnored private var timer: Timer?
    private let live: Bool

    var low: Bool { pressure >= 2 }
    var percent: Int { total > 0 ? Int(Double(used) * 100 / Double(total)) : 0 }
    /// Whether the memory sign sits on the pill.
    func shows(_ chip: Chip) -> Bool { chip == .always || chip == .whenLow && low }

    init(live: Bool) {
        self.live = live
        guard live else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        guard live else { return }
        used = Self.usedBytes() ?? used
        var level: Int32 = 1, size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0, pressure != level { pressure = level }
        if wantsTop { top = Self.largest(Self.footprints()) }
    }

    /// App memory + wired + compressed: the "Memory Used" figure of Activity Monitor.
    static func usedBytes() -> UInt64? {
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let pages = UInt64(vm.internal_page_count) - min(UInt64(vm.internal_page_count), UInt64(vm.purgeable_count))
            + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        return pages * UInt64(vm_kernel_page_size)
    }

    /// Each readable process's app path and memory footprint (other users' processes are skipped).
    static func footprints() -> [(path: String, bytes: UInt64)] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        return pids.prefix(max(0, n)).compactMap { pid in
            guard pid > 0, let path = programPath(pid) else { return nil }
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            return ok == 0 ? (path: appOf(path), bytes: info.ri_phys_footprint) : nil
        }
    }

    /// Helpers added to their app, the four largest first.
    static func largest(_ list: [(path: String, bytes: UInt64)], count: Int = 4) -> [AppUse] {
        var sum: [String: UInt64] = [:]
        for p in list { sum[p.path, default: 0] += p.bytes }
        return sum.sorted { $0.value > $1.value }.prefix(count).map { AppUse(path: $0.key, name: appName($0.key), bytes: $0.value) }
    }

    static func gb(_ bytes: UInt64) -> String { String(format: "%.1f", Double(bytes) / 1_073_741_824) }
}
