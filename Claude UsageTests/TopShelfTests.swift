//
//  TopShelfTests.swift
//  Claude UsageTests
//
//  Top Shelf's own self-test (from John's Top Shelf app, SelfTest.swift), run as XCTest inside the tracker.
//  Every check uses temporary folders, a throwaway settings store and a spare port: nothing here touches
//  the real ~/.claude/settings.json, the Keychain, real logins or the separate Top Shelf app's settings.
//

import XCTest
import AppKit
import SwiftUI
@testable import Claude_Usage

@MainActor
final class TopShelfTests: XCTestCase {
    // Each test gets a throwaway settings store and the spare port.
    nonisolated(unsafe) private var suite = ""

    nonisolated override func setUp() {
        super.setUp()
        let name = "TopShelfTests-\(UUID().uuidString)"
        suite = name
        MainActor.assumeIsolated {
            TopShelfDefaults.store = UserDefaults(suiteName: name)!
            Agents.listenPort = 47823
        }
    }

    nonisolated override func tearDown() {
        let name = suite
        MainActor.assumeIsolated {
            TopShelfDefaults.store.removePersistentDomain(forName: name)
            TopShelfDefaults.store = UserDefaults(suiteName: TopShelfDefaults.suiteName) ?? .standard
            Agents.listenPort = Agents.port
        }
        super.tearDown()
    }

    func testSettingsStoreIsNotTheRealOne() {
        XCTAssertFalse(TopShelfDefaults.store === UserDefaults.standard)
        XCTAssertNotEqual(suite, TopShelfDefaults.suiteName)
    }

    func testSounds() { SelfTest.soundTests() }
    func testSettings() { SelfTest.settingsTests() }
    func testShelf() { SelfTest.shelfTests() }
    func testMusic() { SelfTest.musicTests() }
    func testCalendarWeather() { SelfTest.calendarWeatherTests() }
    func testFiles() { SelfTest.filesTests() }
    func testClipboard() { SelfTest.clipboardTests() }
    func testScreenshots() async throws { try await ScreenshotChecks.run() }
    func testAgents() { SelfTest.agentsTests() }
    func testListener() { SelfTest.listenerTest() }
    func testCallsAndDevices() { SelfTest.deviceTests() }
    func testCallMute() { SelfTest.muteTests() }
    func testFocusTimer() { SelfTest.focusTests() }
    func testPet() { SelfTest.petTests() }
    func testAddOns() { SelfTest.addOnTests() }
    func testAddOnRuns() { SelfTest.addOnRunTests() }
    func testIslandPagesAndSigns() { SelfTest.pagesTests() }

    // MARK: starburst (Agent Monitor's agent-pulse)

    func testStarburstDots() {
        let expected: [(Double, Double, Double)] = [
            (10, 8, 0), (18, 6, 0.12), (26, 8, 0.24), (6, 16, 0.08), (14, 14, 0.2), (22, 14, 0.32),
            (30, 16, 0.16), (10, 24, 0.28), (18, 22, 0.4), (26, 24, 0.36), (14, 30, 0.48), (22, 30, 0.44),
        ]
        XCTAssertEqual(Starburst.dots.count, 12)
        for (d, e) in zip(Starburst.dots, expected) {
            XCTAssertEqual(d.x, e.0)
            XCTAssertEqual(d.y, e.1)
            XCTAssertEqual(d.delay, e.2, accuracy: 1e-9)
        }
        XCTAssertEqual(Starburst.box, 36)
        XCTAssertEqual(Starburst.radius, 2.1)
        XCTAssertEqual(Starburst.period, 1.35)
        XCTAssertEqual(Starburst.peakAt, 0.45)
    }

    func testStarburstKeyframes() {
        let start = Starburst.state(at: 0, delay: 0)
        XCTAssertEqual(start.opacity, 0.35, accuracy: 1e-6)
        XCTAssertEqual(start.scale, 0.75, accuracy: 1e-6)
        let peak = Starburst.state(at: 0.45 * 1.35, delay: 0)
        XCTAssertEqual(peak.opacity, 1, accuracy: 1e-6)
        XCTAssertEqual(peak.scale, 1.15, accuracy: 1e-6)
        let end = Starburst.state(at: 1.35 - 1e-9, delay: 0)
        XCTAssertEqual(end.opacity, 0.35, accuracy: 1e-4)
        XCTAssertEqual(end.scale, 0.75, accuracy: 1e-4)
        let loop = Starburst.state(at: 1.35 * 3 + 0.2, delay: 0)
        let once = Starburst.state(at: 0.2, delay: 0)
        XCTAssertEqual(loop.opacity, once.opacity, accuracy: 1e-6, "repeats every 1.35 s")
        let late = Starburst.state(at: 0.48, delay: 0.48)
        XCTAssertEqual(late.opacity, 0.35, accuracy: 1e-6, "each dot starts its loop after its own delay")
    }

    func testStarburstEasing() {
        // CSS ease-in-out: halfway in time is halfway in value, slow at both ends.
        XCTAssertEqual(Starburst.easeInOut(0), 0, accuracy: 1e-6)
        XCTAssertEqual(Starburst.easeInOut(0.5), 0.5, accuracy: 1e-6)
        XCTAssertEqual(Starburst.easeInOut(1), 1, accuracy: 1e-6)
        XCTAssertLessThan(Starburst.easeInOut(0.1), 0.1)
        XCTAssertGreaterThan(Starburst.easeInOut(0.9), 0.9)
        let mid = Starburst.state(at: 0.45 * 1.35 / 2, delay: 0)
        XCTAssertEqual(mid.opacity, (0.35 + 1) / 2, accuracy: 1e-6)
        XCTAssertEqual(mid.scale, (0.75 + 1.15) / 2, accuracy: 1e-6)
    }

    func testStarburstColor() {
        let c = NSColor(Starburst.orange).usingColorSpace(.sRGB)!
        XCTAssertEqual(c.redComponent, 1, accuracy: 0.01)
        XCTAssertEqual(c.greenComponent, 0x7a / 255.0, accuracy: 0.01)
        XCTAssertEqual(c.blueComponent, 0x33 / 255.0, accuracy: 0.01)
    }
}

