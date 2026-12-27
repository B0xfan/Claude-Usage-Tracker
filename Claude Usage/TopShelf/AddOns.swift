import AppKit
import Observation
import SwiftUI

/// Cards you add yourself, in Skylight's plugin format (docs/plugins.md there), so its plugins work here too:
/// a folder in add-ons/ with plugin.json and a program that prints one JSON card. Every add-on is off until it is
/// turned on, and goes off again when its command changes.
@Observable
final class AddOns {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}

    struct Card: Decodable, Equatable {
        struct Action: Decodable, Equatable { let id: String; let label: String }
        /// Usage Shelf's own addition: up to three small boxes, a value over a label.
        struct Box: Decodable, Equatable { let value: String; let label: String }
        var title: String?
        var text: String?
        var lines: [String]?
        var long: String?
        var icon: String?
        var color: String?
        var actions: [Action]?
        var boxes: [Box]?
        var hidden: Bool?
    }

    struct AddOn: Identifiable, Equatable {
        let id: String          // the folder's name
        let dir: URL
        let name: String
        /// nil when plugin.json gives no command for macOS.
        let command: [String]?
        let interval: TimeInterval
        /// logo.png in its folder.
        let logo: NSImage?
        let settings: String    // the settings' defaults as JSON, for SKYLIGHT_SETTINGS
        var card: Card?
        var updated: Date?
        var problem: String?
    }

    private(set) var list: [AddOn] = []
    /// The command John agreed to, per add-on; a different command means it is off again.
    private(set) var approved: [String: [String]] = (TopShelfDefaults.store.dictionary(forKey: "addOnsApproved") as? [String: [String]]) ?? [:] {
        didSet { TopShelfDefaults.store.set(approved, forKey: "addOnsApproved") }
    }
    /// The add-on shown on the island page when there are several.
    var selected: String?
    let folder: URL?
    /// False while Settings hides the Add-ons page: then none runs.
    @ObservationIgnored var enabled: () -> Bool = { true }
    @ObservationIgnored private var running: Set<String> = []
    /// Buttons clicked while their add-on was running; they run right after.
    @ObservationIgnored private var clicked: [String: [String]] = [:]
    @ObservationIgnored private var nextRun: [String: Date] = [:]
    @ObservationIgnored private var timer: Timer?

    init(folder: URL?, live: Bool) {
        self.folder = folder
        guard live else { return }
        if let folder { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        reload()
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.runDue() }
    }

    func isOn(_ a: AddOn) -> Bool { a.command != nil && approved[a.id] == a.command }
    var anyOn: Bool { list.contains(where: isOn) }
    /// The ones on the island page: turned on, and not saying there is nothing to show now.
    var shown: [AddOn] { list.filter { isOn($0) && $0.card?.hidden != true } }

    /// The exact command, for Settings: words with a space in them stand in quotes.
    static func shown(_ command: [String]) -> String {
        command.map { $0.isEmpty || $0.contains(where: \.isWhitespace) ? "\"\($0)\"" : $0 }.joined(separator: " ")
    }

    func setOn(_ a: AddOn, _ on: Bool) {
        approved[a.id] = on ? a.command : nil
        if on { nextRun[a.id] = .distantPast; runDue() }
    }

    /// Reads the add-ons folder again, keeping the cards already shown.
    func reload() {
        guard let folder, let dirs = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { list = []; return }
        let old = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
        list = dirs
            .compactMap { dir in   // anything without a plugin.json is no add-on; a link to a folder is fine
                guard let data = try? Data(contentsOf: dir.appendingPathComponent("plugin.json")) else { return nil }
                var a = Self.manifest(data, dir: dir)
                a.card = old[a.id]?.card; a.updated = old[a.id]?.updated; a.problem = old[a.id]?.problem
                return a
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// plugin.json: `command` as a list or one list per system, `name`, `interval` (5 to 86400 s, 60 by default), `settings`.
    static func manifest(_ data: Data, dir: URL) -> AddOn {
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let command = (j["command"] as? [String]) ?? ((j["command"] as? [String: Any])?["macos"] as? [String])
        var defaults: [String: Any] = [:]
        for s in j["settings"] as? [[String: Any]] ?? [] {
            if let id = s["id"] as? String, let d = s["default"], s["type"] as? String != "secret" { defaults[id] = d }
        }
        let settings = (try? JSONSerialization.data(withJSONObject: defaults)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        let interval = min(86400, max(5, (j["interval"] as? NSNumber)?.doubleValue ?? 60))
        return AddOn(id: dir.lastPathComponent, dir: dir, name: (j["name"] as? String) ?? dir.lastPathComponent,
                     command: command?.isEmpty == false ? command : nil, interval: interval,
                     logo: NSImage(contentsOf: dir.appendingPathComponent("logo.png")), settings: settings)
    }

    /// The card a run printed: one JSON object; nil for anything else.
    static func card(_ out: Data) -> Card? {
        let trimmed = String(decoding: out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return try? JSONDecoder().decode(Card.self, from: Data(trimmed.utf8))
    }

    private func runDue(now: Date = Date()) {
        for a in list where isOn(a) && !running.contains(a.id) && now >= nextRun[a.id] ?? .distantPast {
            run(a)
        }
    }

    /// Runs an add-on (with a button's id when one was clicked) and keeps the card it prints.
    func run(_ a: AddOn, action: String? = nil) {
        guard enabled(), isOn(a), let command = a.command else { return }
        if running.contains(a.id) {
            if let action { clicked[a.id, default: []].append(action) }
            return
        }
        running.insert(a.id)
        nextRun[a.id] = Date().addingTimeInterval(a.interval)
        let id = a.id, dir = a.dir, settings = a.settings
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = AddOns.execute(command, in: dir, id: id, settings: settings, action: action)
            DispatchQueue.main.async {
                guard let self else { return }
                self.running.remove(id)
                let next = self.clicked.removeValue(forKey: id) ?? []
                guard let i = self.list.firstIndex(where: { $0.id == id }) else { return }
                switch result {
                case .success(let out):
                    if let c = Self.card(out) { self.list[i].card = c; self.list[i].updated = Date(); self.list[i].problem = nil }
                    else if action != nil, out.isEmpty { self.run(self.list[i]) }   // printed nothing: look again without the button
                    else { self.list[i].problem = "It printed no card" }
                case .failure(let e): self.list[i].problem = e.message
                }
                for c in next { self.run(self.list[i], action: c) }   // the first starts, the rest wait for it
            }
        }
    }

    nonisolated struct RunError: Error { let message: String }

    /// Runs the command in the add-on's folder, without a shell; stopped after 10 seconds or 64 KB of output (Skylight's limits).
    /// The Mac starts it as the head of its own process group, so stopping the group also stops what it started.
    nonisolated static func execute(_ command: [String], in dir: URL, id: String, settings: String, action: String?) -> Result<Data, RunError> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")   // finds the program on PATH, or in the folder for "./run.sh"
        p.arguments = command
        p.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ["/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"].joined(separator: ":")
        env["SKYLIGHT_PLUGIN_ID"] = id
        env["SKYLIGHT_PLUGIN_DIR"] = dir.path
        env["SKYLIGHT_SETTINGS"] = settings
        env["SKYLIGHT_ACTION"] = action
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return .failure(RunError(message: "Could not start \(command[0])")) }
        let deadline = Date().addingTimeInterval(10)
        let output = out.fileHandleForReading.fileDescriptor
        var data = Data(), chunk = [UInt8](repeating: 0, count: 16384), problem: String?
        // waits for output only until the limit: a program it started can hold the output open after it ended
        while problem == nil {
            var ready = pollfd(fd: output, events: Int16(POLLIN), revents: 0)
            guard poll(&ready, 1, Int32(max(0, deadline.timeIntervalSinceNow * 1000))) > 0 else { problem = "It took more than 10 seconds"; break }
            let n = read(output, &chunk, chunk.count)
            if n <= 0 { break }
            data.append(contentsOf: chunk.prefix(n))
            if data.count > 65536 { problem = "It printed more than 64 KB" }
        }
        while problem == nil, p.isRunning {   // it closed its output but goes on
            if Date() > deadline { problem = "It took more than 10 seconds" } else { usleep(10_000) }
        }
        if let problem {
            kill(-p.processIdentifier, SIGKILL)
            return .failure(RunError(message: problem))
        }
        if p.terminationReason == .uncaughtSignal { return .failure(RunError(message: "It crashed")) }
        return p.terminationStatus == 0 ? .success(data) : .failure(RunError(message: "Ended with error \(p.terminationStatus)"))
    }

    func openFolder() { if let folder { NSWorkspace.shared.open(folder) } }
}

