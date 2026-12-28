import AppKit
import Observation
import SwiftUI

enum Page: String, CaseIterable { case call = "Call", tray = "Music", calendar = "Calendar", files = "Files", clipboard = "Clipboard", agents = "Claude chats", focus = "Focus", memory = "Memory", addOns = "Add-ons" }

@Observable
final class ShelfModel {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    var isOpen = false
    var page: Page = .tray
    var openedByHover = false
    /// Seconds before a hover over the notch opens the shelf; negative = hover does not open it.
    // Settings (Settings window). Saved at once and read by the code that uses them, so changes apply without a restart.
    enum OpenMode: String, CaseIterable { case hover = "Hover", click = "Click", both = "Both" }
    var openMode: OpenMode = OpenMode(rawValue: TopShelfDefaults.store.string(forKey: "openMode") ?? "") ?? .both {
        didSet { TopShelfDefaults.store.set(openMode.rawValue, forKey: "openMode") }
    }
    /// Seconds the pointer waits on the notch before the shelf opens (0 to 1.5).
    var hoverDelay: Double = max(0, TopShelfDefaults.store.object(forKey: "hoverDelay") as? Double ?? 0.3) {
        didSet { TopShelfDefaults.store.set(hoverDelay, forKey: "hoverDelay") }
    }
    /// Seconds after the pointer leaves a hover-opened shelf before it closes (0 to 3).
    var hoverCloseDelay: Double = TopShelfDefaults.store.object(forKey: "hoverCloseDelay") as? Double ?? 0.5 {
        didSet { TopShelfDefaults.store.set(hoverCloseDelay, forKey: "hoverCloseDelay") }
    }
    /// The Top Shelf icon in the menu bar. When off, Settings still opens from the shelf's gear button.
    var showMenuBarIcon: Bool = TopShelfDefaults.store.object(forKey: "showMenuBarIcon") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(showMenuBarIcon, forKey: "showMenuBarIcon"); menuBarIconChanged?() }
    }
    @ObservationIgnored var menuBarIconChanged: (() -> Void)?
    /// Open the shelf on the Agents page when a chat needs permission, so John can answer it from the notch.
    var openForApproval: Bool = TopShelfDefaults.store.object(forKey: "openForApproval") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(openForApproval, forKey: "openForApproval") }
    }
    /// Sounds for John's main chats (Settings > Sounds); the names are sound file names, as NSSound takes them.
    var questionSoundOn: Bool = TopShelfDefaults.store.object(forKey: "questionSoundOn") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(questionSoundOn, forKey: "questionSoundOn") }
    }
    var questionSound: String = TopShelfDefaults.store.string(forKey: "questionSound") ?? "Glass" {
        didSet { TopShelfDefaults.store.set(questionSound, forKey: "questionSound") }
    }
    var finishedSoundOn: Bool = TopShelfDefaults.store.object(forKey: "finishedSoundOn") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(finishedSoundOn, forKey: "finishedSoundOn") }
    }
    var finishedSound: String = TopShelfDefaults.store.string(forKey: "finishedSound") ?? "Hero" {
        didSet { TopShelfDefaults.store.set(finishedSound, forKey: "finishedSound") }
    }
    /// The sound file to play for a signal, or nil when that sound is switched off.
    func soundFile(_ s: Agents.Sound) -> String? {
        switch s {
        case .question: questionSoundOn ? questionSound : nil
        case .finished: finishedSoundOn ? finishedSound : nil
        }
    }
    /// How long dropped files stay; 0 = until removed.
    var keepFilesFor: TimeInterval = TopShelfDefaults.store.object(forKey: "keepFilesFor") as? Double ?? 86400 {
        didSet { TopShelfDefaults.store.set(keepFilesFor, forKey: "keepFilesFor"); files.keepFor = keepFilesFor > 0 ? keepFilesFor : nil; files.prune() }
    }
    /// How long unpinned clipboard items stay.
    var keepClipsFor: TimeInterval = TopShelfDefaults.store.object(forKey: "keepClipsFor") as? Double ?? 7 * 86400 {
        didSet { TopShelfDefaults.store.set(keepClipsFor, forKey: "keepClipsFor"); clipboard.keepFor = keepClipsFor; clipboard.prune() }
    }
    /// How many unpinned clipboard items stay (pinned ones never count).
    var keepClipsMax: Int = TopShelfDefaults.store.object(forKey: "keepClipsMax") as? Int ?? 200 {
        didSet { TopShelfDefaults.store.set(keepClipsMax, forKey: "keepClipsMax"); clipboard.maxClips = keepClipsMax; clipboard.prune() }
    }
    /// Notch: the island grows out of the camera notch. Floating: a pill just below the menu bar.
    enum Style: String, CaseIterable { case notch = "Notch", floating = "Floating" }
    var style: Style = Style(rawValue: TopShelfDefaults.store.string(forKey: "islandStyle") ?? "") ?? .notch {
        didSet { TopShelfDefaults.store.set(style.rawValue, forKey: "islandStyle") }
    }
    /// What the open island is filled with. The closed notch stays black so it blends with the camera.
    enum Theme: String, CaseIterable { case black = "Black", glass = "Glass", navy = "Navy", plum = "Plum", brown = "Brown", picture = "Picture" }
    var theme: Theme = Theme(rawValue: TopShelfDefaults.store.string(forKey: "islandLook") ?? "") ?? .black {
        didSet { TopShelfDefaults.store.set(theme.rawValue, forKey: "islandLook") }
    }
    /// The "Picture" look, copied into the app's own folder so it stays when the original moves.
    var picture: NSImage? = supportFolder().flatMap { NSImage(contentsOf: $0.appendingPathComponent(ShelfModel.pictureName)) }
    static let pictureName = "island-picture.png"
    func setPicture(from url: URL) {
        guard let img = NSImage(contentsOf: url), let tiff = img.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
              let dest = supportFolder()?.appendingPathComponent(Self.pictureName), (try? png.write(to: dest)) != nil else { return }
        picture = img; theme = .picture
    }
    /// Floating style only: fade the pill out while a window sits under it; pointing at the top middle brings it back.
    var hideWhenCovered: Bool = TopShelfDefaults.store.object(forKey: "hideWhenCovered") as? Bool ?? false {
        didSet { TopShelfDefaults.store.set(hideWhenCovered, forKey: "hideWhenCovered") }
    }
    /// Short alerts from the closed island (Settings > Island).
    var lowBatteryAlert: Bool = TopShelfDefaults.store.object(forKey: "lowBatteryAlert") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(lowBatteryAlert, forKey: "lowBatteryAlert") }
    }
    var plugAlert: Bool = TopShelfDefaults.store.object(forKey: "plugAlert") as? Bool ?? false {
        didSet { TopShelfDefaults.store.set(plugAlert, forKey: "plugAlert") }
    }
    var buildAlerts: Bool = TopShelfDefaults.store.object(forKey: "buildAlerts") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(buildAlerts, forKey: "buildAlerts") }
    }
    /// Pages John can take off the island's button bar.
    var showFocus: Bool = TopShelfDefaults.store.object(forKey: "showFocus") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(showFocus, forKey: "showFocus"); if !showFocus { resetFocus() } }   // its buttons go with the page
    }
    var showMemory: Bool = TopShelfDefaults.store.object(forKey: "showMemory") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(showMemory, forKey: "showMemory") }
    }
    var showAddOns: Bool = TopShelfDefaults.store.object(forKey: "showAddOns") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(showAddOns, forKey: "showAddOns") }
    }
    var callsOn: Bool = TopShelfDefaults.store.object(forKey: "callsOn") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(callsOn, forKey: "callsOn"); if !callsOn { calls.update(app: nil) } }
    }
    var deviceAlerts: Bool = TopShelfDefaults.store.object(forKey: "deviceAlerts") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(deviceAlerts, forKey: "deviceAlerts") }
    }
    var memorySign: MemoryWatch.Chip = MemoryWatch.Chip(rawValue: TopShelfDefaults.store.string(forKey: "memorySign") ?? "") ?? .whenLow {
        didSet { TopShelfDefaults.store.set(memorySign.rawValue, forKey: "memorySign") }
    }
    /// The alert on show, for a few seconds; a newer one replaces it.
    private(set) var alert: IslandAlert?
    @ObservationIgnored private var alertWork: DispatchWorkItem?
    static var alertSeconds: TimeInterval = 4.5
    func show(_ a: IslandAlert, for seconds: TimeInterval? = nil) {
        if focus.inWork && a.kind != .focus && a.kind != .battery { return }   // nothing else breaks into a work round
        alert = a
        alertWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.alert = nil }
        alertWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (seconds ?? Self.alertSeconds), execute: work)
    }
    func dismissAlert() { alertWork?.cancel(); alert = nil }
    var geometry = ShelfNotchGeometry(screenWidth: 1512, leftWidth: 662, rightWidth: 662, topInset: 32, menuBarHeight: 32)
    let music: NowPlaying
    let sound: SoundOutput
    let calendar: CalendarService
    let weather: WeatherService
    let files: FilesTray
    let clipboard: ClipboardHistory
    let screenshots: Screenshots
    let agents: Agents
    let battery: BatteryWatch
    let calls: CallWatch
    let bluetooth = BluetoothWatch()
    let memory: MemoryWatch
    let focus = FocusTimer()
    let pet = Pet()
    let addOns: AddOns
    /// An app covers the whole screen, so the island is hidden (set by the window).
    @ObservationIgnored var isFullscreen = false
    @ObservationIgnored private var petTimer: Timer?

    /// `live` starts the system services; the self-test and pictures use a quiet model.
    init(live: Bool = false, folder: URL? = nil) {
        music = NowPlaying(resources: live ? Bundle.main.resourceURL : nil)
        sound = SoundOutput(live: live)
        calendar = CalendarService(live: live)
        weather = WeatherService(live: live)
        let dir = live ? supportFolder() : folder   // pictures tests pass a throwaway folder so copied pictures can be stored
        files = FilesTray(store: dir?.appendingPathComponent("files.json"))
        clipboard = ClipboardHistory(dir: dir, live: live)
        screenshots = Screenshots(live: live)
        agents = Agents(dir: dir, live: live)
        battery = BatteryWatch(live: false)   // started below, once its settings can be read
        calls = CallWatch(live: live)
        memory = MemoryWatch(live: live)
        addOns = AddOns(folder: dir?.appendingPathComponent("add-ons", isDirectory: true), live: live)
        if live {
            clipboard.shrinkLevel = { [weak self] in self?.screenshots.copiedLevel }
            agents.onSound = { [weak self] s in self?.soundFile(s).map(AlertSounds.play) }
            // without the Accessibility permission the Mac shows its own "allow" box once and the clip stays a plain copy
            pressPaste = {
                if AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) { Self.postPasteKeys() }
            }
        }
        agents.onBuild = { [weak self] r in
            guard let self, self.buildAlerts else { return }
            self.pet.react(passed: r.code == 0)
            self.show(BuildAlert.alert(r))
        }
        battery.onAlert = { [weak self] a in self?.show(a) }
        battery.lowOn = { [weak self] in self?.lowBatteryAlert ?? false }
        battery.plugOn = { [weak self] in self?.plugAlert ?? false }
        calls.enabled = { [weak self] in self?.callsOn ?? false }
        calls.onChange = { [weak self] on in
            if on { self?.sendPetHome() } else if self?.page == .call { self?.page = .tray }
        }
        addOns.enabled = { [weak self] in self?.showAddOns ?? false }
        bluetooth.onAlert = { [weak self] a in self?.show(a) }
        bluetooth.enabled = { [weak self] in self?.deviceAlerts ?? false }
        focus.onPhaseEnd = { [weak self] ended in self?.focusPhaseEnded(ended) }
        if live {
            battery.start()
            bluetooth.start()
            petTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.petCheck() }
        }
        agents.onApproval = { [weak self] in
            // a request arrived: put it in front of John, on the page he is already looking at or by opening the shelf
            guard let self, self.openForApproval else { return }
            if self.isOpen { if self.page != .agents { self.page = .agents } } else { self.open(.agents) }
        }
        files.keepFor = keepFilesFor > 0 ? keepFilesFor : nil
        clipboard.keepFor = keepClipsFor
        clipboard.maxClips = keepClipsMax
        files.prune(); clipboard.prune()
        // the old menu stored "hover off" as a negative delay
        if (TopShelfDefaults.store.object(forKey: "hoverDelay") as? Double ?? 0) < 0, TopShelfDefaults.store.string(forKey: "openMode") == nil {
            openMode = .click
        }
    }

    func open(_ p: Page, byHover: Bool = false) {
        page = p; openedByHover = byHover; isOpen = true
        sendPetHome()
        clipboard.selectedID = nil
        files.prune()   // expiry is checked whenever the shelf opens, so nothing old is ever shown
    }
    func close() { isOpen = false }

    /// The pages on the button bar now: Call only during one, Add-ons once one is turned on.
    var pages: [Page] {
        Page.allCases.filter { p in
            switch p {
            case .call: calls.call != nil
            case .focus: showFocus
            case .memory: showMemory
            case .addOns: showAddOns && addOns.anyOn
            default: true
            }
        }
    }
    /// Where hovering opens the island.
    var homePage: Page { calls.call != nil ? .call : .tray }
    /// Where a click on the closed island goes: the call, then a chat that waits for John.
    var clickPage: Page { calls.call == nil && agents.activeState == .attention ? .agents : homePage }

    // MARK: focus rounds

    /// The break paused the music, so it plays again after it.
    @ObservationIgnored private(set) var focusPausedMusic = false

    private func focusPhaseEnded(_ ended: FocusTimer.Phase) {
        let of = "Round \(focus.round) of \(FocusTimer.rounds)"
        if ended == .work {
            if focus.pauseMusic && showsMusic { music.send(.pause); focusPausedMusic = true }
            show(IslandAlert(kind: .focus, title: "Break time", status: focusPausedMusic ? "Music paused" : "\(of) done",
                             big: FocusTimer.clock(focus.left()), symbol: "cup.and.saucer.fill"))
        } else {
            resumeMusic()
            show(focus.isOn
                 ? IslandAlert(kind: .focus, title: "Back to work", status: of, big: FocusTimer.clock(focus.left()), symbol: "timer")
                 : IslandAlert(kind: .focus, title: "Focus done", status: "\(FocusTimer.rounds) rounds finished", big: "", symbol: "checkmark"))
        }
    }

    /// Never into a call: there the music stays paused. `isPlaying` is not asked, as the player reports a pause late.
    private func resumeMusic() {
        if focusPausedMusic && calls.call == nil { music.send(.play) }
        focusPausedMusic = false
    }

    /// Starts over; music that a break paused plays again.
    func resetFocus() { focus.reset(); resumeMusic() }

    // MARK: the pet's visits

    /// Nothing is on that a visit would break into.
    var petMayCome: Bool { calls.call == nil && !focus.isOn && !isFullscreen && !isOpen && alert == nil }

    /// Looks whether it is time for the pet to say hi; its card stays as long as its game lasts.
    func petCheck(now: Date = Date()) {
        guard pet.duePopUp(now: now, quiet: petMayCome) else { return }
        show(IslandAlert(kind: .pet, title: pet.displayName, status: "says hi", big: ""), for: pet.startPopUp(now: now))
    }

    private func sendPetHome() { if alert?.kind == .pet { dismissAlert() } }

    /// Presses ⌘V in the app John was in; nil in the self-test and pictures, so nothing is typed anywhere.
    @ObservationIgnored var pressPaste: (() -> Void)?

    /// Puts a clip on the clipboard, closes the shelf and, when `paste` is on, pastes it where John was typing.
    /// Without the Accessibility permission the Mac drops the key press, so it stays a copy.
    /// `wait` is longer from the library window, which first hands the Mac back to the app John was in.
    func use(_ c: ClipboardHistory.Clip, paste: Bool, to pb: NSPasteboard = .general, wait: TimeInterval = 0.15) {
        clipboard.copy(c, to: pb)
        close()
        guard paste, let press = pressPaste else { return }
        // wait for the shelf to hand typing back to that app first
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: press)
    }
    func toggle(_ p: Page) { if isOpen && page == p { close() } else { open(p) } }

    /// shortcut: key 9 is V on US-style layouts; on Dvorak and similar it presses another key, read the layout if that matters.
    static func postPasteKeys() {
        let source = CGEventSource(stateID: .combinedSessionState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)
            e?.flags = .maskCommand
            e?.post(tap: .cghidEventTap)
        }
    }

    /// Something shows beside the closed notch: Claude Code activity or music.
    var showsMusic: Bool { music.isPlaying && music.hasTrack }
    var hasBanners: Bool { showsMusic || agents.activeState != nil }
    /// Small signs beside them: a call and the focus time on the left, memory and the pet on the right.
    enum Sign: CGFloat, CaseIterable { case call = 62, focus = 50, memory = 48, pet = 28 }   // widths, with room for "1:02:04" and "100%"
    var signs: [Sign] {
        Sign.allCases.filter { s in
            switch s {
            case .call: calls.call != nil
            case .focus: focus.isOn
            case .memory: memory.shows(memorySign)
            case .pet: pet.animal != nil
            }
        }
    }
    var leftSigns: [Sign] { signs.filter { $0 == .call || $0 == .focus } }
    var rightSigns: [Sign] { signs.filter { $0 == .memory || $0 == .pet } }
    var hasSides: Bool { hasBanners || !signs.isEmpty }
    static let signGap: CGFloat = 6
    static func width(_ signs: [Sign]) -> CGFloat { signs.reduce(0) { $0 + $1.rawValue + signGap } }
    /// Notch style: the room on each side. Both sides are alike, so the island stays centred on the camera.
    var sideWidth: CGFloat {
        hasSides ? (hasBanners ? Self.side : 8) + max(Self.width(leftSigns), Self.width(rightSigns)) + Self.flare : 0
    }
    /// The gear button opens the Settings window (set by the app).
    @ObservationIgnored var openSettings: (() -> Void)?
    /// The shelf's "Open library" button opens the clipboard library window (set by the app).
    @ObservationIgnored var openLibrary: (() -> Void)?

    /// Sizes measured from John's screenshots of Bartender's Top Shelf (Retina pictures, 2 pixels per point):
    /// closed with activity it is 254 pt wide around a 179 pt notch (37.5 pt a side), the top flaring out 3 pt;
    /// open it is 611 pt wide (its height now follows the page, see `pageHeight`).
    static let side: CGFloat = 37.5
    static let flare: CGFloat = 4.5
    var collapsedSize: CGSize {
        if alert?.kind == .pet { return CGSize(width: max(380, geometry.notchWidth + 120), height: (style == .notch ? geometry.notchHeight : 0) + 120) }
        if alert != nil { return style == .floating ? CGSize(width: 380, height: 58) : CGSize(width: max(380, geometry.notchWidth + 120), height: geometry.notchHeight + 54) }
        if style == .floating {
            let extra = Self.width(signs)
            // with no song or chat beside it, a call shows its app's name
            let width = hasBanners ? 300 + extra : max(150, extra + (calls.call != nil ? 130 : 20))
            return CGSize(width: width, height: hasSides ? 36 : 26)
        }
        return CGSize(width: geometry.notchWidth + 2 * sideWidth, height: geometry.notchHeight)
    }
    /// Room above the page: below the camera in the notch style, a margin when floating.
    var topInset: CGFloat { style == .notch ? geometry.notchHeight + 8 : 18 }
    /// Each page is as tall as it needs; the player and a question for John need more than the old 106 pt cards.
    var pageHeight: CGFloat {
        switch page {
        case .tray, .memory, .addOns: 172
        case .call: 146
        case .focus: 112
        case .agents where agents.question != nil:   // header, question, choices (up to four shown), typed answer, footer
            140 + 44 * CGFloat(min(4, agents.question?.questions.map(\.options.count).max() ?? 2))
        default: 106
        }
    }
    static let barHeight: CGFloat = 30
    var openSize: CGSize { CGSize(width: 611, height: topInset + pageHeight + 12 + Self.barHeight + 12) }
}

