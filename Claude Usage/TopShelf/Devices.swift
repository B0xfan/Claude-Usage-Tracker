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

/// How a call reaches the microphones, each named by the Mac's lasting id for it (its number changes when it reconnects).
/// The defaults reach none, for pictures; tests pass their own.
struct MicSwitch {
    /// nil when the microphone is not connected.
    var muted: (String) -> Bool? = { _ in nil }
    /// Turns it off and gives the level it had; nil when it can be neither muted nor turned down.
    var mute: (String) -> Double? = { _ in nil }
    /// Turns it on at that level; false when it is not connected or refuses.
    var unmute: (String, Double) -> Bool = { _, _ in false }

    static var live: MicSwitch {
        MicSwitch(muted: { Mic.muted($0) }, mute: { Mic.mute($0) }, unmute: { Mic.unmute($0, level: $1) })
    }
}

/// A call: an app other than the system records from a microphone. Mute turns off the microphones it uses
/// (a Mac cannot mute one app), and exactly those are turned back on when the call ends.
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
    /// Looks without a recording app before the call is over: an app restarting its sound is still in the call.
    static let looksToEnd = 3
    @ObservationIgnored private var emptyLooks = 0
    /// The microphones the call uses now.
    @ObservationIgnored private var mics: [String] = []
    /// Muted here, so a microphone the call moves to is muted too.
    @ObservationIgnored private var wantsMute = false
    /// The microphones turned off here and the level each had. Saved, so one left off by a crash comes back on at the next launch.
    @ObservationIgnored private var silenced: [String: Double] = TopShelfDefaults.store.dictionary(forKey: "mutedMics") as? [String: Double] ?? [:] {
        didSet { TopShelfDefaults.store.set(silenced, forKey: "mutedMics") }
    }
    @ObservationIgnored private var timer: Timer?
    private let mic: MicSwitch

    init(live: Bool, mic: MicSwitch? = nil) {
        self.mic = mic ?? (live ? MicSwitch.live : MicSwitch())
        guard live else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.check() }
        // quitting while muted must not leave the Mac's microphone off
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.update(app: nil) }
    }

    func check() {
        guard enabled() else { return update(app: nil) }
        let now = Self.listening()
        look(app: now?.app, mics: now?.mics ?? [])
    }

    /// One look: `app` is the path of the app recording now, nil when none is.
    func look(app: String?, mics: [String] = []) {
        emptyLooks = app == nil ? emptyLooks + 1 : 0
        if app == nil, call != nil, emptyLooks < Self.looksToEnd { return }
        update(app: app, mics: mics)
    }

    /// The call as it is now; nil ends it at once.
    func update(app: String?, mics: [String] = [], now: Date = Date()) {
        self.mics = mics
        guard let app else {
            wantsMute = false
            restore()   // never leave a microphone off after the call
            guard call != nil else { return }
            muted = false; call = nil
            onChange?(false)
            return
        }
        // turned on again somewhere else: that choice stands
        if mics.contains(where: { silenced[$0] != nil && mic.muted($0) == false }) { wantsMute = false }
        let off = allOff()
        if muted != off { muted = off }
        if call == nil { call = Call(app: appName(app), path: app, since: now); onChange?(true) }
        else if call?.path != app { call?.path = app; call?.app = appName(app) }
    }

    func toggleMute() {
        guard call != nil else { return }
        if muted {
            wantsMute = false
            for m in mics where silenced[m] == nil && mic.muted(m) == true { silenced[m] = 1 }   // muted somewhere else: Unmute turns it on too
            restore()
            muted = mics.contains { silenced[$0] != nil }
        } else {
            wantsMute = true
            muted = allOff()
            if !muted { wantsMute = false; restore() }   // one cannot be muted, so none is left off
        }
    }

    /// Whether every microphone of the call is off, after turning them off when muted here.
    private func allOff() -> Bool {
        !mics.isEmpty && mics.map { wantsMute ? silence($0) : mic.muted($0) == true }.allSatisfy { $0 }
    }

    private func silence(_ m: String) -> Bool {
        guard let off = mic.muted(m) else { return false }
        if off { return true }
        guard let level = mic.mute(m) else { return false }
        silenced[m] = level
        return true
    }

    /// Turns on what was turned off here. One that is not connected now stays on the list for a later look.
    private func restore() {
        for (m, level) in silenced where mic.unmute(m, level) { silenced[m] = nil }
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

    /// The app a recording program works for, nil for the system's own listening.
    /// shortcut: the FaceTime and Safari helpers are named from where macOS keeps them, not checked in a real call, and another app
    /// that shows web pages with WebKit counts as Safari; look at the recording programs in a real call if either is wrong.
    static func recorder(_ path: String) -> String? {
        if path == "/usr/libexec/avconferenced" { return "/System/Applications/FaceTime.app" }
        if path.hasPrefix("/System/"), path.contains("/com.apple.WebKit.") { return "/Applications/Safari.app" }
        return isSystem(path) ? nil : appOf(path)
    }

    /// The app recording now and the microphones it uses. Before macOS 14.2 the Mac only says that the microphone is in use.
    static func listening() -> (app: String, mics: [String])? {
        let usual = [Mic.device.flatMap { Mic.uid($0) }].compactMap { $0 }
        if #available(macOS 14.2, *) {
            var app: String?
            var used: Set<String> = []
            for obj in SoundOutput.list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList) {
                guard let on: UInt32 = SoundOutput.get(obj, kAudioProcessPropertyIsRunningInput), on != 0,
                      let pid: pid_t = SoundOutput.get(obj, kAudioProcessPropertyPID), pid != getpid(),
                      let path = programPath(pid), let owner = recorder(path), app == nil || app == owner else { continue }
                app = owner
                used.formUnion(Mic.used(by: obj))
            }
            guard let app else { return nil }
            return (app: app, mics: used.isEmpty ? usual : used.sorted())
        }
        guard let mic = Mic.device, let on: UInt32 = SoundOutput.get(mic, kAudioDevicePropertyDeviceIsRunningSomewhere), on != 0 else { return nil }
        return (app: "Microphone", mics: usual)
    }
}