extension AddOns.Card {
    /// Skylight's icon names as the Mac's own symbols.
    var symbol: String? {
        switch icon {
        case "alert": "exclamationmark.triangle.fill"
        case "bell": "bell.fill"
        case "bolt": "bolt.fill"
        case "check": "checkmark.circle.fill"
        case "cross": "xmark.circle.fill"
        case "drop": "drop.fill"
        case "gauge": "gauge.with.dots.needle.67percent"
        case "leaf": "leaf.fill"
        case "note": "music.note"
        case "phone": "phone.fill"
        case "photo": "photo.fill"
        case "repeat": "repeat"
        case "star": "star.fill"
        case "timer": "timer"
        default: nil
        }
    }

    /// The card's colour ("#30d158"), made lighter when it is too dark to read on black; Skylight's orange otherwise.
    var tint: Color {
        guard let c = color, c.hasPrefix("#"), c.count == 7, let v = Int(c.dropFirst(), radix: 16) else { return Look.amber }
        var (r, g, b) = (Double(v >> 16 & 255) / 255, Double(v >> 8 & 255) / 255, Double(v & 255) / 255)
        let light = 0.2126 * r + 0.7152 * g + 0.0722 * b
        if light < 0.35 { let k = 0.35 / max(light, 0.05); (r, g, b) = (min(1, r * k + 0.1), min(1, g * k + 0.1), min(1, b * k + 0.1)) }
        return Color(red: r, green: g, blue: b)
    }
}