/// Where the notch is. Screens without a notch get a capsule of the same job at the top center.
struct ShelfNotchGeometry: Equatable {
    var notchWidth: CGFloat
    var notchHeight: CGFloat
    var hasNotch: Bool

    init(screenWidth: CGFloat, leftWidth: CGFloat?, rightWidth: CGFloat?, topInset: CGFloat, menuBarHeight: CGFloat) {
        if topInset > 0, let l = leftWidth, let r = rightWidth, screenWidth - l - r > 0 {
            notchWidth = screenWidth - l - r; notchHeight = topInset; hasNotch = true
        } else {
            notchWidth = 200; notchHeight = max(menuBarHeight, 24); hasNotch = false
        }
    }

    init(_ screen: NSScreen) {
        self.init(screenWidth: screen.frame.width, leftWidth: screen.auxiliaryTopLeftArea?.width,
                  rightWidth: screen.auxiliaryTopRightArea?.width, topInset: screen.safeAreaInsets.top,
                  menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY)
    }
}

final class ShelfPanel: NSPanel {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    override var canBecomeKey: Bool { true }   // the clipboard search field needs typing
}

/// Accepts the first click even though Top Shelf is never the active app.
final class FirstClickHostingView<V: View>: NSHostingView<V> {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Reports the mouse while it is over the panel, also when another app is active.
final class HoverView: NSView {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    var onMove: (NSPoint) -> Void = { _ in }
    var onExit: () -> Void = {}
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
                                       owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onMove(NSEvent.mouseLocation) }
    override func mouseMoved(with event: NSEvent) { onMove(NSEvent.mouseLocation) }
    override func mouseExited(with event: NSEvent) { onExit() }
}