/// The Mac's microphones: the mute switch, or the level on one without a switch (Skylight's way).
enum Mic {
    static var device: AudioDeviceID? {
        let id: AudioDeviceID? = SoundOutput.get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultInputDevice)
        return id == 0 ? nil : id
    }
    private static let input = kAudioDevicePropertyScopeInput
    private static let level = kAudioHardwareServiceDeviceProperty_VirtualMainVolume

    static func uid(_ d: AudioDeviceID) -> String? {
        let id: Unmanaged<CFString>? = SoundOutput.get(d, kAudioDevicePropertyDeviceUID)
        return id?.takeRetainedValue() as String?
    }

    private static func find(_ uid: String) -> AudioDeviceID? {
        SoundOutput.list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).first { self.uid($0) == uid }
    }

    /// The microphones a program records from. Calling apps often record through a combined device, which counts as the microphones in it.
    static func used(by process: AudioObjectID) -> [String] {
        SoundOutput.list(process, kAudioProcessPropertyDevices, scope: input)
            .flatMap { d in
                let inside = SoundOutput.list(d, kAudioAggregateDevicePropertyActiveSubDeviceList)
                return inside.isEmpty ? [d] : inside
            }
            .filter { !SoundOutput.list($0, kAudioDevicePropertyStreams, scope: input).isEmpty }
            .compactMap { uid($0) }
    }

    private static func settable(_ d: AudioDeviceID, _ s: AudioObjectPropertySelector) -> Bool {
        var a = SoundOutput.address(s, scope: input)
        var yes: DarwinBoolean = false
        return AudioObjectHasProperty(d, &a) && AudioObjectIsPropertySettable(d, &a, &yes) == noErr && yes.boolValue
    }

    static func muted(_ uid: String) -> Bool? {
        guard let d = find(uid) else { return nil }
        if settable(d, kAudioDevicePropertyMute) { return (SoundOutput.get(d, kAudioDevicePropertyMute, scope: input) as UInt32? ?? 0) != 0 }
        return (SoundOutput.get(d, level, scope: input) as Float32? ?? 1) <= 0
    }

    static func mute(_ uid: String) -> Double? {
        guard let d = find(uid) else { return nil }
        if settable(d, kAudioDevicePropertyMute) { return SoundOutput.set(d, kAudioDevicePropertyMute, UInt32(1), scope: input) ? 1 : nil }
        guard settable(d, level) else { return nil }
        let now: Float32 = SoundOutput.get(d, level, scope: input) ?? 1
        return SoundOutput.set(d, level, Float32(0), scope: input) ? Double(now > 0 ? now : 1) : nil
    }

    static func unmute(_ uid: String, level before: Double) -> Bool {
        guard let d = find(uid) else { return false }
        if settable(d, kAudioDevicePropertyMute) { return SoundOutput.set(d, kAudioDevicePropertyMute, UInt32(0), scope: input) }
        return SoundOutput.set(d, level, Float32(before), scope: input)
    }
}

// MARK: earbuds and Bluetooth