/// Top Shelf's checks, as written for its own --selftest; `check` reports through XCTest.
@MainActor
enum SelfTest {
    static func check(_ name: String, _ ok: Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ok, name, file: file, line: line)
    }

    static func shelfTests() {
        let g = ShelfNotchGeometry(screenWidth: 1512, leftWidth: 662, rightWidth: 662, topInset: 32, menuBarHeight: 37)
        check("notch: width is the gap between the two side areas", g.hasNotch && g.notchWidth == 188 && g.notchHeight == 32)
        let flat = ShelfNotchGeometry(screenWidth: 2560, leftWidth: nil, rightWidth: nil, topInset: 0, menuBarHeight: 25)
        check("no notch: a 200 pt capsule as tall as the menu bar", !flat.hasNotch && flat.notchWidth == 200 && flat.notchHeight == 25)
        let odd = ShelfNotchGeometry(screenWidth: 1000, leftWidth: 600, rightWidth: 600, topInset: 32, menuBarHeight: 24)
        check("nonsense side areas fall back to the capsule", !odd.hasNotch)

        let m = ShelfModel()
        m.open(.clipboard)
        check("open goes to the asked page", m.isOpen && m.page == .clipboard && !m.openedByHover)
        m.toggle(.clipboard)
        check("toggling the open page closes", !m.isOpen)
        m.open(.tray, byHover: true); m.toggle(.files)
        check("toggling another page switches to it", m.isOpen && m.page == .files && !m.openedByHover)
        check("open: Bartender's 611 pt width, as tall as the page plus the button bar",
              m.openSize == CGSize(width: 611, height: m.topInset + 106 + 12 + ShelfModel.barHeight + 12))
        check("closed with nothing going on: exactly the notch", m.collapsedSize.width == m.geometry.notchWidth)
        func agentPost(_ json: String) { _ = SelfTest.post(m.agents, json) }
        agentPost(#"{"session_id":"w","hook_event_name":"UserPromptSubmit","cwd":"/x/p"}"#)
        check("closed: a working session shows, with no music or meeting", m.hasBanners && m.agents.activeState == .working && m.agents.activeCount == 1)
        check("closed: Bartender's width, 37.5 pt a side plus a 4.5 pt flare (263 pt with a 179 pt notch)",
              m.collapsedSize.width == m.geometry.notchWidth + 84)
        agentPost(#"{"session_id":"n","hook_event_name":"Notification","notification_type":"permission_prompt","cwd":"/x/q"}"#)
        check("closed: waiting for John wins over working, and both count", m.agents.activeState == .attention && m.agents.activeCount == 2)
        agentPost(#"{"session_id":"n","hook_event_name":"Stop","cwd":"/x/q"}"#)
        agentPost(#"{"session_id":"w","hook_event_name":"Stop","cwd":"/x/p"}"#)
        check("closed: idle sessions do not count", m.agents.activeCount == 0 && !m.hasBanners)
        m.music.apply(["title": "Song", "playing": true])
        check("closed: music alone shows, same width", m.hasBanners && m.collapsedSize.width == m.geometry.notchWidth + 84)
    }
}

extension SelfTest {
    static func deviceTests() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let c = CallWatch(live: false, mic: FakeMics().control)
        var changes: [Bool] = []
        c.onChange = { changes.append($0) }
        c.toggleMute()
        check("calls: no mute without a call", !c.muted)
        c.update(app: "/Applications/FaceTime.app", mics: ["built-in"], now: t)
        c.update(app: "/Applications/FaceTime.app", mics: ["built-in"], now: t.addingTimeInterval(60))
        check("calls: the call keeps its first time", c.call == CallWatch.Call(app: "FaceTime", path: "/Applications/FaceTime.app", since: t))
        c.toggleMute()
        check("calls: mute", c.muted)
        c.update(app: nil)
        check("calls: the end clears the call and the mute, and each change is told once", c.call == nil && !c.muted && changes == [true, false])
        check("calls: the clock, with hours when needed", CallWatch.clock(724) == "12:04" && CallWatch.clock(3724) == "1:02:04")
        check("calls: a helper counts as its app, the system does not count",
              appOf("/Applications/Zoom.app/Contents/Helpers/A.app/Contents/MacOS/A") == "/Applications/Zoom.app"
              && CallWatch.isSystem("/usr/libexec/x") && !CallWatch.isSystem("/System/Applications/FaceTime.app"))
        check("calls: the system's helpers for FaceTime and Safari count as those apps, Siri's do not",
              CallWatch.recorder("/usr/libexec/avconferenced") == "/System/Applications/FaceTime.app"
              && CallWatch.recorder("/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.GPU.xpc/Contents/MacOS/com.apple.WebKit.GPU") == "/Applications/Safari.app"
              && CallWatch.recorder("/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd") == nil)

        let buds = BluetoothWatch.levels(raw: { ["batteryPercentLeft": 82, "batteryPercentRight": 80, "batteryPercentCase": 0, "batteryPercentSingle": 50][$0] })
        check("earbuds: left and right are read, a case that does not say (0) is left out",
              buds == [.init(label: "Left", percent: 82), .init(label: "Right", percent: 80)])
        check("earbuds: another device gives one level, or none",
              BluetoothWatch.levels(raw: { $0 == "batteryPercentSingle" ? 50 : nil }) == [.init(label: "Battery", percent: 50)]
              && BluetoothWatch.levels(raw: { _ in 255 }).isEmpty)
        check("earbuds: one level is the big number, several are rings",
              BluetoothWatch.alert(name: "Mouse", levels: [.init(label: "Battery", percent: 50)]).big == "50%"
              && BluetoothWatch.alert(name: "AirPods Pro", levels: buds).levels == buds)

        let m = MemoryWatch(live: false)
        check("memory sign: quiet on a normal day, unless set to always", !m.shows(.whenLow) && m.shows(.always) && !m.shows(.never))
        m.pressure = 2
        check("memory sign: shows when the Mac says memory is low, never when switched off", m.shows(.whenLow) && !m.shows(.never))
        check("memory: helpers add to their app, largest first",
              MemoryWatch.largest([("/A.app", 5), ("/B.app", 7), ("/A.app", 4)], count: 1) == [.init(path: "/A.app", name: "A", bytes: 9)])
        // 30 squeezed in all but the store only takes 6 in RAM: each app keeps its unsqueezed part plus a fifth of its squeezed part.
        let real = MemoryWatch.inRAM([("/A.app", 25, 20), ("/B.app", 12, 10), ("/C.app", 3, 0)], store: 6)
        check("memory: each app counts only what it holds in RAM, so they never add up to more than is used",
              real.map(\.bytes) == [9, 4, 3])
        check("memory: nothing squeezed leaves the figures as they are",
              MemoryWatch.inRAM([("/A.app", 8, 0)], store: 5).map(\.bytes) == [8])
    }

    /// Pretend microphones: each one's level, 0 when off. "fixed" can't be muted. No real microphone is touched.
    @MainActor final class FakeMics {
        nonisolated deinit {}
        var levels: [String: Double] = ["built-in": 0.6, "airpods": 0.8, "fixed": 1]
        var control: MicSwitch {
            MicSwitch(muted: { self.levels[$0].map { $0 <= 0 } },
                      mute: { m in
                          guard m != "fixed", let was = self.levels[m] else { return nil }
                          self.levels[m] = 0
                          return was
                      },
                      unmute: { m, level in
                          guard self.levels[m] != nil else { return false }
                          self.levels[m] = level
                          return true
                      })
        }
    }

    static func muteTests() {
        let zoom = "/Applications/zoom.us.app"
        let f = FakeMics()
        let c = CallWatch(live: false, mic: f.control)
        c.look(app: zoom, mics: ["built-in"]); c.toggleMute()
        let since = c.call?.since
        for _ in 1..<CallWatch.looksToEnd { c.look(app: nil) }
        check("mute: a short gap in the recording keeps the call and the mute", c.call != nil && c.muted && f.levels["built-in"] == 0)
        c.look(app: zoom, mics: ["built-in"])
        for _ in 1..<CallWatch.looksToEnd { c.look(app: nil) }
        check("mute: the count starts again after the app is back, and the clock runs on", c.call?.since == since && c.muted)
        c.look(app: nil)
        check("mute: several empty looks end the call and give the level back", c.call == nil && !c.muted && f.levels["built-in"] == 0.6)

        c.look(app: zoom, mics: ["built-in"]); c.toggleMute()
        c.look(app: zoom, mics: ["airpods"])
        check("mute: a microphone the call moves to is muted too", c.muted && f.levels["airpods"] == 0)
        c.toggleMute()
        check("mute: Unmute gives each microphone its own level back", !c.muted && f.levels["built-in"] == 0.6 && f.levels["airpods"] == 0.8)
        c.toggleMute()
        f.levels["airpods"] = 0.5
        c.look(app: zoom, mics: ["airpods"])
        check("mute: turned on again somewhere else, it shows as on and stays on", !c.muted && f.levels["airpods"] == 0.5)
        c.update(app: nil)

        c.look(app: zoom, mics: ["built-in", "fixed"]); c.toggleMute()
        check("mute: one of its microphones can't be muted, so it does not say muted and none is left off", !c.muted && f.levels["built-in"] == 0.6)
        c.update(app: nil)

        c.look(app: zoom, mics: ["airpods"]); c.toggleMute()
        f.levels["airpods"] = nil
        c.update(app: nil)
        f.levels["airpods"] = 0
        c.look(app: nil)
        check("mute: earbuds that were away at the end come back on when they return", (f.levels["airpods"] ?? 0) > 0)

        f.levels["built-in"] = 0.6
        c.look(app: zoom, mics: ["built-in"]); c.toggleMute()
        let relaunched = CallWatch(live: false, mic: f.control)   // as after a crash: the first one never ended its call
        relaunched.look(app: nil)
        check("mute: a microphone a crash left off is back on at the next launch", f.levels["built-in"] == 0.6)
    }

    static func focusTests() {
        let m = ShelfModel(), f = m.focus
        let t = Date()
        check("focus: 25 and 5 minutes to start with", f.workMinutes == 25 && f.breakMinutes == 5 && f.pauseMusic && !f.isOn)
        m.music.apply(["title": "Song", "playing": true])
        f.start(now: t)
        check("focus: a round runs", f.inWork && f.round == 1 && f.left(at: t) == 1500)
        m.show(IslandAlert(kind: .plugged, title: "Charging", status: "", big: ""))
        check("focus: other alerts stay quiet in a work round", m.alert == nil)
        m.show(IslandAlert(kind: .battery, title: "Battery low", status: "", big: "5%"))
        check("focus: a low battery still gets through", m.alert?.kind == .battery)
        m.dismissAlert()
        f.pause(now: t.addingTimeInterval(300))
        check("focus: paused keeps the time left", f.isOn && !f.isRunning && f.left() == 1200)
        f.start(now: t)
        f.tick(now: t.addingTimeInterval(1199))
        check("focus: not over a second early", f.phase == .work)
        f.tick(now: t.addingTimeInterval(1200))
        check("focus: the break begins, with its alert and the music paused",
              f.phase == .rest && m.focusPausedMusic && m.alert?.title == "Break time" && m.alert?.status == "Music paused")
        m.music.apply(["title": "Song", "playing": false])
        f.skip(now: t)
        check("focus: back to work, music on again", f.phase == .work && f.round == 2 && !m.focusPausedMusic && m.alert?.title == "Back to work")
        for _ in 0..<5 { f.skip(now: t) }
        check("focus: round four's break is the last", f.phase == .rest && f.round == 4)
        f.skip(now: t)
        check("focus: then it stops and says so", !f.isOn && m.alert?.title == "Focus done")
        f.pauseMusic = false; f.workMinutes = 50
        let again = FocusTimer()
        check("focus: settings are kept", !again.pauseMusic && again.workMinutes == 50)
        m.music.apply(["title": "Song", "playing": true])
        f.start(now: t); f.skip(now: t)
        check("focus: the music switch off leaves the music alone", !m.focusPausedMusic)
        m.resetFocus(); m.dismissAlert()

        let commands = Pipe()
        m.music.input = commands.fileHandleForWriting
        f.pauseMusic = true
        f.start(now: t); f.skip(now: t); f.skip(now: t)   // the player has not reported the pause yet
        check("focus: a break skipped at once plays the music again", !m.focusPausedMusic)
        f.skip(now: t)
        m.calls.update(app: "/Applications/FaceTime.app")
        f.skip(now: t)
        m.calls.update(app: nil)
        f.skip(now: t); m.resetFocus()
        m.music.input = nil
        try? commands.fileHandleForWriting.close()
        let sent = String(decoding: commands.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").joined(separator: " ")
        check("focus: pause and play, pause and no play in a call, pause and play on starting over", sent == "1 0 1 1 0")

        f.start(now: t); f.pause(now: t); f.skip(now: t)
        check("focus: skipping while paused stays paused", f.phase == .rest && f.isOn && !f.isRunning && f.left() == 300)
        m.showFocus = false
        check("focus: taking its page off the island stops the timer", !f.isOn && !m.focusPausedMusic)
        m.dismissAlert()
        check("focus: long times show hours", FocusTimer.clock(5400) == "1:30:00" && FocusTimer.clock(59.2) == "1:00")
    }

    static func petTests() {
        let art = PetArt.shared
        check("pet: eleven animals, each with its moods and two games", art.animals.count == 11 && art.animals.allSatisfy { a in
            a.games.count == 2 && ["asleep", "awake", "dance", "cheer", "sulk"].allSatisfy { a.scenes[$0]?.isEmpty == false }
        })
        let dots = PetArt.columns * PetArt.rows
        for a in art.animals {
            let steps: [PetArt.Step] = a.scenes.values.flatMap { $0 }
            check("pet: every drawing of the \(a.name) is whole", (a.frames + a.toys).allSatisfy { $0.count == dots })
            check("pet: every step of the \(a.name) points at a drawing that is there",
                  steps.allSatisfy { a.frames.indices.contains($0.frame) && ($0.toy < 0 || a.toys.indices.contains($0.toy)) })
        }
        let steps = [PetArt.Step(time: 10, frame: 0, toy: -1, toyX: 0, toyY: 0), .init(time: 20, frame: 1, toy: -1, toyX: 0, toyY: 0)]
        check("pet: scenes begin again, falling asleep does not",
              PetArt.step(steps, at: 0.05)?.frame == 0 && PetArt.step(steps, at: 0.15)?.frame == 1 && PetArt.step(steps, at: 0.35)?.frame == 0
              && PetArt.step(steps, at: 0.35, once: true)?.frame == 1)

        let m = ShelfModel()
        let later = Date().addingTimeInterval(46 * 60)
        m.petCheck(now: later)
        check("pet: none until one is chosen", m.alert == nil && m.collapsedSize.width == m.geometry.notchWidth)
        m.pet.animal = "Otter"; m.pet.name = "Mango"
        m.petCheck(now: Date().addingTimeInterval(44 * 60))
        check("pet: not before 45 minutes", m.alert == nil)
        m.calls.update(app: "/Applications/FaceTime.app"); m.petCheck(now: later)
        check("pet: never in a call", m.alert == nil)
        m.calls.update(app: nil)
        m.focus.start(); m.petCheck(now: later)
        check("pet: never in a focus round", m.alert == nil)
        m.focus.reset()
        m.isFullscreen = true; m.petCheck(now: later)
        check("pet: never over a fullscreen app", m.alert == nil)
        m.isFullscreen = false
        m.open(.files); m.petCheck(now: later)
        check("pet: never while the island is open", m.alert == nil)
        m.close()
        m.pet.popUps = false; m.petCheck(now: later)
        check("pet: never when switched off", m.alert == nil)
        m.pet.popUps = true; m.petCheck(now: later)
        check("pet: says hi by name, with one of its games",
              m.alert?.kind == .pet && m.alert?.title == "Mango" && art.animal("Otter")?.games.contains(m.pet.game ?? "") == true)
        m.calls.update(app: "/Applications/FaceTime.app")
        check("pet: a call that begins sends it home", m.alert == nil)
        m.calls.update(app: nil)
        m.petCheck(now: later.addingTimeInterval(60))
        check("pet: and it waits its time again", m.alert == nil)
        check("pet: stays as long as its game", m.pet.startPopUp(now: later) == PetArt.seconds(art.animal("Otter")!.scenes[m.pet.game!]!))

        check("pet: sleeps, wakes and dances", m.pet.mood(music: false, busy: false) == .asleep && m.pet.mood(music: false, busy: true) == .awake
              && m.pet.mood(music: true, busy: true) == .dance)
        m.agents.onBuild?(.init(command: "npm test", code: 1, seconds: 3, folder: "x"))
        check("pet: sulks when a build fails", m.pet.mood(music: true, busy: true) == .sulk)
        m.agents.onBuild?(.init(command: "npm test", code: 0, seconds: 3, folder: "x"))
        check("pet: cheers when one passes", m.pet.mood(music: true, busy: true) == .cheer)
        m.dismissAlert()
    }

    /// An add-ons folder with one add-on that prints `card`.
    static func addOn(in folder: URL, _ id: String, command: [String], interval: Int = 60) {
        let dir = folder.appendingPathComponent(id)
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try! JSONSerialization.data(withJSONObject: ["name": id.capitalized, "command": command, "interval": interval]).write(to: dir.appendingPathComponent("plugin.json"))
    }

    static func addOnTests() {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        func manifest(_ json: String) -> AddOns.AddOn { AddOns.manifest(Data(json.utf8), dir: d.appendingPathComponent("store")) }
        let a = manifest(#"{"name":"Store","command":{"windows":["python"],"macos":["python3","my file.py"]},"interval":1,"settings":[{"id":"days","type":"number","default":3},{"id":"key","type":"secret","default":"x"}]}"#)
        check("add-ons: name, the Mac's own command, the shortest interval, settings without secrets",
              a.name == "Store" && a.command == ["python3", "my file.py"] && a.interval == 5 && a.settings == #"{"days":3}"#)
        check("add-ons: the command is shown exactly", AddOns.shown(a.command!) == #"python3 "my file.py""#)
        let b = manifest(#"{"command":{"windows":["python"]}}"#)
        check("add-ons: none for the Mac, the folder's name, once a minute", b.command == nil && b.name == "store" && b.interval == 60)
        check("add-ons: a broken plugin.json has no command", manifest("oops").command == nil)
        let c = AddOns.card(Data(##"{"title":"3 sales","color":"#30d158","icon":"star","boxes":[{"value":"12","label":"Week"}],"actions":[{"id":"o","label":"Open"}],"live":true}"##.utf8))
        check("add-ons: a card is read, unknown fields ignored", c?.title == "3 sales" && c?.symbol == "star.fill" && c?.boxes?.first?.value == "12" && c?.actions?.first?.id == "o")
        check("add-ons: anything else is no card", AddOns.card(Data("hello".utf8)) == nil && AddOns.card(Data()) == nil)

        addOn(in: d, "store", command: ["/bin/sh", "-c", #"echo "{\"title\":\"$SKYLIGHT_PLUGIN_ID $SKYLIGHT_ACTION\"}""#])
        let list = AddOns(folder: d, live: false)
        list.reload()
        check("add-ons: found, and off until turned on", list.list.map(\.id) == ["store"] && !list.anyOn && list.shown.isEmpty)
        list.setOn(list.list[0], true)
        wait(8) { list.list[0].card != nil }
        check("add-ons: turned on, it runs and its card shows", list.anyOn && list.shown.first?.card?.title == "store ")
        list.run(list.list[0], action: "go")
        wait(8) { list.list[0].card?.title == "store go" }
        check("add-ons: a button's id reaches the program", list.list[0].card?.title == "store go")
        check("add-ons: stays on after a relaunch", { let l = AddOns(folder: d, live: false); l.reload(); return l.anyOn }())
        addOn(in: d, "store", command: ["/bin/sh", "other.sh"])
        list.reload()
        check("add-ons: a changed command turns it off again", !list.anyOn)
        check("add-ons: a program that fails says so", { if case .failure = AddOns.execute(["/usr/bin/false"], in: d, id: "x", settings: "{}", action: nil) { return true }; return false }())
    }

    static func addOnRunTests() {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        func failure(_ command: [String]) -> String? {
            if case .failure(let e) = AddOns.execute(command, in: d, id: "x", settings: "{}", action: nil) { return e.message }
            return nil
        }
        check("add-ons: stopped after 64 KB", failure(["/usr/bin/yes"]) == "It printed more than 64 KB")
        let began = Date()
        let late = failure(["/bin/sh", "-c", "/bin/sleep 40 & echo $! > child; wait"])
        check("add-ons: stopped after 10 seconds, also when a program it started hangs", late == "It took more than 10 seconds" && Date().timeIntervalSince(began) < 20)
        let child = (try? String(contentsOf: d.appendingPathComponent("child"), encoding: .utf8)).flatMap { pid_t($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        wait(5) { child.map { kill($0, 0) != 0 } ?? true }
        check("add-ons: and that program is stopped too", child.map { kill($0, 0) != 0 } == true)

        let folder = d.appendingPathComponent("add-ons")
        addOn(in: folder, "slow", command: ["/bin/sh", "-c", #"echo "run$SKYLIGHT_ACTION" >> runs; sleep 1; [ -n "$SKYLIGHT_ACTION" ] || echo '{"title":"card"}'"#])
        let list = AddOns(folder: folder, live: false)
        func runs() -> [String] {
            ((try? String(contentsOf: folder.appendingPathComponent("slow/runs"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        }
        list.reload()
        list.enabled = { false }
        list.setOn(list.list[0], true)
        wait(1) { !runs().isEmpty }
        check("add-ons: none runs while its page is hidden", runs().isEmpty)
        list.enabled = { true }
        list.run(list.list[0])
        list.run(list.list[0], action: "go")   // clicked while the first run is on
        wait(15) { runs().count == 3 }
        check("add-ons: a click during a run waits for it, and a button that prints nothing brings a fresh card",
              runs() == ["run", "rungo", "run"] && list.list[0].problem == nil && list.list[0].card?.title == "card")

        let elsewhere = d.appendingPathComponent("elsewhere")
        addOn(in: elsewhere, "linked", command: ["/usr/bin/true"])
        try? FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("linked"), withDestinationURL: elsewhere.appendingPathComponent("linked"))
        list.reload()
        check("add-ons: a link to a folder is found", list.list.map(\.id) == ["linked", "slow"])
        wait(2) { false }   // lets the last run finish before its folder goes
    }

    static func pagesTests() {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let m = ShelfModel(folder: d)
        let usual: [Page] = [.tray, .calendar, .files, .clipboard, .agents]
        check("pages: Focus and Memory join, Call and Add-ons wait for a reason", m.pages == usual + [.focus, .memory])
        m.showFocus = false; m.showMemory = false
        check("pages: Settings hides them", m.pages == usual && ShelfModel().pages == usual)
        addOn(in: d.appendingPathComponent("add-ons"), "store", command: ["/usr/bin/true"])
        m.addOns.reload()
        check("pages: an add-on that is off brings no page", m.pages == usual)
        m.addOns.setOn(m.addOns.list[0], true)
        check("pages: one that is on does", m.pages == usual + [.addOns])
        m.showAddOns = false
        check("pages: unless Settings hides it", m.pages == usual)

        let bare = m.geometry.notchWidth
        check("signs: none, so exactly the notch", m.collapsedSize.width == bare)
        m.calls.update(app: "/Applications/FaceTime.app")
        let withCall = m.collapsedSize.width
        m.focus.start()
        check("signs: a call and the focus time widen the island", m.leftSigns == [.call, .focus] && withCall > bare && m.collapsedSize.width > withCall)
        m.memorySign = .always; m.pet.animal = "Fox"
        check("signs: memory and the pet sit on the right", m.rightSigns == [.memory, .pet])
        m.style = .floating
        let floating = m.collapsedSize.width
        m.pet.animal = nil
        check("signs: the floating pill makes room too", floating > m.collapsedSize.width && m.collapsedSize.height == 36)
        m.focus.reset()
        check("pages: Call shows in a call, and a click opens it", m.pages.first == .call && m.clickPage == .call && m.homePage == .call)
        m.open(.call)
        m.calls.update(app: nil)
        check("pages: when the call ends its page gives way to Music", m.page == .tray && !m.pages.contains(.call) && m.clickPage == .tray)
        m.calls.update(app: "/Applications/FaceTime.app"); m.callsOn = false
        check("calls: the switch off ends it at once", m.calls.call == nil)
    }

    static func musicTests() {
        let m = NowPlaying(resources: nil)
        let png = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        let art = NSBitmapImageRep(data: png.tiffRepresentation!)!.representation(using: .png, properties: [:])!.base64EncodedString()
        m.apply(["title": "Song", "artist": "Artist", "playing": true, "bundle": "com.spotify.client", "art": art])
        check("music: a helper line fills the card", m.hasTrack && m.isPlaying && m.artist == "Artist" && m.playerID == "com.spotify.client" && m.artwork != nil)
        m.apply(["title": "Song", "playing": false])
        check("music: a pause and a missing picture clear both", !m.isPlaying && m.artwork == nil && m.artist == nil)
        m.apply(["error": "missing MRMediaRemoteSendCommand"])
        check("music: a helper error marks controls unavailable", !m.available)
        check("music: without the helper files the service says unavailable",
              !NowPlaying(resources: URL(fileURLWithPath: "/nonexistent")).available)

        let at = Date(timeIntervalSince1970: 1_800_000_000)
        m.apply(["title": "Song", "playing": true, "duration": 200.0, "elapsed": 50.0, "at": at.timeIntervalSince1970, "rate": 1.0])
        check("music: position runs on from the report while playing", m.position(at: at.addingTimeInterval(10)) == 60)
        check("music: position never passes the song's end", m.position(at: at.addingTimeInterval(500)) == 200)
        m.apply(["title": "Song", "playing": false, "duration": 200.0, "elapsed": 50.0, "at": at.timeIntervalSince1970, "rate": 0.0])
        check("music: position stands still while paused", m.position(at: at.addingTimeInterval(10)) == 50)
        m.seek(to: 500)
        check("music: a jump past the end stops at the end", m.elapsed == 200)
        m.apply(["title": "Song", "playing": true])
        check("music: a player with no length reports no position", m.position() == nil && m.duration == nil)

        let lrc = "[ar: Someone]\n[00:01.50] first line\n[00:04.00][01:00.00] chorus\n[00:07.25]\n"
        let lines = Lyrics.parse(lrc: lrc)
        check("lyrics: timed lines are read in time order, a repeated line at each of its times",
              lines.map(\.time) == [1.5, 4, 7.25, 60] && lines.map(\.text) == ["first line", "chorus", "", "chorus"])
        check("lyrics: the line being sung is lit, none before the first", Lyrics.current(lines, at: 0.5) == nil && Lyrics.current(lines, at: 5) == 1)
        check("lyrics: a reply with only plain lyrics gives no lines",
              Lyrics.parse(json: Data(#"{"plainLyrics":"words","syncedLyrics":null}"#.utf8)).isEmpty)
        let url = Lyrics.url(title: "Harbor Lights", artist: "The Tidewater", album: nil, duration: 201.6)?.absoluteString ?? ""
        check("lyrics: the lookup asks by song, artist and whole seconds", url.contains("track_name=Harbor%20Lights") && url.contains("duration=202"))
    }

    static func calendarWeatherTests() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func ev(_ t: String, _ s: Double, _ e: Double) -> CalendarService.Event {
            .init(title: t, start: now.addingTimeInterval(s * 60), end: now.addingTimeInterval(e * 60))
        }
        let list = [ev("Later", 90, 120), ev("Done", -60, -1), ev("Soon", 11, 41)]
        check("calendar: picks the next event, skipping finished ones", CalendarService.pick(list, now: now)?.title == "Soon")
        check("calendar: an event under way wins", CalendarService.pick(list + [ev("Now", -5, 25)], now: now)?.title == "Now")
        check("calendar: nothing left today", CalendarService.pick([ev("Done", -60, -1)], now: now) == nil)
        check("calendar: in 11 minutes", CalendarService.when(ev("Soon", 11, 41), now: now) == "in 11 minutes")
        check("calendar: in 1 minute (rounded up, singular)", CalendarService.when(ev("x", 0.5, 30), now: now) == "in 1 minute")
        check("calendar: an hour or more away shows the time", CalendarService.when(ev("x", 90, 120), now: now).hasPrefix("at "))
        check("calendar: under way says now", CalendarService.when(ev("x", -5, 25), now: now).hasPrefix("now, until"))

        let w = WeatherService.parse(Data(#"{"current":{"time":"2026-10-16T15:00","temperature_2m":24.1,"weather_code":2}}"#.utf8))
        check("weather: reads Open-Meteo's answer", w?.0.value == 24.1 && w?.1 == 2)
        check("weather: a broken answer is ignored", WeatherService.parse(Data("{}".utf8)) == nil)
        check("weather: code 2 is partly cloudy, unknown codes say Weather", WeatherService.describe(2) == "Partly cloudy" && WeatherService.describe(1234) == "Weather")
        let found = WeatherService.parsePlaces(Data(#"{"results":[{"name":"Tamarindo","admin1":"Guanacaste Province","country":"Costa Rica","latitude":10.29913,"longitude":-85.84107},{"name":"Nowhere","latitude":1,"longitude":2}],"generationtime_ms":0.5}"#.utf8))
        check("weather search: reads city, region and country", found?.first?.label == "Tamarindo, Guanacaste Province, Costa Rica" && found?.last?.label == "Nowhere")
        check("weather search: no results is an empty list, a broken answer is nil",
              WeatherService.parsePlaces(Data(#"{"generationtime_ms":0.3}"#.utf8))?.isEmpty == true && WeatherService.parsePlaces(Data("oops".utf8)) == nil)
        check("weather search: the name is sent safely", WeatherService.searchURL("San José & co")?.absoluteString.contains("name=San%20Jos%C3%A9%20%26%20co") == true)
        let ws = WeatherService(live: false)
        check("weather: current location is the default", ws.source == .current && ws.chosen == nil)
        check("weather: with no place chosen it says to choose one", CalendarCard.weatherNote({ ws.source = .place; return ws }()) == "Choose a place in Settings for the weather.")
        ws.chosen = found?.first
        let again = WeatherService(live: false)
        check("weather: the picked place is kept after a relaunch", again.source == .place && again.chosen?.name == "Tamarindo" && again.chosen?.country == "Costa Rica")
        check("weather: it uses the picked place's coordinates", again.target.map { $0.latitude == 10.29913 && $0.longitude == -85.84107 } == true
              && WeatherService.forecastURL(again.target!.latitude, again.target!.longitude)?.absoluteString.contains("latitude=10.299&longitude=-85.841") == true)
        again.source = .current; again.locationOff = true
        check("weather: location off says so and points to choosing a place", CalendarCard.weatherNote(again) == "Location is off. Choose a place in Settings.")
        again.locationOff = false; again.offline = true
        check("weather: no connection says so", CalendarCard.weatherNote(again) == "No weather: no internet connection.")
        for k in ["weatherSource", "weatherPlace"] { TopShelfDefaults.store.removeObject(forKey: k) }
    }
}

extension SelfTest {
    static func soundTests() {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let a = Agents(dir: d, live: false)
        var heard: [Agents.Sound] = []
        a.onSound = { heard.append($0) }
        let t0 = Date()
        func send(_ json: String, at seconds: Double = 0) {
            let body = Data(json.utf8)
            let raw = "POST /event HTTP/1.1\r\nX-Top-Shelf-Token: \(a.token)\r\nContent-Length: \(body.count)\r\n\r\n"
            if case .complete(let req) = Agents.parse(Data(raw.utf8) + body) { _ = a.handle(req, now: t0.addingTimeInterval(seconds)) }
        }
        func heardNow() -> [Agents.Sound] { defer { heard = [] }; return heard }

        // Questions
        send(#"{"session_id":"c","hook_event_name":"UserPromptSubmit","cwd":"/x/p"}"#)
        send(#"{"session_id":"c","hook_event_name":"PermissionRequest","tool_name":"Bash","cwd":"/x/p"}"#, at: 1)
        check("sounds: a permission prompt plays the question sound at once", heardNow() == [.question])
        send(#"{"session_id":"c","hook_event_name":"PermissionRequest","tool_name":"Edit","cwd":"/x/p"}"#, at: 3)
        check("sounds: a second question within a few seconds stays quiet", heardNow().isEmpty)
        send(#"{"session_id":"c","hook_event_name":"Notification","notification_type":"permission_prompt","cwd":"/x/p"}"#, at: 9)
        check("sounds: the delayed 'needs you' notice for the same prompt plays nothing", heardNow().isEmpty)
        send(#"{"session_id":"c","hook_event_name":"PostToolUse","tool_name":"Bash","cwd":"/x/p"}"#, at: 10)
        check("sounds: answering plays nothing", heardNow().isEmpty)
        send(#"{"session_id":"c","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","cwd":"/x/p"}"#, at: 15)
        check("sounds: Claude's multiple-choice question plays, once the gap has passed", heardNow() == [.question])
        send(#"{"session_id":"e","hook_event_name":"PreToolUse","tool_name":"Bash","cwd":"/x/p"}"#)
        send(#"{"session_id":"e","hook_event_name":"Notification","notification_type":"elicitation_dialog","cwd":"/x/p"}"#)
        check("sounds: other tools are quiet; a connected tool's form plays", heardNow() == [.question])
        send(#"{"session_id":"c","hook_event_name":"PermissionRequest","agent_id":"h1","agent_type":"Explore","tool_name":"Bash","cwd":"/x/p"}"#, at: 30)
        check("sounds: a helper's question stays quiet", heardNow().isEmpty)

        // Finished
        send(#"{"session_id":"c","hook_event_name":"Stop","cwd":"/x/p"}"#, at: 31)
        check("sounds: a main chat finishing plays the finished sound", heardNow() == [.finished])
        send(#"{"session_id":"c","hook_event_name":"Stop","cwd":"/x/p"}"#, at: 32)
        send(#"{"session_id":"c","hook_event_name":"Notification","notification_type":"idle_prompt","cwd":"/x/p"}"#, at: 90)
        check("sounds: at most once per message, and the idle notice is quiet", heardNow().isEmpty)
        send(#"{"session_id":"c","hook_event_name":"UserPromptSubmit","cwd":"/x/p"}"#, at: 100)
        send(#"{"session_id":"c","hook_event_name":"SubagentStart","agent_id":"h2","agent_type":"general-purpose","cwd":"/x/p"}"#, at: 101)
        send(#"{"session_id":"c","hook_event_name":"Stop","cwd":"/x/p","background_tasks":[{"id":"t","type":"subagent","status":"running"}]}"#, at: 102)
        send(#"{"session_id":"c","hook_event_name":"Stop","agent_id":"h2","cwd":"/x/p"}"#, at: 103)
        send(#"{"session_id":"c","hook_event_name":"SubagentStop","agent_id":"h2","agent_type":"general-purpose","cwd":"/x/p"}"#, at: 104)
        check("sounds: quiet while its helpers work, and helpers' own events are quiet", heardNow().isEmpty)
        send(#"{"session_id":"c","hook_event_name":"Stop","cwd":"/x/p","background_tasks":[{"id":"t","type":"subagent","status":"in_progress"},{"id":"s","type":"shell","status":"running"}]}"#, at: 104.5)
        check("sounds: any unfinished helper holds it back; a background shell does not count as a helper", heardNow().isEmpty)
        send(#"{"session_id":"c","hook_event_name":"PostToolUse","tool_name":"Read","cwd":"/x/p"}"#, at: 105)
        send(#"{"session_id":"c","hook_event_name":"Stop","cwd":"/x/p","background_tasks":[]}"#, at: 106)
        check("sounds: plays once when the chat's reply after its last helper is done", heardNow() == [.finished])
        Agents.finishFallbackDelay = 0.2
        send(#"{"session_id":"c","hook_event_name":"UserPromptSubmit","cwd":"/x/p"}"#, at: 200)
        send(#"{"session_id":"c","hook_event_name":"SubagentStart","agent_id":"h3","agent_type":"Explore","cwd":"/x/p"}"#, at: 201)
        send(#"{"session_id":"c","hook_event_name":"Stop","cwd":"/x/p"}"#, at: 202)
        send(#"{"session_id":"c","hook_event_name":"SubagentStop","agent_id":"h3","agent_type":"Explore","cwd":"/x/p"}"#, at: 203)
        wait(1) { !heard.isEmpty }
        check("sounds: if the chat stays quiet after its last helper, it plays anyway (once)", heardNow() == [.finished])
        Agents.finishFallbackDelay = 30

        // One-off background runs (claude -p, scripts, tests) are not John's chats
        func sendAs(_ entry: String, _ json: String, at seconds: Double) {
            let body = Data(json.utf8)
            let raw = "POST /event HTTP/1.1\r\nX-Top-Shelf-Token: \(a.token)\r\nX-Claude-Entrypoint: \(entry)\r\nContent-Length: \(body.count)\r\n\r\n"
            if case .complete(let req) = Agents.parse(Data(raw.utf8) + body) { _ = a.handle(req, now: t0.addingTimeInterval(seconds)) }
        }
        sendAs("sdk-cli", #"{"session_id":"bg","hook_event_name":"UserPromptSubmit","cwd":"/x/p"}"#, at: 300)
        sendAs("sdk-cli", #"{"session_id":"bg","hook_event_name":"PermissionRequest","tool_name":"Write","cwd":"/x/p"}"#, at: 301)
        sendAs("sdk-cli", #"{"session_id":"bg","hook_event_name":"Stop","cwd":"/x/p","background_tasks":[]}"#, at: 302)
        check("sounds: one-off background runs make no sound", heardNow().isEmpty)
        sendAs("cli", #"{"session_id":"chat","hook_event_name":"Stop","cwd":"/x/p","background_tasks":[]}"#, at: 303)
        check("sounds: a chat window still does", heardNow() == [.finished])

        // The list and the saved choices
        let own = d.appendingPathComponent("Sounds")
        try? FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try? Data("not a real sound".utf8).write(to: own.appendingPathComponent("Doorbell.aiff"))
        try? Data("another".utf8).write(to: own.appendingPathComponent("Doorbell.wav"))   // same name twice: listed once
        try? FileManager.default.copyItem(at: AlertSounds.systemFolder.appendingPathComponent("Sosumi.aiff"),
                                          to: own.appendingPathComponent("cmux-system-notification-sound-Sosumi.aiff"))
        let list = AlertSounds.all(userFolder: own)
        check("sound list: 14 built-in under their System Settings names plus Doorbell, the copy of Sosumi left out, in order",
              list.count == 15 && list.map(\.name).prefix(5) == ["Boop", "Breeze", "Bubble", "Crystal", "Doorbell"]
              && !list.contains { $0.name.hasPrefix("cmux") } && list.first { $0.name == "Crystal" }?.file == "Glass")
        check("sound list: every built-in sound exists on this Mac", AlertSounds.builtIn.keys.allSatisfy { NSSound(named: NSSound.Name($0)) != nil })
        let m = ShelfModel()
        check("sounds: defaults are on, Crystal and Heroine", m.soundFile(.question) == "Glass" && m.soundFile(.finished) == "Hero")
        m.questionSoundOn = false; m.finishedSound = "Ping"
        let m2 = ShelfModel()
        check("sounds: choices are kept after a relaunch, and off means silent", m2.soundFile(.question) == nil && m2.soundFile(.finished) == "Ping")
        for k in ["questionSoundOn", "questionSound", "finishedSoundOn", "finishedSound"] { TopShelfDefaults.store.removeObject(forKey: k) }
    }


    static func settingsTests() {
        let m = ShelfModel()
        check("settings: defaults are Both, 0.3 s, 0.5 s, 1 day, 1 week, menu bar icon on",
              m.openMode == .both && m.hoverDelay == 0.3 && m.hoverCloseDelay == 0.5 && m.keepFilesFor == 86400 && m.keepClipsFor == 604800 && m.showMenuBarIcon)
        var iconCalls = 0
        m.menuBarIconChanged = { iconCalls += 1 }
        m.showMenuBarIcon = false
        check("settings: turning the menu bar icon off applies at once and is kept", iconCalls == 1 && !ShelfModel().showMenuBarIcon)
        m.openMode = .click; m.hoverDelay = 0.2; m.hoverCloseDelay = 0.3; m.keepFilesFor = 3600; m.keepClipsFor = 86400
        let again = ShelfModel()
        check("settings: kept after a relaunch", again.openMode == .click && again.hoverDelay == 0.2 && again.hoverCloseDelay == 0.3
              && again.keepFilesFor == 3600 && again.keepClipsFor == 86400 && again.files.keepFor == 3600 && again.clipboard.keepFor == 86400)

        let hover = HoverLogic(model: m)
        hover.moved(inNotch: true)
        wait(0.6) { m.isOpen }
        check("settings: in Click mode hovering never opens the shelf", !m.isOpen)
        m.open(.tray)   // a click opening
        hover.left()
        wait(0.1) { !m.isOpen }
        let clickClosedEarly = !m.isOpen
        wait(1) { !m.isOpen }
        check("settings: in Click mode it closes after the 0.3 s close delay once the pointer leaves", !clickClosedEarly && !m.isOpen)
        m.openMode = .both
        m.open(.tray)
        hover.left()
        wait(0.6) { !m.isOpen }
        check("settings: in Both mode a click opening stays after the pointer leaves", m.isOpen)
        m.close(); hover.moved(inNotch: false)   // pointer away, ready to hover again
        m.openMode = .click
        m.open(.tray); hover.left(); m.close(); hover.closed(pointerInNotch: false)   // closed by hand while a close was pending
        m.open(.tray)
        wait(0.6) { !m.isOpen }
        check("settings: a close pending from before does not shut the next opening", m.isOpen)
        m.close(); hover.closed(pointerInNotch: false); m.openMode = .both; hover.moved(inNotch: false)   // re-arm in a mode where hover counts
        hover.moved(inNotch: true)
        wait(0.05) { m.isOpen }
        let openedEarly = m.isOpen
        wait(1) { m.isOpen }
        check("settings: the 0.2 s open delay is honoured (closed at 0.05 s, open after)", !openedEarly && m.isOpen && m.openedByHover)
        hover.left()
        wait(0.1) { !m.isOpen }
        let closedEarly = !m.isOpen
        wait(1) { !m.isOpen }
        check("settings: the 0.3 s close delay is honoured (open at 0.1 s, closed after)", !closedEarly && !m.isOpen)
        m.open(.tray); m.close(); hover.closed(pointerInNotch: true)   // closed by a click while the pointer stays on the notch
        hover.moved(inNotch: true)
        wait(0.5) { m.isOpen }
        check("settings: closing with the pointer still on the notch does not reopen it", !m.isOpen)
        // John's report: after the shelf closes because the pointer left, hovering again must open it (no move away from the notch is seen)
        hover.left()   // the pointer leaves, re-arming for the setup below
        hover.moved(inNotch: true)
        wait(1) { m.isOpen }
        hover.left()
        wait(1.5) { !m.isOpen }
        m.close(); hover.closed(pointerInNotch: false)   // what the window reports when the hover close fires with the pointer away
        hover.moved(inNotch: true)   // straight back onto the notch
        wait(1) { m.isOpen }
        check("hover: after closing because the pointer left, hovering the notch again opens it", m.isOpen && m.openedByHover)
        m.close(); hover.closed(pointerInNotch: true)
        hover.moved(inNotch: true)
        wait(0.6) { m.isOpen }
        check("hover: closing with the pointer on the notch still waits for it to leave", !m.isOpen)
        hover.left()

        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let f = d.appendingPathComponent("kept.txt")
        FileManager.default.createFile(atPath: f.path, contents: Data())
        m.files.add([f], now: Date().addingTimeInterval(-2 * 3600))
        m.keepFilesFor = 3600
        check("settings: 1 hour drops a file dropped 2 hours ago", m.files.items.isEmpty)
        m.files.add([f], now: Date().addingTimeInterval(-400 * 86400))
        m.keepFilesFor = 0
        check("settings: Until removed keeps even a year-old file", m.files.items.count == 1 && m.files.keepFor == nil)
        m.keepFilesFor = 604800
        check("settings: switching to 1 week applies at once", m.files.items.isEmpty)
        let old = ClipboardHistory.Clip(kind: .text, text: "old", key: "old", last: Date().addingTimeInterval(-2 * 86400))
        m.clipboard.add(old)
        m.keepClipsFor = 2592000
        check("settings: 1 month keeps a 2-day-old clip", m.clipboard.clips.contains { $0.key == "old" })
        m.keepClipsFor = 86400
        check("settings: 1 day drops it at once", !m.clipboard.clips.contains { $0.key == "old" })
        m.keepClipsMax = 5000
        check("settings: Keep up to 5,000 reaches the history and is saved", m.clipboard.maxClips == 5000 && ShelfModel().keepClipsMax == 5000)
            }

    static func tempDir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("topshelf-test-\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// Lets main-queue work (listener, text recognition) run, up to `seconds`, until `done` is true.
    static func wait(_ seconds: Double, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end {
            _ = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { _ in }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    static func filesTests() {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let urls = (1...8).map { d.appendingPathComponent("f\($0).txt") }
        for u in urls { FileManager.default.createFile(atPath: u.path, contents: Data("x".utf8)) }
        let store = d.appendingPathComponent("files.json")
        let t = FilesTray(store: store)
        let refused = t.add(Array(urls.prefix(7)))
        check("files: six fit, the seventh is refused", t.items.count == 6 && refused == 1)
        t.add([urls[0]])
        check("files: adding a file again moves it to the front, no duplicate", t.items.count == 6 && t.items.first?.path == urls[0].path)
        t.remove(t.items[0])
        check("files: removed after a drag out", t.items.count == 5 && !t.items.contains { $0.path == urls[0].path })
        check("files: the tray survives a restart", FilesTray(store: store).items.count == 5)
        check("files: saved for John's account only", (try? FileManager.default.attributesOfItem(atPath: store.path)[.posixPermissions] as? Int) == 0o600)
        try? FileManager.default.removeItem(at: urls[1])
        t.prune(now: Date())
        check("files: a deleted file leaves the tray", !t.items.contains { $0.path == urls[1].path })
        t.prune(now: Date().addingTimeInterval(24 * 3600 + 1))
        check("files: everything expires after a day", t.items.isEmpty)
    }

    static func clipboardTests() {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let pb = NSPasteboard(name: NSPasteboard.Name("TopShelfTest-\(UUID().uuidString)"))
        defer { pb.releaseGlobally() }
        let h = ClipboardHistory(dir: d, live: false)
        func copy(_ fill: () -> Void) { pb.clearContents(); fill(); h.poll(pb) }

        copy { pb.setString("hello", forType: .string) }
        copy { pb.setString("hello", forType: .string) }
        check("clipboard: a repeat is merged with a count", h.clips.count == 1 && h.clips[0].count == 2 && h.clips[0].kind == .text)
        copy { pb.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil); pb.setString("secret", forType: .string) }
        check("clipboard: password-manager copies are never kept", !h.clips.contains { $0.text == "secret" })
        copy { pb.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.TransientType")], owner: nil); pb.setString("temp", forType: .string) }
        check("clipboard: temporary copies are skipped", !h.clips.contains { $0.text == "temp" })
        copy { pb.setData(Data("{\\rtf1 bold}".utf8), forType: .rtf); pb.setString("bold", forType: .string) }
        check("clipboard: rich text keeps its formatting", h.clips[0].kind == .rich && h.clips[0].rtf != nil)
        copy { pb.writeObjects([URL(fileURLWithPath: "/tmp/Report.pdf") as NSURL]) }
        check("clipboard: copied files are kept as references", h.clips[0].kind == .files && h.clips[0].text == "Report.pdf")

        let img = NSImage(size: NSSize(width: 600, height: 120), flipped: false) { r in
            NSColor.white.setFill(); r.fill()
            ("INVOICE NUMBER 4471" as NSString).draw(at: NSPoint(x: 20, y: 40), withAttributes: [.font: NSFont.systemFont(ofSize: 40), .foregroundColor: NSColor.black])
            return true
        }
        copy { pb.writeObjects([img]) }
        check("clipboard: a picture is stored", h.clips[0].kind == .image && h.image(h.clips[0]) != nil)
        let png = d.appendingPathComponent("shot.png")
        try? NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: png)
        copy { pb.writeObjects([png as NSURL]) }
        check("clipboard: a copied picture file shows the picture", h.preview(h.clips[0]).map { $0.size.width == 5 * $0.size.height } == true)   // the 600 x 120 picture, not a square icon
        check("clipboard: a copied file that is gone has no preview", h.preview(h.clips.first { $0.text == "Report.pdf" }!) == nil)
        // the smaller copy put back on the clipboard: one history entry, and a file a terminal can paste
        let smallPNG = try! Data(contentsOf: png)
        let before = h.clips.count
        ClipboardHistory.putShrunk(smallPNG, key: "abcdef0123456789", on: pb); h.poll(pb)
        let types = pb.types ?? []
        let pasted = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        check("clipboard: the smaller copy is marked so clipboard histories skip it", types.contains(.init("org.nspasteboard.AutoGeneratedType")) && h.clips.count == before)
        check("clipboard: the smaller copy is still a picture", pb.data(forType: .png) == smallPNG)
        check("clipboard: the smaller copy is also a file holding the same picture", pasted?.count == 1 && (try? Data(contentsOf: pasted![0])) == smallPNG)
        if let f = pasted?.first { try? FileManager.default.removeItem(at: f) }
        wait(90) { h.clips.contains { $0.text.contains("4471") } }   // reading a picture can be slow the first time, with the whole suite running
        h.query = "invoice"
        check("clipboard: words inside a picture can be searched", h.visible.first?.kind == .image)
        h.query = ""

        let hello = h.clips.first { $0.text == "hello" }!
        h.togglePin(hello)
        check("clipboard: pinned clips come first", h.visible.first?.text == "hello")
        h.copy(hello, to: pb); h.poll(pb)
        check("clipboard: copying back puts it on the clipboard", pb.string(forType: .string) == "hello")
        check("clipboard: the history survives a restart", ClipboardHistory(dir: d, live: false).clips.count == h.clips.count)
        // picking and pasting (phase 1): arrows move on the 4-wide grid and stay on a real tile
        check("clipboard: right moves one tile", ClipboardHistory.moved(0, .rightArrow, count: 10, columns: 4) == 1)
        check("clipboard: down moves one row", ClipboardHistory.moved(1, .downArrow, count: 10, columns: 4) == 5)
        check("clipboard: down past the end stops on the last tile", ClipboardHistory.moved(8, .downArrow, count: 10, columns: 4) == 9)
        check("clipboard: up and left stop at the first tile", ClipboardHistory.moved(2, .upArrow, count: 10, columns: 4) == 0
              && ClipboardHistory.moved(0, .leftArrow, count: 10, columns: 4) == 0)
        check("clipboard: no tiles means place 0", ClipboardHistory.moved(3, .downArrow, count: 0, columns: 4) == 0)
        h.selected = 2; h.query = "x"
        check("clipboard: new search words go back to the first tile", h.selected == 0)
        h.query = ""
        let m = ShelfModel()
        var presses = 0
        m.pressPaste = { presses += 1 }
        m.open(.clipboard)
        m.use(hello, paste: false, to: pb)
        check("clipboard: copy only closes the shelf and copies", !m.isOpen && pb.string(forType: .string) == "hello")
        wait(0.4) { presses > 0 }
        check("clipboard: copy only never presses paste", presses == 0)
        m.open(.clipboard)
        m.use(hello, paste: true, to: pb)
        check("clipboard: paste waits for the shelf to hand typing back", presses == 0)
        wait(5) { presses > 0 }
        check("clipboard: a click pastes once", presses == 1 && !m.isOpen)
        h.selected = 1
        let picked = h.visible[1].id
        h.togglePin(h.visible[1])
        check("clipboard: pinning keeps the ring on the same clip", h.visible[h.selected].id == picked)
        h.togglePin(h.visible[h.selected])
        check("clipboard: the quiet model never presses keys", ShelfModel().pressPaste == nil)

        let picture = h.clips.first { $0.kind == .image }!.imageFile!
        h.prune(now: Date().addingTimeInterval(7 * 86400 + 1))
        check("clipboard: after a week only pinned clips stay", h.clips.map(\.text) == ["hello"])
        check("clipboard: an expired picture is deleted from disk",
              !FileManager.default.fileExists(atPath: d.appendingPathComponent("clipboard-images/" + picture).path))
        for i in 0..<(h.maxClips + 5) { h.add(.init(kind: .text, text: "n\(i)", key: "k\(i)", last: Date())) }
        check("clipboard: at most 200 unpinned clips plus pinned ones", h.clips.count == h.maxClips + 1)
        libraryTests(h)
    }

    /// Phase 2: the library window's sorting, day groups, arrow keys, delete and history size.
    static func libraryTests(_ h: ClipboardHistory) {
        typealias C = ClipboardHistory.Clip
        func clip(_ t: String, _ k: C.Kind = .text, ago: Double = 0) -> C { C(kind: k, text: t, key: UUID().uuidString, last: Date().addingTimeInterval(-ago)) }
        check("library: plain words are Text", clip("Hi Ana, the page is live").category == .text)
        check("library: a web address is a Link", clip("https://github.com/x/y").category == .links)
        check("library: words with a web address inside stay Text", clip("see https://x.com now").category == .text)
        check("library: a hex color is a Color", clip("#24a9ff").category == .colors && clip("rgb(10, 20, 30)").category == .colors)
        check("library: lines of code are Code", clip("func a() {\n  return 1\n}").category == .code)
        check("library: one line with a brace stays Text", clip("I said {hello}").category == .text)
        check("library: a letter that says return stays Text", clip("Hi,\nI will return the form tomorrow.").category == .text)
        check("library: pictures and files keep their own type", clip("", .image).category == .pictures && clip("a.pdf", .files).category == .files)
        check("library: a 3-digit hex color gets a swatch", ClipboardLibraryView.color("#fff") != nil && ClipboardLibraryView.color("#12345") == nil)

        var pinned = clip("pinned note", ago: 3 * 86400); pinned.pinned = true
        let list = [clip("https://a.com", ago: 60), clip("today words", ago: 10), clip("old words", ago: 86400 + 60), pinned]
        let all = ClipboardLibraryView.shown(list, .all, "")
        check("library: All is newest first", all.map(\.text) == ["today words", "https://a.com", "old words", "pinned note"])
        check("library: Pinned shows only pinned", ClipboardLibraryView.shown(list, .pinned, "").map(\.text) == ["pinned note"])
        check("library: a type shows only that type", ClipboardLibraryView.shown(list, .type(.links), "").map(\.text) == ["https://a.com"])
        check("library: search works inside a type", ClipboardLibraryView.shown(list, .type(.text), "old").map(\.text) == ["old words"])
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let dated = [0.0, 60, 86400, 259200].map { C(kind: .text, text: "t", key: "\($0)", last: noon.addingTimeInterval(-$0)) }
        check("library: clips are grouped Today, Yesterday, then a date",
              ClipboardLibraryView.days(dated, now: noon).map(\.clips.count) == [2, 1, 1]
              && ClipboardLibraryView.days(dated, now: noon).prefix(2).map(\.title) == ["Today", "Yesterday"])

        // groups of 4 and 2 tiles, 3 wide: rows [0,1,2] [3] [4,5]
        let g = [4, 2]
        check("library: down keeps the column", ClipboardLibraryView.moved(1, .downArrow, groups: g, columns: 3) == 3)
        check("library: down into the next day keeps the column", ClipboardLibraryView.moved(3, .downArrow, groups: g, columns: 3) == 4)
        check("library: down on a short row lands on its last tile", ClipboardLibraryView.moved(2, .downArrow, groups: [3, 1], columns: 3) == 3)
        check("library: up from the next day goes to the row above", ClipboardLibraryView.moved(5, .upArrow, groups: g, columns: 3) == 3)
        check("library: up on the top row stays", ClipboardLibraryView.moved(2, .upArrow, groups: g, columns: 3) == 2)
        check("library: down on the last row stays", ClipboardLibraryView.moved(5, .downArrow, groups: g, columns: 3) == 5)
        check("library: left and right walk the list", ClipboardLibraryView.moved(3, .rightArrow, groups: g, columns: 3) == 4
              && ClipboardLibraryView.moved(0, .leftArrow, groups: g, columns: 3) == 0)
        check("library: nothing shown means place 0", ClipboardLibraryView.moved(3, .downArrow, groups: [], columns: 3) == 0)

        let before = h.clips.count
        let gone = h.clips.last { !$0.pinned }!
        h.remove(gone)
        check("library: Delete removes just that clip", h.clips.count == before - 1 && !h.clips.contains { $0.id == gone.id })
        h.maxClips = 50; h.prune()
        check("library: a smaller history size applies at once, pinned kept", h.clips.count == 51 && h.clips.contains { $0.pinned })

        let second = NSRect(x: 1440, y: 0, width: 1920, height: 1050)
        check("library: moved to another display, it is centered there at its size",
              ClipboardLibraryWindow.centered(NSSize(width: 1100, height: 680), in: second) == NSRect(x: 1850, y: 185, width: 1100, height: 680))
        check("library: never bigger than a small display",
              ClipboardLibraryWindow.centered(NSSize(width: 1100, height: 680), in: NSRect(x: 0, y: 0, width: 1000, height: 600)).size == NSSize(width: 1000, height: 600))
    }

    /// `waits` adds the header the waiting hook command sends (Agents.approvalCommand).
    static func send(_ a: Agents, _ json: String, token: String? = nil, path: String = "/event", waits: Bool = true) -> Agents.Handling {
        let body = Data(json.utf8)
        let raw = "POST \(path) HTTP/1.1\r\nHost: 127.0.0.1\r\nX-Top-Shelf-Token: \(token ?? a.token)\r\n\(waits ? "X-Top-Shelf-Waits: 1\r\n" : "")Content-Length: \(body.count)\r\n\r\n"
        guard case .complete(let req) = Agents.parse(Data(raw.utf8) + body) else { return .done(-1) }
        return a.handle(req, now: Date())
    }

    static func post(_ a: Agents, _ json: String, token: String? = nil, path: String = "/event", waits: Bool = true) -> Int {
        switch send(a, json, token: token, path: path, waits: waits) {
        case .done(let status): return status
        case .answer: return 200
        case .wait: return 202
        }
    }

    static func agentsTests() {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let a = Agents(dir: d, live: false)
        check("agents: a 64-character secret is made on first run", a.token.count == 64)
        check("agents: the secret file is for John's account only",
              (try? FileManager.default.attributesOfItem(atPath: d.appendingPathComponent("agent-header").path)[.posixPermissions] as? Int) == 0o600)
        check("agents: the same secret after a restart", Agents(dir: d, live: false).token == a.token)
        check("agents: a fresh install gets a different secret", Agents(dir: tempDir(), live: false).token != a.token)

        check("agents: a wrong secret is refused", post(a, #"{"session_id":"s1","hook_event_name":"Stop"}"#, token: String(repeating: "0", count: 64)) == 401)
        check("agents: other paths are refused", post(a, "{}", path: "/other") == 404)
        check("agents: junk is refused", post(a, "not json") == 400)
        check("agents: nothing was recorded from refused posts", a.sessions.isEmpty && a.lastSignal == nil)

        _ = post(a, #"{"session_id":"s1","hook_event_name":"UserPromptSubmit","cwd":"/Users/x/sample-project"}"#)
        check("agents: a prompt marks the session working", a.sessions.first?.state == .working && a.sessions.first?.name == "sample-project" && a.lastSignal != nil)
        _ = post(a, #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Edit","cwd":"/Users/x/sample-project"}"#)
        check("agents: tool use says what it is doing", a.sessions.first?.detail == "Claude Code, editing files")
        _ = post(a, #"{"session_id":"s1","hook_event_name":"Notification","notification_type":"permission_prompt","message":"Claude needs your permission to use Bash","cwd":"/Users/x/sample-project"}"#)
        check("agents: a permission prompt needs attention", a.activeState == .attention && a.sessions.count == 1)
        _ = post(a, #"{"session_id":"s1","hook_event_name":"Notification","notification_type":"auth_success","cwd":"/x"}"#)
        check("agents: unrelated notices change nothing", a.activeState == .attention)
        _ = post(a, #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Bash","cwd":"/Users/x/sample-project"}"#)
        check("agents: once approved it is working again", a.sessions.first?.state == .working && a.activeState == .working)
        _ = post(a, #"{"session_id":"s1","hook_event_name":"Stop","cwd":"/Users/x/sample-project"}"#)
        check("agents: stop means idle, and no dot", a.sessions.first?.state == .idle && a.activeState == nil)
        _ = post(a, #"{"session_id":"s1","hook_event_name":"SessionEnd"}"#)
        check("agents: an ended session leaves the list", a.sessions.isEmpty)

        // Subagents: their own rows under the session, counted while they work.
        _ = post(a, #"{"session_id":"m","hook_event_name":"UserPromptSubmit","cwd":"/x/main-project"}"#)
        _ = post(a, #"{"session_id":"m","hook_event_name":"SubagentStart","agent_id":"a1","agent_type":"Explore","cwd":"/x/main-project"}"#)
        _ = post(a, #"{"session_id":"m","hook_event_name":"SubagentStart","agent_id":"a2","agent_type":"general-purpose","cwd":"/x/main-project"}"#)
        check("subagents: a session waiting on two subagents counts 2, not 3", a.activeCount == 2 && a.sessions.first { $0.id == "m" }?.state == .idle)
        check("subagents: listed under their session", a.ordered.map(\.id) == ["m", "a2", "a1"] && a.ordered[1].parent == "m")
        _ = post(a, #"{"session_id":"m","hook_event_name":"PostToolUse","agent_id":"a1","agent_type":"Explore","tool_name":"Grep","cwd":"/x/main-project"}"#)
        check("subagents: their tool use updates their own row, not the session's", a.sessions.first { $0.id == "a1" }?.detail == "Explore, reading files"
              && a.sessions.first { $0.id == "m" }?.state == .idle && a.activeCount == 2)
        _ = post(a, #"{"session_id":"m","hook_event_name":"PostToolUse","tool_name":"Read","cwd":"/x/main-project"}"#)
        check("subagents: the session working itself alongside counts again", a.activeCount == 3)
        _ = post(a, #"{"session_id":"m","hook_event_name":"Stop","cwd":"/x/main-project"}"#)
        _ = post(a, #"{"session_id":"m","hook_event_name":"PostToolUse","agent_id":"a2","agent_type":"general-purpose","tool_name":"Bash","cwd":"/x/main-project"}"#)
        check("subagents: an idle chat counts only its working subagents (the reported bug)", a.activeCount == 2
              && a.sessions.first { $0.id == "m" }?.state == .idle)
        _ = post(a, #"{"session_id":"m","hook_event_name":"SubagentStop","agent_id":"a1","agent_type":"Explore"}"#)
        check("subagents: a finished one leaves", a.activeCount == 1 && !a.sessions.contains { $0.id == "a1" })
        _ = post(a, #"{"session_id":"m","hook_event_name":"PostToolUse","agent_id":"a1","agent_type":"Explore","tool_name":"Grep","cwd":"/x/main-project"}"#)
        check("subagents: a late report from a finished one does not bring it back", a.activeCount == 1 && !a.sessions.contains { $0.id == "a1" })
        _ = post(a, #"{"session_id":"m","hook_event_name":"SubagentStop","agent_id":"","agent_type":""}"#)
        check("subagents: Claude's own helpers stopping change nothing", a.activeCount == 1)
        _ = post(a, #"{"session_id":"z","hook_event_name":"SubagentStart","agent_id":"z1","agent_type":"Plan","cwd":"/x/other"}"#)
        check("subagents: an unseen session appears, waiting", a.sessions.first { $0.id == "z" }?.state == .idle && a.activeCount == 2)
        let tmp = NSTemporaryDirectory() + "remember-summarizer-cwd-abc"
        _ = post(a, "{\"session_id\":\"h\",\"hook_event_name\":\"UserPromptSubmit\",\"cwd\":\"\(tmp)\"}")
        check("agents: helper sessions in the temporary folder are not counted", !a.sessions.contains { $0.id == "h" } && a.activeCount == 2)
        _ = post(a, #"{"session_id":"m","hook_event_name":"SessionEnd"}"#)
        check("subagents: leave with their session", !a.sessions.contains { $0.id == "a2" || $0.id == "m" })
        _ = post(a, #"{"session_id":"z","hook_event_name":"SessionEnd"}"#)
        _ = post(a, #"{"session_id":"s2","hook_event_name":"Stop","cwd":"/x/y"}"#)
        a.prune(now: Date().addingTimeInterval(3601))
        check("agents: quiet sessions leave after an hour", a.sessions.isEmpty)

        // Permission requests: Claude's hook waits for John's answer, which the shelf sends back.
        let q = Agents(dir: tempDir(), live: false)
        let ask = #"{"session_id":"p1","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"rm -rf build && npm run build"},"cwd":"/Users/x/sample-project"}"#
        func waiting(_ json: String) -> String? { if case .wait(let id) = send(q, json) { return id }; return nil }
        func asks(_ id: String) -> String { ask.replacingOccurrences(of: "\"p1\"", with: "\"\(id)\"") }
        let first = waiting(ask)
        check("approval: a permission request waits for John", first != nil && q.pending.count == 1)
        check("approval: the card names the project, what it wants to do and the command",
              q.pending.first?.project == "sample-project" && q.pending.first?.action == "run a command"
              && q.pending.first?.detail == "rm -rf build && npm run build")
        check("approval: the chat shows as waiting, with what it wants to do",
              q.sessions.first?.state == .attention && q.sessions.first?.detail == "wants to run a command: rm -rf build && npm run build")
        let allowBody = first.flatMap { q.decide($0, .allow) } ?? ""
        check("approval: allow returns Claude's permission decision",
              allowBody.contains(#""hookEventName":"PermissionRequest""#) && allowBody.contains(#""behavior":"allow""#))
        check("approval: an answered request leaves the shelf", q.pending.isEmpty)
        check("approval: answering twice does nothing", first.flatMap { q.decide($0, .deny) } == nil)

        let second = waiting(asks("p2"))
        let denyBody = second.flatMap { q.decide($0, .deny) } ?? ""
        check("approval: deny says so, in words", denyBody.contains(#""behavior":"deny""#) && denyBody.contains("Denied in Top Shelf"))

        let third = waiting(asks("p3"))
        _ = third.flatMap { q.decide($0, .always) }
        check("approval: always lets the same call through without asking", {
            if case .answer(let b) = send(q, asks("p4")) { return b.contains(#""behavior":"allow""#) }
            return false
        }())
        check("approval: always does not cover a different command", {
            if case .wait = send(q, asks("p5").replacingOccurrences(of: "rm -rf build && npm run build", with: "git push")) { return true }
            return false
        }())
        _ = post(q, #"{"session_id":"p5","hook_event_name":"PostToolUse","tool_name":"Bash","cwd":"/Users/x/sample-project"}"#)
        check("approval: a tool that ran clears anything still waiting for that chat", q.pending.isEmpty)

        let suggested = #"{"session_id":"p8","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"npm test"},"cwd":"/Users/x/sample-project","permission_suggestions":[{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm test"}],"behavior":"allow","destination":"localSettings"},{"type":"setMode","mode":"auto","destination":"session"}]}"#
        let alwaysBody = waiting(suggested).flatMap { q.decide($0, .always) } ?? ""
        check("approval: always applies Claude's own allow rule, and never a mode change",
              alwaysBody.contains(#""updatedPermissions""#) && alwaysBody.contains(#""ruleContent":"npm test""#)
              && !alwaysBody.contains("setMode"))

        let oldTimeout = Agents.answerTimeout
        Agents.answerTimeout = 0.05
        let timed = waiting(asks("p6").replacingOccurrences(of: "rm -rf build && npm run build", with: "make clean"))   // a command not already on the "always" list
        wait(1) { q.pending.isEmpty }
        check("approval: with no answer it gives up, so Claude asks in the terminal", timed != nil && q.pending.isEmpty)
        Agents.answerTimeout = oldTimeout
        check("approval: a helper's tool call reads as a command, a file, an address",
              Agents.detail("Bash", ["command": "ls"]) == "ls" && Agents.detail("Edit", ["file_path": "/a/b.swift"]) == "/a/b.swift"
              && Agents.detail("WebFetch", ["url": "https://example.com"]) == "https://example.com"
              && Agents.detail("mcp__thing__do", ["x": 1]) == #"{"x":1}"#)
        check("approval: a request from a helper folder is left to the terminal",
              post(q, #"{"session_id":"p7","hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"ls"},"cwd":"\#(NSTemporaryDirectory())remember-summarizer"}"#) == 200
              && q.pending.isEmpty)

        // Claude's multiple-choice question: the island holds it and answers through the question tool's own hook.
        let question = #"{"session_id":"k1","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","cwd":"/Users/x/sample-project","tool_input":{"questions":[{"question":"Which colour?","header":"Colour","options":[{"label":"Blue","description":"Like the others"},{"label":"Green"}],"multiSelect":false},{"question":"Which pages?","header":"Pages","options":[{"label":"Home"},{"label":"Shop"}],"multiSelect":true}]}}"#
        let k1 = waiting(question)
        check("question: Claude's question waits for John on the shelf", k1 != nil && q.question?.questions.count == 2)
        check("question: choices, their notes and tick boxes are read",
              q.question?.questions.first?.options == [Agents.Question.Option(label: "Blue", note: "Like the others"), Agents.Question.Option(label: "Green", note: "")]
              && q.question?.questions.last?.multi == true)
        check("question: the chat shows its question", q.sessions.first { $0.id == "k1" }?.detail == "has a question: Which colour?")
        check("question: Allow and Deny do not answer a question", k1.flatMap { q.decide($0, .allow) } == nil && q.question != nil)
        let qBody = k1.flatMap { q.answer($0, ["Which colour?": "Blue", "Which pages?": "Home, Shop"]) } ?? ""
        let qRoot = (try? JSONSerialization.jsonObject(with: Data(qBody.utf8))) as? [String: Any]
        let qOut = qRoot?["hookSpecificOutput"] as? [String: Any]
        let qInput = qOut?["updatedInput"] as? [String: Any]
        check("question: the answer allows the tool with Claude's own questions plus the answers",
              qOut?["hookEventName"] as? String == "PreToolUse" && qOut?["permissionDecision"] as? String == "allow"
              && (qInput?["questions"] as? [Any])?.count == 2
              && (qInput?["answers"] as? [String: String]) == ["Which colour?": "Blue", "Which pages?": "Home, Shop"])
        check("question: an answered question leaves the shelf", q.pending.isEmpty && q.question == nil)
        let k2 = waiting(question.replacingOccurrences(of: "\"k1\"", with: "\"k2\""))
        if let k2 { q.askInTerminal(k2) }
        check("question: Answer in the terminal hands it back with no answer", k2 != nil && q.pending.isEmpty)
        check("question: one the island cannot read is left to the terminal",
              post(q, #"{"session_id":"k3","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","cwd":"/x/p","tool_input":{"questions":[{"question":"No choices"}]}}"#) == 200
              && q.pending.isEmpty)
        check("question: a helper's question is left to the terminal",
              post(q, question.replacingOccurrences(of: "\"k1\"", with: "\"k4\",\"agent_id\":\"h9\"")) == 200 && q.pending.isEmpty)
        check("question: one from an older hook that does not wait is left to the terminal",
              post(q, question.replacingOccurrences(of: "\"k1\"", with: "\"k6\""), waits: false) == 200 && q.pending.isEmpty)
        check("question: the waiting hook command marks itself", Agents.approvalCommand.contains("X-Top-Shelf-Waits: 1"))
        // newer macOS repairs the stray space and % rather than refusing; either way the app must not stop
        check("alerts: a badly encoded build post does not crash the app",
              [nil, "a b%"].contains(BuildAlert.parse(Data("command=a b%&code=0".utf8))?.command))
        check("question: a permission prompt for the question tool is left to the terminal",
              post(q, #"{"session_id":"k5","hook_event_name":"PermissionRequest","tool_name":"AskUserQuestion","cwd":"/x/p","tool_input":{}}"#) == 200
              && q.pending.isEmpty)

        check("agents: a partial request waits for the rest", { if case .incomplete = Agents.parse(Data("POST /event HTTP/1.1\r\nContent-Length: 10\r\n\r\n{}".utf8)) { return true }; return false }())
        check("agents: an oversized request is refused", { if case .bad = Agents.parse(Data("POST /event HTTP/1.1\r\nContent-Length: 99999999\r\n\r\n".utf8)) { return true }; return false }())
        check("agents: secrets compare correctly", Agents.same("abc", "abc") && !Agents.same("abc", "abd") && !Agents.same("abc", "ab"))

        // Alerts: the shelf command's post, the battery levels, and the command file itself.
        var built: BuildAlert.Result?
        q.onBuild = { built = $0 }
        check("alerts: a finished build is read and shown",
              post(q, "command=npm+test&code=0&seconds=42&cwd=%2FUsers%2Fx%2Fwebsite", path: "/build") == 200
              && built == BuildAlert.Result(command: "npm test", code: 0, seconds: 42, folder: "website")
              && BuildAlert.alert(built!) == IslandAlert(kind: .passed, title: "npm test", status: "Passed · website", big: "0:42"))
        check("alerts: a plus sign in the command survives", BuildAlert.parse(Data("command=a%2Bb&code=1&cwd=%2Fp".utf8))?.command == "a+b")
        check("alerts: a failed build shows red", BuildAlert.parse(Data("command=make&code=2&seconds=75&cwd=%2Fp".utf8)).map(BuildAlert.alert)?.kind == .failed)
        check("alerts: a build post needs the secret", post(q, "command=x&code=0", token: "wrong", path: "/build") == 401)
        check("alerts: a build post without a command is refused", post(q, "code=0", path: "/build") == 400)
        var warned: Set<Int> = []
        let levels = [25, 20, 19, 12, 9, 4, 3].map { BatteryWatch.lowWarning(percent: $0, charging: false, warned: &warned) }
        check("alerts: low battery warns once each at 20, 10 and 5", levels == [nil, 20, nil, nil, 10, 5, nil])
        _ = BatteryWatch.lowWarning(percent: 50, charging: true, warned: &warned)
        check("alerts: the charger resets the battery warnings", warned.isEmpty)
        var jump: Set<Int> = []
        check("alerts: dropping straight to 8 warns once, at 10",
              BatteryWatch.lowWarning(percent: 8, charging: false, warned: &jump) == 10
              && BatteryWatch.lowWarning(percent: 7, charging: false, warned: &jump) == nil)
        let bin = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: bin) }
        let shelfFile = bin.appendingPathComponent("shelf")
        check("alerts: the shelf command is set up and runnable",
              (try? BuildAlert.install(at: shelfFile)) != nil && BuildAlert.installed(at: shelfFile)
              && FileManager.default.isExecutableFile(atPath: shelfFile.path))
        try? Data("#!/bin/sh\necho mine\n".utf8).write(to: shelfFile)
        check("alerts: someone else's shelf command is never replaced",
              { do { try BuildAlert.install(at: shelfFile); return false } catch BuildAlert.InstallError.taken { return true } catch { return false } }()
              && (try? String(contentsOf: shelfFile, encoding: .utf8)) == "#!/bin/sh\necho mine\n")

        // One-click install, on a copy in a temporary folder (never the real ~/.claude).
        let settings = d.appendingPathComponent("claude/settings.json")
        try? FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        let original = #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
        try! Data(original.utf8).write(to: settings)
        let backup = try? Agents.installHooks(settings: settings)
        let after = (try? JSONSerialization.jsonObject(with: Data(contentsOf: settings))) as? [String: Any]
        let hooks = after?["hooks"] as? [String: Any]
        check("install: a backup of the old settings is made first", backup.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == original)
        check("install: John's own settings and hooks are kept", after?["model"] as? String == "opus" && (hooks?["Stop"] as? [Any])?.count == 2)
        check("install: every event is connected, subagents included", Agents.events.allSatisfy { (hooks?[$0] as? [Any])?.isEmpty == false })
        let questionHook = (hooks?["PreToolUse"] as? [[String: Any]])?.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
            .first { ($0["command"] as? String)?.contains(Agents.marker) == true }
        check("install: the question hook waits for John's answer too",
              questionHook?["command"] as? String == Agents.approvalCommand && questionHook?["async"] == nil)
        check("install: Claude's question tool is matched, permission requests are connected",
              ((hooks?["PreToolUse"] as? [[String: Any]])?.first?["matcher"] as? String) == "AskUserQuestion"
              && (hooks?["PermissionRequest"] as? [[String: Any]])?.first?["matcher"] == nil)
        check("install: shows as installed", Agents.hooksInstalled(settings: settings))
        let permissionHooks = (hooks?["PermissionRequest"] as? [[String: Any]])?.flatMap { $0["hooks"] as? [[String: Any]] ?? [] } ?? []
        let permission = permissionHooks.first { ($0["command"] as? String)?.contains(Agents.marker) == true }
        check("install: the permission hook waits for an answer instead of firing and forgetting",
              permission?["command"] as? String == Agents.approvalCommand && permission?["async"] == nil
              && (permission?["timeout"] as? Int ?? 0) > 500)
        let stopHooks = (hooks?["Stop"] as? [[String: Any]])?.flatMap { $0["hooks"] as? [[String: Any]] ?? [] } ?? []
        let stopHook = stopHooks.first { ($0["command"] as? String)?.contains(Agents.marker) == true }
        check("install: every other hook still fires and forgets",
              stopHook?["command"] as? String == Agents.hookCommand && stopHook?["async"] as? Bool == true)
        check("install: the secret is not in Claude's settings", !((try? String(contentsOf: settings, encoding: .utf8)) ?? "").contains(a.token))
        Thread.sleep(forTimeInterval: 1.1)   // backups are named by the second
        _ = try? Agents.installHooks(settings: settings)
        let again = (try? JSONSerialization.jsonObject(with: Data(contentsOf: settings))) as? [String: Any]
        check("install: a second click adds nothing twice", ((again?["hooks"] as? [String: Any])?["Stop"] as? [Any])?.count == 2)
        let broken = d.appendingPathComponent("broken/settings.json")
        try? FileManager.default.createDirectory(at: broken.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data("{ not json".utf8).write(to: broken)
        check("install: an unreadable settings file is left untouched",
              (try? Agents.installHooks(settings: broken)) == nil && (try? String(contentsOf: broken, encoding: .utf8)) == "{ not json")
        func perms(_ u: URL?) -> Int? { u.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.posixPermissions] as? Int } }
        let fresh = d.appendingPathComponent("none/settings.json")
        let freshBackup: URL?? = try? Agents.installHooks(settings: fresh)
        check("install: works when Claude Code has no settings file yet (no backup needed)",
              freshBackup != nil && freshBackup! == nil && Agents.hooksInstalled(settings: fresh))
        check("install: a new settings file is private (0600)", perms(fresh) == 0o600)
        for mode in [0o600, 0o640] {
            let s = d.appendingPathComponent("mode\(mode)/settings.json")
            try? FileManager.default.createDirectory(at: s.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: s.path, contents: Data("{}".utf8), attributes: [.posixPermissions: mode])
            let b = try? Agents.installHooks(settings: s)
            check("install: settings and backup keep the original permissions (\(String(mode, radix: 8)))",
                  perms(s) == mode && perms(b ?? nil) == mode)
        }
        let s0 = d.appendingPathComponent("inplace/settings.json")
        try? FileManager.default.createDirectory(at: s0.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: s0.path, contents: Data("{}".utf8), attributes: [.posixPermissions: 0o644])
        func inode(_ u: URL) -> Int? { (try? FileManager.default.attributesOfItem(atPath: u.path)[.systemFileNumber]) as? Int }
        let before = inode(s0)
        _ = try? Agents.installHooks(settings: s0)
        check("install: the settings file is rewritten in place (same file), so open sessions notice",
              before != nil && inode(s0) == before && Agents.hooksInstalled(settings: s0) && perms(s0) == 0o644)
        let old = d.appendingPathComponent("old/settings.json")
        try? FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        let oldCommand = "curl -s -m 2 -o /dev/null -H @x http://127.0.0.1:7823/event || true"
        try! JSONSerialization.data(withJSONObject: ["hooks": ["Stop": [["hooks": [["type": "command", "command": oldCommand]]]],
                                                              "PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "my-own-check"]]]]]]).write(to: old)
        check("install: an older install shows as needing the update", !Agents.hooksInstalled(settings: old))
        _ = try? Agents.installHooks(settings: old)
        let up = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: old))) as? [String: Any])?["hooks"] as? [String: Any]
        let stops = (up?["Stop"] as? [[String: Any]])?.flatMap { $0["hooks"] as? [[String: Any]] ?? [] } ?? []
        check("install: an older install is updated in place, not added twice, and John's own hooks stay",
              stops.count == 1 && stops.first?["command"] as? String == Agents.hookCommand && Agents.hooksInstalled(settings: old)
              && (up?["PreToolUse"] as? [[String: Any]])?.contains { $0["matcher"] as? String == "Bash" } == true)
        let oldPermission = d.appendingPathComponent("oldpermission/settings.json")
        try? FileManager.default.createDirectory(at: oldPermission.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! JSONSerialization.data(withJSONObject: ["hooks": ["PermissionRequest": [["hooks": [["type": "command", "command": oldCommand, "async": true, "timeout": 5]]]]]]).write(to: oldPermission)
        _ = try? Agents.installHooks(settings: oldPermission)
        let upgraded = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: oldPermission))) as? [String: Any])?["hooks"] as? [String: Any]
        let asks = (upgraded?["PermissionRequest"] as? [[String: Any]])?.flatMap { $0["hooks"] as? [[String: Any]] ?? [] } ?? []
        check("install: an older permission hook becomes the waiting one, not a second entry",
              asks.count == 1 && asks.first?["command"] as? String == Agents.approvalCommand
              && asks.first?["async"] == nil && (asks.first?["timeout"] as? Int ?? 0) > 500)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: settings.deletingLastPathComponent().path)) ?? []
        check("install: no half-written files are left behind", !leftovers.contains { $0.hasPrefix(".settings.json.top-shelf-") })
    }

    /// The real listener with the real hook command (curl), on a spare test port so a running Top Shelf is untouched.
    static func listenerTest() {
        let d = tempDir(); defer { try? FileManager.default.removeItem(at: d) }
        let a = Agents(dir: d, live: true)
        wait(1) { false }
        func curl(_ header: String) -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", "printf '%s' '{\"session_id\":\"live\",\"hook_event_name\":\"UserPromptSubmit\",\"cwd\":\"/tmp/live-check\"}' | curl -s -m 2 -o /dev/null -w '%{http_code}' -H @\"$H\" --data-binary @- http://127.0.0.1:\(Agents.listenPort)/event > \"$OUT\""]
            let out = d.appendingPathComponent("code-\(UUID().uuidString)")
            p.environment = ["H": header, "OUT": out.path, "PATH": "/usr/bin:/bin"]
            try? p.run()
            wait(5) { !p.isRunning }
            return Int32((try? String(contentsOf: out, encoding: .utf8)) ?? "") ?? -1
        }
        let good = d.appendingPathComponent("agent-header").path
        let badFile = d.appendingPathComponent("bad-header")
        try! Data("X-Top-Shelf-Token: \(String(repeating: "f", count: 64))\n".utf8).write(to: badFile)
        check("listener: a hook with a wrong secret gets 401", curl(badFile.path) == 401 && a.sessions.isEmpty)
        check("listener: the real hook command is accepted", curl(good) == 200)
        check("listener: and the session shows as working", a.sessions.first?.name == "live-check" && a.sessions.first?.state == .working)

        // The waiting permission hook: curl stays connected until John answers, then prints Claude's decision.
        let answerFile = d.appendingPathComponent("decision.json")
        let ask = Process()
        ask.executableURL = URL(fileURLWithPath: "/bin/sh")
        ask.arguments = ["-c", "printf '%s' '{\"session_id\":\"live-ask\",\"hook_event_name\":\"PermissionRequest\",\"tool_name\":\"Bash\",\"tool_input\":{\"command\":\"ls -la\"},\"cwd\":\"/tmp/live-check\"}' | curl -s -m 20 -H @\"$H\" --data-binary @- http://127.0.0.1:\(Agents.listenPort)/event > \"$OUT\""]
        ask.environment = ["H": good, "OUT": answerFile.path, "PATH": "/usr/bin:/bin"]
        try? ask.run()
        wait(5) { !a.pending.isEmpty }
        check("listener: a permission request waits on the shelf", a.pending.count == 1 && a.pending.first?.detail == "ls -la")
        check("listener: the hook is still waiting for the answer", ask.isRunning)
        _ = a.pending.first.flatMap { a.decide($0.id, .allow) }
        wait(5) { !ask.isRunning }
        let decision = (try? String(contentsOf: answerFile, encoding: .utf8)) ?? ""
        check("listener: the waiting hook prints Claude's decision and returns", !ask.isRunning
              && decision.contains(#""hookEventName":"PermissionRequest""#) && decision.contains(#""behavior":"allow""#))
        check("listener: the answer leaves the shelf", a.pending.isEmpty)
    }
}



/// Top Shelf's settings inside the Usage Shelf Settings window carry a "Show the shelf" button; the gear's window does not.
@MainActor
final class TopShelfSettingsPageTests: XCTestCase {
    func testUsageSettingsPageAddsShowShelfButton() throws {
        let name = "TopShelfSettingsPageTests-\(UUID().uuidString)"
        TopShelfDefaults.store = UserDefaults(suiteName: name)!
        defer {
            TopShelfDefaults.store.removePersistentDomain(forName: name)
            TopShelfDefaults.store = UserDefaults(suiteName: TopShelfDefaults.suiteName) ?? .standard
        }
        let m = ShelfModel()
        var shown = 0
        func height<V: View>(_ v: V) -> CGFloat { NSHostingView(rootView: v.fixedSize(horizontal: false, vertical: true)).fittingSize.height }
        let plain = height(TopShelfSettingsView(model: m).frame(width: 520))
        let page = TopShelfSettingsView(model: m, showShelf: { shown += 1 })
        XCTAssertGreaterThan(height(page.frame(width: 520)), plain, "the page shows an extra Shelf section")
        page.showShelf?()
        XCTAssertEqual(shown, 1)

        // Pictures for the cloud run's artifact (light and dark).
        let folder = URL(fileURLWithPath: "/tmp/usage-shelf-settings-shots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let host = NSHostingView(rootView: page.frame(height: 700))
            host.appearance = NSAppearance(named: appearance)
            host.frame = NSRect(x: 0, y: 0, width: 530, height: 700)
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("dynamic-island-page-\(look).png"))
        }
    }
}

/// Every page of the regrouped Settings window, drawn for the cloud run's artifact (light and dark).
@MainActor
final class SettingsPagesPictureTests: XCTestCase {
    func testEveryAppPageDraws() throws {
        let name = "SettingsPagesPictureTests-\(UUID().uuidString)"
        TopShelfDefaults.store = UserDefaults(suiteName: name)!
        defer {
            TopShelfDefaults.store.removePersistentDomain(forName: name)
            TopShelfDefaults.store = UserDefaults(suiteName: TopShelfDefaults.suiteName) ?? .standard
        }
        let pics = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: pics) }
        let m = ShelfModel(folder: pics)
        let folder = URL(fileURLWithPath: "/tmp/usage-shelf-settings-shots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let pages: [SettingsSection] = [.shelf, .screenshots, .claudeCode, .menuBar, .shortcuts, .manageProfiles, .appSettings]
        for section in pages {
            for (look, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let host = NSHostingView(rootView: SettingsPageContent(section: section, model: m).frame(width: 530, height: 2600))
                host.appearance = NSAppearance(named: appearance)
                host.frame = NSRect(x: 0, y: 0, width: 530, height: 2600)
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                host.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("page-\(section.rawValue)-\(look).png"))
            }
        }

        // The island itself: every page open, then the closed pill and the new alerts in both styles.
        SelfTest.addOn(in: pics.appendingPathComponent("add-ons"), "store",
                       command: ["/bin/echo", #"{"title":"3 sales today","text":"$89.97, last one at 4:52 PM","boxes":[{"value":"12","label":"This week"},{"value":"2","label":"Refunds"},{"value":"41","label":"Visitors"}]}"#])
        m.addOns.reload()
        m.addOns.setOn(try XCTUnwrap(m.addOns.list.first), true)
        SelfTest.wait(8) { m.addOns.list.first?.card != nil }
        m.calls.update(app: "/System/Applications/FaceTime.app", now: Date().addingTimeInterval(-724))
        m.memory.total = 8 << 30; m.memory.used = 7 << 30; m.memory.pressure = 2
        m.memory.top = MemoryWatch.largest([("/Obsidian.app", 1_900_000_000), ("/Dia.app", 1_500_000_000), ("/Claude.app", 1_000_000_000), ("/Terminal.app", 600_000_000)])
        m.pet.animal = "Capybara"; m.pet.name = "Mango"
        m.focus.start()
        func shoot(_ file: String) throws {
            let size = m.isOpen ? m.openSize : m.collapsedSize
            let host = NSHostingView(rootView: ShelfView(model: m).frame(width: size.width, height: size.height))
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(file))
        }
        XCTAssertEqual(m.pages, Page.allCases)
        for p in m.pages { m.open(p); try shoot("island-\(p).png") }
        m.close()
        for style in ShelfModel.Style.allCases {
            m.style = style
            try shoot("island-closed-\(style.rawValue).png")
        }
        m.resetFocus(); m.calls.update(app: nil)
        for style in ShelfModel.Style.allCases {
            m.style = style
            m.show(BluetoothWatch.alert(name: "AirPods Pro", levels: [.init(label: "Left", percent: 82), .init(label: "Right", percent: 80), .init(label: "Case", percent: 64)]))
            try shoot("island-earbuds-\(style.rawValue).png")
            m.show(IslandAlert(kind: .passed, title: "npm test", status: "Passed", big: "0:42"))
            try shoot("island-build-\(style.rawValue).png")
            m.show(IslandAlert(kind: .pet, title: m.pet.displayName, status: "says hi", big: ""), for: m.pet.startPopUp())
            try shoot("island-pet-\(style.rawValue).png")
            m.dismissAlert()
        }
    }
}

/// Pictures of the clipboard library window and the full settings page for the cloud run's artifact.
@MainActor
final class ClipboardLibraryPictureTests: XCTestCase {
    func testLibraryAndSettingsPictures() throws {
        let name = "ClipboardLibraryPictureTests-\(UUID().uuidString)"
        TopShelfDefaults.store = UserDefaults(suiteName: name)!
        defer {
            TopShelfDefaults.store.removePersistentDomain(forName: name)
            TopShelfDefaults.store = UserDefaults(suiteName: TopShelfDefaults.suiteName) ?? .standard
        }
        let pics = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { try? FileManager.default.removeItem(at: pics) }
        let m = ShelfModel(folder: pics)
        // a wide copied picture, to show it stays inside its tile
        let wide = NSImage(size: NSSize(width: 1600, height: 500), flipped: false) { r in
            NSColor.systemPink.setFill(); r.fill()
            ("A wide picture" as NSString).draw(at: NSPoint(x: 60, y: 200), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 90), .foregroundColor: NSColor.white])
            return true
        }
        let pb = NSPasteboard(name: NSPasteboard.Name(name)); defer { pb.releaseGlobally() }
        let widePNG = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(wide.tiffRepresentation))?.representation(using: .png, properties: [:]))
        pb.clearContents(); pb.setData(widePNG, forType: .png); m.clipboard.add(try XCTUnwrap(m.clipboard.read(pb)))  // read, not poll: a fresh pasteboard's change count can equal the general one's
        let samples: [(String, Double)] = [
            ("func greet(_ name: String) -> String {\n    return \"Hi \\(name)\"\n}", 86400 + 3600),
            ("Report.pdf", 86400 + 60),
            ("#24a9ff", 3000),
            ("https://github.com/guanacaste-web-services", 600),
            ("Hi Ana, the new booking page is live. Could you try one test booking from your phone and tell me if the confirmation email arrives?", 60),
        ]
        for (t, ago) in samples {
            m.clipboard.add(.init(kind: t.hasSuffix(".pdf") ? .files : .text, text: t, paths: t.hasSuffix(".pdf") ? ["/tmp/" + t] : nil,
                                  key: t, last: Date().addingTimeInterval(-ago)))
        }
        // a copied picture file (shows the picture) and a copied plain file (shows its icon), newest, so the preview pane shows the picture (nothing pinned, pinned clips would come first)
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent("clop_2026-11-19_1061.png")
        defer { try? FileManager.default.removeItem(at: shot) }
        let drawn = NSImage(size: NSSize(width: 800, height: 500), flipped: false) { r in
            NSColor(red: 0.14, green: 0.66, blue: 1, alpha: 1).setFill(); r.fill()
            ("Screenshot" as NSString).draw(at: NSPoint(x: 40, y: 220), withAttributes: [.font: NSFont.boldSystemFont(ofSize: 72), .foregroundColor: NSColor.white])
            return true
        }
        try NSBitmapImageRep(data: XCTUnwrap(drawn.tiffRepresentation))!.representation(using: .png, properties: [:])!.write(to: shot)
        m.clipboard.add(.init(kind: .files, text: "hosts", paths: ["/etc/hosts"], key: "hosts", last: Date().addingTimeInterval(-40)))
        m.clipboard.add(.init(kind: .files, text: shot.lastPathComponent, paths: [shot.path], key: "shot", last: Date().addingTimeInterval(-30)))
        XCTAssertEqual(m.clipboard.clips.count, 8)
        XCTAssertNotNil(m.clipboard.image(try XCTUnwrap(m.clipboard.clips.first { $0.kind == .image })))

        let folder = URL(fileURLWithPath: "/tmp/usage-shelf-settings-shots")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func shoot<V: View>(_ v: V, _ size: NSSize, _ file: String) throws {
            let host = NSHostingView(rootView: v.frame(width: size.width, height: size.height))
            host.appearance = NSAppearance(named: .darkAqua)
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))   // lazy grids fill in on the next pass
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent(file))
        }
        try shoot(ClipboardLibraryView(model: m), NSSize(width: 1100, height: 680), "clipboard-library.png")
        try shoot(ClipboardPage(model: m).padding(10).background(Color.black), NSSize(width: 640, height: 300), "shelf-clipboard-page.png")
        try shoot(TopShelfSettingsView(model: m), NSSize(width: 530, height: 2600), "settings-full-dark.png")
    }
}