final class ShelfController {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    private let model: ShelfModel
    private let panel: ShelfPanel
    private var screen: NSScreen?
    private var monitors: [Any] = []
    private lazy var hover = HoverLogic(model: model)
    private var wasOpen = false   // layout() also runs for banner changes; only a real close may disarm hover

    init(model: ShelfModel) {
        self.model = model
        panel = ShelfPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)   // above the menu bar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.isReleasedWhenClosed = false

        let hover = HoverView()
        let host = FirstClickHostingView(rootView: ShelfView(model: model))
        host.autoresizingMask = [.width, .height]
        hover.addSubview(host)
        hover.onMove = { [weak self] p in self?.mouseMoved(p) }
        hover.onExit = { [weak self] in self?.mouseLeft() }
        panel.contentView = hover

        let nc = NotificationCenter.default, wc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.place() }
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            wc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.updateFullscreen()
                // the fullscreen animation may still be running; look again once it has settled
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.updateFullscreen() }
            }
        }
        // A click in any other app closes an open shelf (global monitors only see clicks outside Top Shelf).
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            if self?.model.isOpen == true { self?.model.close() }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard e.keyCode == 53, self?.model.isOpen == true else { return e }   // Esc
            self?.model.close(); return nil
        }) { monitors.append(m) }

        observe({ _ = model.isOpen; _ = model.collapsedSize; _ = model.openSize }) { [weak self] in self?.layout() }
        observe({ _ = model.style; _ = model.hideWhenCovered; _ = model.isOpen; _ = model.alert }) { [weak self] in self?.updateCovered() }
        // while the floating pill is hidden it hears no pointer, so watch for the pointer reaching the top middle
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in self?.pointerMovedAnywhere() }) {
            monitors.append(m)
        }
        coverTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.updateCovered(); self?.keepShown() }
        place()
        updateFullscreen()
    }

    /// The built-in notch screen when there is one, else the main screen.
    private func place() {
        screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
        if let s = screen { model.geometry = ShelfNotchGeometry(s) }
        layout()
    }

    /// Where the island hangs from: the top of the screen for the notch, just under the menu bar when floating.
    private var islandTop: CGFloat {
        guard let s = screen else { return 0 }
        return model.style == .floating ? s.visibleFrame.maxY - 6 : s.frame.maxY
    }

    private func layout() {
        guard let s = screen else { return }
        let top = islandTop
        func frame(_ size: CGSize) -> NSRect {
            NSRect(x: s.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
        }
        panel.hasShadow = model.style == .floating
        if model.isOpen {
            wasOpen = true
            panel.setFrame(frame(model.openSize), display: true)
            if model.page == .clipboard && !model.openedByHover { panel.makeKey() }   // search takes typing right away
        } else {
            if wasOpen { hover.closed(pointerInNotch: notchRect.insetBy(dx: -1, dy: -1).contains(NSEvent.mouseLocation)) }
            revealed = false
            wasOpen = false
            if panel.isKeyWindow { panel.orderOut(nil) }   // hand typing back to the app John was in
            let c = model.collapsedSize
            if c.width > panel.frame.width || c.height > panel.frame.height { panel.setFrame(frame(c), display: true) }   // an alert grows it at once
            // shrink the window after the closing animation, unless it was reopened meanwhile
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, !self.model.isOpen else { return }
                self.panel.setFrame(frame(self.model.collapsedSize), display: true)
            }
        }
        if !isFullscreen { panel.orderFrontRegardless() }
    }

    /// The spot that opens the shelf on hover: the camera notch, or the floating pill.
    private var notchRect: NSRect {
        guard let s = screen else { return .zero }
        if model.style == .floating {
            let c = model.collapsedSize
            return NSRect(x: s.frame.midX - c.width / 2, y: islandTop - c.height, width: c.width, height: c.height)
        }
        let g = model.geometry
        return NSRect(x: s.frame.midX - g.notchWidth / 2, y: s.frame.maxY - g.notchHeight, width: g.notchWidth, height: g.notchHeight)
    }

    // MARK: hide while covered (floating style)

    private var coverTimer: Timer?
    private var hiddenByCover = false
    /// Brought back by pointing at it: stays until the shelf next closes.
    private var revealed = false

    private func updateCovered() {
        if revealed && !model.isOpen && !notchRect.insetBy(dx: -20, dy: -6).contains(NSEvent.mouseLocation) { revealed = false }
        let hide = model.style == .floating && model.hideWhenCovered && !model.isOpen && model.alert == nil && !revealed && !isFullscreen
            && Self.windowUnder(notchRect, screenTop: NSScreen.screens.first?.frame.maxY ?? 0)
        guard hide != hiddenByCover else { return }
        hiddenByCover = hide
        panel.ignoresMouseEvents = hide   // clicks go to the window underneath
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; panel.animator().alphaValue = hide ? 0 : 1 }
    }

    private func pointerMovedAnywhere() {
        guard hiddenByCover, notchRect.insetBy(dx: -20, dy: -6).contains(NSEvent.mouseLocation) else { return }
        revealed = true
        updateCovered()
        hover.moved(inNotch: true)
    }

    /// True when another app's normal window overlaps `rect` (screen points). Window bounds need no Screen Recording permission.
    static func windowUnder(_ rect: NSRect, screenTop: CGFloat) -> Bool {
        // window bounds count down from the top of the main screen
        let r = CGRect(x: rect.minX, y: screenTop - rect.maxY, width: rect.width, height: rect.height)
        let me = Int(ProcessInfo.processInfo.processIdentifier)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? Int) != me,
                  let d = w[kCGWindowBounds as String], let b = CGRect(dictionaryRepresentation: d as! CFDictionary) else { return false }
            return b.intersects(r)
        }
    }

    private func mouseMoved(_ p: NSPoint) { hover.moved(inNotch: notchRect.insetBy(dx: -1, dy: -1).contains(p)) }
    private func mouseLeft() {
        hover.left()
        if revealed && !model.isOpen { revealed = false }   // pointed at but not opened: may hide again
    }

    /// Finds the notch screen again and brings the shelf back to the front.
    func showAgain() {
        place()
        updateFullscreen()
    }

    // MARK: fullscreen

    private var isFullscreen = false

    /// Hides the shelf while an app covers the whole notch screen.
    private func updateFullscreen() {
        guard let s = screen else { return }
        isFullscreen = Self.coversScreen(s.frame.size)
        model.isFullscreen = isFullscreen
        if isFullscreen { model.close(); panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    }

    /// Safety net: a fullscreen exit that sends no Space or app change, or anything else that takes the island off screen,
    /// left it gone until a restart (John, 2026-12-27). Recheck every second and put it back.
    private func keepShown() {
        guard let s = screen else { return }
        let covered = Self.coversScreen(s.frame.size)
        if covered != isFullscreen { updateFullscreen(); return }
        // ask the window server, not AppKit: the lost island was off screen while the app still thought it was shown
        if !covered && !Self.isOnScreen(panel.windowNumber) { panel.orderOut(nil); panel.orderFrontRegardless() }
    }

    static func isOnScreen(_ windowNumber: Int) -> Bool {
        let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(max(0, windowNumber))) as? [[String: Any]])?.first
        return info?[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    /// True when a normal app window on screen is exactly the screen's size (window bounds need no Screen Recording permission).
    static func coversScreen(_ size: CGSize) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let d = w[kCGWindowBounds as String], let b = CGRect(dictionaryRepresentation: d as! CFDictionary) else { return false }
            return b.size == size
        }
    }
}

