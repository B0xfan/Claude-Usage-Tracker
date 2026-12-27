import Foundation
import IOKit.ps

/// A short alert that drops out of the closed island for a few seconds: a build finishing, a low battery, the charger.
struct IslandAlert: Equatable {
    enum Kind: Equatable { case passed, failed, battery, plugged, unplugged, device, focus, pet }
    struct Level: Equatable { var label: String; var percent: Int }
    var kind: Kind
    var title: String
    var status: String
    var big: String
    /// Earbuds: left, right and case, shown in place of `big`.
    var levels: [Level] = []
    /// A picture other than the kind's own.
    var symbol: String?
}

/// Watches the battery and tells the island when it runs low or the charger goes in or out. Macs without a battery stay quiet.
final class BatteryWatch {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    var onAlert: ((IslandAlert) -> Void)?
    var lowOn: () -> Bool = { true }
    var plugOn: () -> Bool = { false }
    private var warned: Set<Int> = []
    private var charging: Bool?
    private var source: CFRunLoopSource?

    init(live: Bool) { if live { start() } }

    /// Listens for the Mac's power-source changes (charger in or out, level changes) and checks once now.
    func start() {
        guard source == nil else { return }
        let me = Unmanaged.passUnretained(self).toOpaque()
        source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            // the source is on the main run loop, so this always arrives on the main thread
            MainActor.assumeIsolated { Unmanaged<BatteryWatch>.fromOpaque(ctx).takeUnretainedValue().check() }
        }, me)?.takeRetainedValue()
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
        check()
    }

    /// The internal battery's level and whether it is on the charger; nil on a Mac without one.
    static func read() -> (percent: Int, charging: Bool)? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Int, let max = d[kIOPSMaxCapacityKey] as? Int, max > 0 else { continue }
            return (Int((Double(now) * 100 / Double(max)).rounded()), d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    func check() {
        guard let b = Self.read() else { return }
        if let was = charging, was != b.charging, plugOn() {
            onAlert?(IslandAlert(kind: b.charging ? .plugged : .unplugged, title: b.charging ? "Charging" : "On battery",
                                 status: b.charging ? "Plugged in" : "Unplugged", big: "\(b.percent)%"))
        }
        charging = b.charging
        if Self.lowWarning(percent: b.percent, charging: b.charging, warned: &warned) != nil, lowOn() {
            onAlert?(IslandAlert(kind: .battery, title: "Battery low", status: "Plug in soon", big: "\(b.percent)%"))
        }
    }

    static let thresholds = [5, 10, 20]
    /// The level just reached (20, 10 or 5), each once per discharge; the charger resets them. Reaching 10 also covers 20.
    static func lowWarning(percent: Int, charging: Bool, warned: inout Set<Int>) -> Int? {
        if charging { warned = []; return nil }
        guard let t = thresholds.first(where: { percent <= $0 }), !warned.contains(t) else { return nil }
        warned.formUnion(thresholds.filter { $0 >= t })
        return t
    }
}

/// `shelf <command>` in the terminal: runs the command, then the island shows whether it passed and how long it took.
enum BuildAlert {
    struct Result: Equatable { var command: String; var code: Int; var seconds: Int; var folder: String }

    static let marker = "# Usage Shelf build alert"
    /// shortcut: runs one program with its arguments ("shelf npm test"), not a whole shell line with && or aliases; wrap those in sh -c.
    static let script = """
    #!/bin/sh
    \(marker): runs a command, then shows on the island whether it passed. Usage: shelf npm test
    [ $# -eq 0 ] && { echo "usage: shelf <command>" >&2; exit 2; }
    start=$(date +%s)
    "$@"
    code=$?
    curl -s -m 2 -o /dev/null -H @"$HOME/Library/Application Support/Top Shelf/agent-header" \\
      --data-urlencode "command=$*" --data-urlencode "code=$code" --data-urlencode "seconds=$(( $(date +%s) - start ))" \\
      --data-urlencode "cwd=$PWD" http://127.0.0.1:\(Agents.port)/build >/dev/null 2>&1
    exit $code

    """

    static var commandFile: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/shelf") }

    enum InstallError: Error { case taken }
    /// Puts the `shelf` command in ~/.local/bin (where Claude Code's own command lives). Never replaces someone else's `shelf`.
    static func install(at file: URL = commandFile) throws {
        if let old = try? String(contentsOf: file, encoding: .utf8), !old.contains(marker) { throw InstallError.taken }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Agents.writeKeepingPrivate(Data(script.utf8), to: file, mode: 0o755)
    }

    static func installed(at file: URL = commandFile) -> Bool {
        (try? String(contentsOf: file, encoding: .utf8)) == script
    }

    /// The form the `shelf` command posts (curl --data-urlencode).
    static func parse(_ body: Data) -> Result? {
        // curl writes a real "+" as %2B, so a bare "+" can only be a space; badly encoded text gives nil, never a crash
        guard let c = URLComponents(string: "?" + String(decoding: body, as: UTF8.self).replacingOccurrences(of: "+", with: "%20")) else { return nil }
        var f: [String: String] = [:]
        for item in c.queryItems ?? [] where f[item.name] == nil { f[item.name] = item.value ?? "" }
        guard let command = f["command"], !command.isEmpty, let code = Int(f["code"] ?? "") else { return nil }
        return Result(command: command, code: code, seconds: max(0, Int(f["seconds"] ?? "") ?? 0), folder: Agents.projectName(f["cwd"] ?? ""))
    }

    static func alert(_ r: Result) -> IslandAlert {
        let name = r.command.count > 32 ? String(r.command.prefix(31)) + "…" : r.command
        return IslandAlert(kind: r.code == 0 ? .passed : .failed, title: name,
                           status: (r.code == 0 ? "Passed" : "Failed") + " · " + r.folder,
                           big: String(format: "%d:%02d", r.seconds / 60, r.seconds % 60))
    }
}