/// Tells the island when a Bluetooth device connects, with each earbud's and the case's battery when the device says.
/// Devices already connected at the start are no news (Skylight's rule).
final class BluetoothWatch: NSObject {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    var onAlert: ((IslandAlert) -> Void)?
    var enabled: () -> Bool = { true }
    /// The connected devices by address, each with the Mac's signal for when it leaves.
    private var known: [String: IOBluetoothUserNotification] = [:]
    private var signal: IOBluetoothUserNotification?

    func start() {
        guard signal == nil else { return }
        for d in IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [] where d.isConnected() { _ = isNew(d) }
        signal = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    /// Remembers a device until it leaves; false when it was already connected.
    private func isNew(_ d: IOBluetoothDevice) -> Bool {
        guard let address = d.addressString, known[address] == nil else { return false }
        known[address] = d.register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        return true
    }

    // Kept up to date with the alerts off too: turned back on later, what is connected then is no news either.
    @objc private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard isNew(device), enabled() else { return }
        // AirPods report their levels a moment after connecting
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.onAlert?(Self.alert(name: device.name ?? "Bluetooth device", levels: Self.levels(device)))
        }
    }

    @objc private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        note.unregister()
        if let address = device.addressString { known[address] = nil }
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

    /// Each readable process's app and the memory it holds in RAM, so the four apps never add up to more than is used.
    /// An app's footprint counts squeezed memory at full size, and most of that may sit on disk; each process instead gets
    /// its unsqueezed memory plus its part of the squeezed store's real size. A system helper such as a web page counts as
    /// the app it works for (Mail, Safari), not as WebKit; other programs keep their own row.
    static func footprints() -> [(path: String, bytes: UInt64)] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let list: [(path: String, footprint: UInt64, squeezed: UInt64)] = pids.prefix(max(0, n)).compactMap { pid in
            guard pid > 0, let own = programPath(pid) else { return nil }
            let path = own.contains(".xpc/") && !own.contains(".app/") ? programPath(responsible(pid)) ?? own : own
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            return ok == 0 ? (path: appOf(path), footprint: info.ri_phys_footprint, squeezed: min(squeezedBytes(pid), info.ri_phys_footprint)) : nil
        }
        return inRAM(list, store: squeezedStoreBytes())
    }

    /// Shares the squeezed store's real size among the processes by how much each has squeezed.
    /// shortcut: system processes can't be read, so their part of the store falls to the readable apps (an upper estimate); fine while the four rows stay below "used".
    static func inRAM(_ list: [(path: String, footprint: UInt64, squeezed: UInt64)], store: UInt64) -> [(path: String, bytes: UInt64)] {
        let squeezed = list.reduce(0.0) { $0 + Double($1.squeezed) }
        let part = squeezed > 0 ? min(1, Double(store) / squeezed) : 0
        return list.map { (path: $0.path, bytes: $0.footprint - $0.squeezed + UInt64(Double($0.squeezed) * part)) }
    }

    /// The process an app helper works for (a web page's app), or the process itself. Private but stable; Activity Monitor's Energy tab groups by it.
    private static let responsibleFor: (@convention(c) (pid_t) -> pid_t)? =
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid").map { unsafeBitCast($0, to: (@convention(c) (pid_t) -> pid_t).self) }
    private static func responsible(_ pid: pid_t) -> pid_t { responsibleFor.map { $0(pid) }.flatMap { $0 > 0 ? $0 : nil } ?? pid }

    /// How much of a process's memory is squeezed (counted at full size); 0 when the Mac does not say.
    private static func squeezedBytes(_ pid: pid_t) -> UInt64 {
        var task: mach_port_t = 0
        guard task_name_for_pid(mach_task_self_, pid, &task) == KERN_SUCCESS else { return 0 }
        defer { mach_port_deallocate(mach_task_self_, task) }
        var vm = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(task, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? vm.compressed : 0
    }

    /// The RAM the squeezed store takes up.
    private static func squeezedStoreBytes() -> UInt64 {
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
        }
        return kr == KERN_SUCCESS ? UInt64(vm.compressor_page_count) * UInt64(vm_kernel_page_size) : 0
    }

    /// Helpers added to their app, the four largest first.
    static func largest(_ list: [(path: String, bytes: UInt64)], count: Int = 4) -> [AppUse] {
        var sum: [String: UInt64] = [:]
        for p in list { sum[p.path, default: 0] += p.bytes }
        return sum.sorted { $0.value > $1.value }.prefix(count).map { AppUse(path: $0.key, name: appName($0.key), bytes: $0.value) }
    }

    static func gb(_ bytes: UInt64) -> String { String(format: "%.1f", Double(bytes) / 1_073_741_824) }
}