/// Hover opening and closing, apart from the window so the self-test can drive it.
final class HoverLogic {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    private let model: ShelfModel
    private var openWork: DispatchWorkItem?
    private var closeWork: DispatchWorkItem?
    /// False after a close made with the pointer on the notch, until it leaves, so that close does not reopen it at once.
    private var armed = true

    init(model: ShelfModel) { self.model = model }

    func moved(inNotch: Bool) {
        closeWork?.cancel(); closeWork = nil
        guard !model.isOpen, model.openMode != .click else { return }
        if !inNotch { armed = true; openWork?.cancel(); openWork = nil; return }
        guard armed, openWork == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.openWork = nil
            if let m = self?.model, !m.isOpen, m.openMode != .click { m.open(m.homePage, byHover: true) }
        }
        openWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + model.hoverDelay, execute: work)
    }

    func left() {
        armed = true
        openWork?.cancel(); openWork = nil
        // In Click mode every opening closes after the pointer leaves; otherwise a click or shortcut opening stays until dismissed.
        guard model.isOpen, model.openedByHover || model.openMode == .click else { return }
        let work = DispatchWorkItem { [weak self] in self?.model.close() }
        closeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + model.hoverCloseDelay, execute: work)
    }

    /// Only a close with the pointer on the notch disarms hover: after a close from leaving, the pointer is already away and the
    /// window hears no more moves until it comes back, so disarming then would ignore the next hover (the bug John saw).
    func closed(pointerInNotch: Bool) {
        armed = !pointerInNotch
        closeWork?.cancel(); closeWork = nil   // a pending close must not shut the next opening
    }
}

/// Runs `onChange` every time something read in `read` changes.
func observe(_ read: @escaping () -> Void, _ onChange: @escaping () -> Void) {
    withObservationTracking(read) {
        DispatchQueue.main.async { onChange(); observe(read, onChange) }
    }
}
