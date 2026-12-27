import AudioToolbox
import CoreAudio
import Observation

/// The Mac's output volume and the speakers it can play through (built-in speakers, AirPods, a nearby speaker),
/// read and set through Core Audio. Lists what the Mac's own Sound menu lists; nothing is captured, so no recording dot.
@Observable
final class SoundOutput {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    struct Device: Identifiable, Equatable { let id: AudioDeviceID; let name: String; let kind: Kind }
    enum Kind { case builtIn, headphones, airPlay, other }

    private(set) var devices: [Device] = []
    private(set) var current: AudioDeviceID = 0
    /// 0 to 1; nil when the device has no volume of its own (some AirPlay speakers, HDMI).
    private(set) var volume: Float?
    private let live: Bool
    @ObservationIgnored private var listening: Set<AudioDeviceID> = []

    init(live: Bool) {
        self.live = live
        guard live else { return }
        refresh()
        // keep up with AirPods connecting, the Sound menu changing the speaker, and the volume keys
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var a = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in self?.refresh() }
        }
    }

    var currentDevice: Device? { devices.first { $0.id == current } }

    func refresh() {
        guard live else { return }
        current = Self.get(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice) ?? 0
        devices = Self.outputDevices()
        volume = Self.volume(of: current)
        if current != 0, listening.insert(current).inserted {
            var a = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
            AudioObjectAddPropertyListenerBlock(current, &a, .main) { [weak self, id = current] _, _ in
                if self?.current == id { self?.volume = Self.volume(of: id) }
            }
        }
    }

    func setVolume(_ v: Float) {
        guard live, current != 0 else { return }
        let value = min(max(v, 0), 1)
        if Self.set(current, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, value, scope: kAudioDevicePropertyScopeOutput) { volume = value }
    }

    func choose(_ d: Device) {
        guard live else { return }
        if Self.set(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, d.id) { refresh() }
    }

    // MARK: Core Audio

    static func address(_ s: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T>(_ obj: AudioObjectID, _ s: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> T? {
        var a = address(s, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        let p = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { p.deallocate() }
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, p) == noErr ? p.pointee : nil
    }

    static func set<T>(_ obj: AudioObjectID, _ s: AudioObjectPropertySelector, _ value: T, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> Bool {
        var a = address(s, scope: scope)
        var v = value
        return AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v) == noErr
    }

    /// A property that lists audio objects (devices, processes, streams); empty when there are none or it cannot be read.
    static func list(_ obj: AudioObjectID, _ s: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var a = address(s, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &ids) == noErr ? ids : []
    }

    private static func volume(of id: AudioDeviceID) -> Float? {
        guard id != 0 else { return nil }
        var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
        guard AudioObjectHasProperty(id, &a) else { return nil }
        return get(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: kAudioDevicePropertyScopeOutput)
    }

    private static func outputDevices() -> [Device] {
        list(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices).compactMap { id in
            // only devices that play sound, and not the hidden ones apps make for themselves
            guard !list(id, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput).isEmpty else { return nil }
            if let hidden: UInt32 = get(id, kAudioDevicePropertyIsHidden), hidden != 0 { return nil }
            var nameAddr = address(kAudioObjectPropertyName)
            var name: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nameSize, &name) == noErr,
                  let n = name?.takeRetainedValue() as String? else { return nil }
            let transport: UInt32 = get(id, kAudioDevicePropertyTransportType) ?? 0
            let kind: Kind = switch transport {
            case kAudioDeviceTransportTypeBuiltIn: .builtIn
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: .headphones
            case kAudioDeviceTransportTypeAirPlay: .airPlay
            default: .other
            }
            return Device(id: id, name: n, kind: kind)
        }
    }
}

extension SoundOutput.Kind {
    var symbol: String {
        switch self {
        case .builtIn: "laptopcomputer"
        case .headphones: "headphones"
        case .airPlay: "homepod.fill"
        case .other: "hifispeaker.fill"
        }
    }
}
