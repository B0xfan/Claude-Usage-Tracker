import SwiftUI
import UniformTypeIdentifiers

/// Colors and sizes matched to Bartender's Top Shelf (John's reference screenshots in the WiP folder).
enum Look {
    static let cardGradient = LinearGradient(colors: [Color(white: 47 / 255), Color(white: 21 / 255)], startPoint: .top, endPoint: .bottom)
    static let dim = Color.white.opacity(0.6)
    static let faint = Color.white.opacity(0.1)
    static let green = Color(red: 0x30 / 255, green: 0xd1 / 255, blue: 0x58 / 255)
    static let orange = Color(red: 246 / 255, green: 93 / 255, blue: 46 / 255)
    /// Focus and call red (#ff6b5a), from the approved mockup.
    static let coral = Color(red: 1, green: 0x6b / 255, blue: 0x5a / 255)
    static let blue = Color(red: 36 / 255, green: 169 / 255, blue: 1)
    /// Skylight's warm music bars and question colour (#ff9f43).
    static let amber = Color(red: 1, green: 0x9f / 255, blue: 0x43 / 255)
    /// Skylight's "passed" green (#34c759).
    static let passGreen = Color(red: 0x34 / 255, green: 0xc7 / 255, blue: 0x59 / 255)
    static let button = Color(white: 25 / 255)
    static let title = Font.system(size: 13, weight: .semibold)
    static let small = Font.system(size: 11)
}

/// The black shape: flat top that flares out a little where it meets the top of the screen, round bottom corners.
struct ShelfNotchShape: Shape {
    var flare: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(flare, radius) }
        set { flare = newValue.first; radius = newValue.second }
    }
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, f = flare, rad = min(radius, (w - 2 * f) / 2, h)
        var p = Path()
        p.move(to: .zero)
        p.addQuadCurve(to: CGPoint(x: f, y: f), control: CGPoint(x: f, y: 0))
        p.addLine(to: CGPoint(x: f, y: h - rad))
        p.addArc(tangent1End: CGPoint(x: f, y: h), tangent2End: CGPoint(x: f + rad, y: h), radius: rad)
        p.addLine(to: CGPoint(x: w - f - rad, y: h))
        p.addArc(tangent1End: CGPoint(x: w - f, y: h), tangent2End: CGPoint(x: w - f, y: h - rad), radius: rad)
        p.addLine(to: CGPoint(x: w - f, y: f))
        p.addQuadCurve(to: CGPoint(x: w, y: 0), control: CGPoint(x: w - f, y: 0))
        p.closeSubpath()
        return p
    }
}

struct ShelfView: View {
    @Bindable var model: ShelfModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dropTargeted = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        let size = model.isOpen ? model.openSize : model.collapsedSize
        ZStack(alignment: .top) {
            if model.isOpen { openContent } else if let a = model.alert, a.kind == .pet { petVisit(a) } else if let a = model.alert { alertContent(a) } else if model.style == .floating { floatingPill } else { closedContent }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background { fill }
        .clipShape(shape)
        .foregroundStyle(.white)
        // Files dragged onto the notch open the Files page and stay on the shelf.
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            loadFileURLs(providers) { model.files.add($0); model.open(.files) }
            return true
        }
        .onChange(of: dropTargeted) { _, over in if over && !model.isOpen { model.open(.files) } }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: model.isOpen)
        .animation(reduceMotion ? nil : .spring(duration: 0.3), value: model.alert)
        .environment(\.colorScheme, .dark)
    }

    private var shape: AnyShape {
        if model.style == .floating {
            return AnyShape(RoundedRectangle(cornerRadius: model.isOpen ? 30 : min(30, model.collapsedSize.height / 2), style: .continuous))
        }
        let closedFlare = model.hasSides ? ShelfModel.flare : 0
        return AnyShape(ShelfNotchShape(flare: model.isOpen ? 0 : closedFlare, radius: model.isOpen ? 25 : (model.hasSides ? 13 : 10)))
    }

    /// The island's look. A closed notch stays plain black so it melts into the camera housing.
    @ViewBuilder private var fill: some View {
        if !model.isOpen && model.style == .notch { Color.black } else {
            switch model.theme {
            case .black: Color.black
            case .glass: ZStack { GlassBackground(); Color.black.opacity(0.25) }
            case .navy: Color(red: 0x0d / 255, green: 0x18 / 255, blue: 0x38 / 255)
            case .plum: Color(red: 0x2d / 255, green: 0x0f / 255, blue: 0x3a / 255)
            case .brown: Color(red: 0x3b / 255, green: 0x15 / 255, blue: 0x0c / 255)
            case .picture:
                if let p = model.picture {
                    ZStack { Image(nsImage: p).resizable().aspectRatio(contentMode: .fill); Color.black.opacity(0.4) }
                } else { Color.black }
            }
        }
    }

    /// Floating style, closed: a pill below the menu bar with the song or Claude's state, as in Skylight.
    private var floatingPill: some View {
        HStack(spacing: 9) {
            if !model.leftSigns.isEmpty { SignRow(model: model, signs: model.leftSigns) }
            if let state = model.agents.activeState {
                Starburst(mode: state == .working && !reduceMotion ? .animated : .lit).frame(width: 24, height: 24)
                Text("Claude").font(.system(size: 13, weight: .semibold)).foregroundStyle(Look.amber)
                Text(state == .attention ? "needs you" : "working").font(.system(size: 13)).foregroundStyle(Look.dim)
                Spacer(minLength: 4)
                Text("\(model.agents.activeCount)").font(.system(size: 12, weight: .bold)).foregroundStyle(Look.orange)
            } else if model.showsMusic {
                Artwork(image: model.music.artwork, size: 24)
                Text(model.music.title ?? "").font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
                Text(model.music.artist ?? "").font(.system(size: 13)).foregroundStyle(Look.dim).lineLimit(1)
                Spacer(minLength: 4)
                PlayingBars(animate: !reduceMotion, color: Look.amber)
            } else if let call = model.calls.call {
                Text(call.app).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
            }
            if !model.rightSigns.isEmpty { SignRow(model: model, signs: model.rightSigns) }
        }
        .padding(.horizontal, model.hasSides ? 8 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            if model.openMode != .hover { model.open(model.clickPage) }
        }
        .accessibilityElement(children: .combine)
    }

    /// A finished build or a battery warning drops out of the closed island for a few seconds (Skylight's alert). A click dismisses it.
    private func alertContent(_ a: IslandAlert) -> some View {
        let (symbol, tint): (String, Color) = switch a.kind {
        case .passed: ("checkmark", Look.passGreen)
        case .failed: ("xmark", .red)
        case .battery: ("battery.25percent", Look.orange)
        case .plugged: ("bolt.fill", Look.green)
        case .unplugged: ("battery.100percent", Look.dim)
        case .device: ("headphones", Look.passGreen)
        case .focus: ("timer", Look.coral)
        case .pet: ("pawprint.fill", Look.amber)   // drawn by petVisit
        }
        return HStack(spacing: 12) {
            Image(systemName: a.symbol ?? symbol).font(.system(size: 16, weight: .bold)).foregroundStyle(tint)
                .frame(width: 34, height: 34).background(Circle().fill(tint.opacity(0.18)))
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).font(Look.title).lineLimit(1)
                Text(a.status).font(Look.small).foregroundStyle([.battery, .device, .focus].contains(a.kind) ? tint : Look.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            if [.passed, .failed].contains(a.kind), let animal = model.pet.animal {
                PetView(animal: animal, scene: a.kind == .passed ? "cheer" : "sulk", animate: !reduceMotion).frame(width: 40, height: 36)
            }
            ForEach(a.levels, id: \.label) { LevelRing(level: $0) }
            if !a.big.isEmpty {
                Text(a.big).font(.system(size: 22, weight: .semibold).monospacedDigit())
                    .foregroundStyle(a.kind == .battery || a.kind == .failed ? tint : .white)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, model.style == .notch ? model.geometry.notchHeight : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { model.dismissAlert() }
        .accessibilityElement(children: .combine)
    }

    /// The pet says hi in a card of its own, playing one of its games. A click sends it home.
    private func petVisit(_ a: IslandAlert) -> some View {
        HStack(spacing: 16) {
            PetView(animal: model.pet.animal ?? "", scene: model.pet.game ?? "awake", animate: !reduceMotion).frame(width: 170, height: 104)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Text(a.status).font(.system(size: 13)).foregroundStyle(Look.dim)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, model.style == .notch ? model.geometry.notchHeight : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { model.dismissAlert() }
        .accessibilityElement(children: .combine)
    }

    // MARK: closed

    /// Beside the notch: Claude Code activity (the starburst and the number working or waiting) wins over music
    /// (album art and bars). Each sits 11.5 pt in from the outer edge, as in Bartender. The small signs sit nearer the
    /// notch, the pet at the right end.
    private var closedContent: some View {
        HStack(spacing: 0) {
            if model.hasSides {
                HStack(spacing: 0) {
                    if model.hasBanners {
                        leftItem.frame(width: leftSize, height: leftSize).padding(.horizontal, (ShelfModel.side - leftSize) / 2)
                    }
                    SignRow(model: model, signs: model.leftSigns)
                }
                .padding(.leading, ShelfModel.flare + (model.hasBanners ? 0 : 8))
                .frame(width: model.sideWidth, alignment: .leading)
                Color.clear.frame(width: model.geometry.notchWidth)   // the camera notch itself
                HStack(spacing: 0) {
                    if model.hasBanners { rightItem.frame(width: 14, height: 14).padding(.horizontal, 11.5) }
                    SignRow(model: model, signs: model.rightSigns)
                }
                .padding(.trailing, ShelfModel.flare + (model.hasBanners && model.rightSigns.isEmpty ? 0 : 2))
                .frame(width: model.sideWidth, alignment: .trailing)
            } else {
                Spacer()
            }
        }
        .frame(height: model.geometry.notchHeight)
        .contentShape(Rectangle())
        .onTapGesture {   // "Hover" in Settings means clicks do not open it
            if model.openMode != .hover { model.open(model.clickPage) }
        }
    }

    /// The starburst is drawn at Agent Monitor's size (its dots only fill the middle of the box); album art stays small.
    private var leftSize: CGFloat { model.agents.activeState != nil ? min(30, model.geometry.notchHeight - 2) : 14 }

    @ViewBuilder private var leftItem: some View {
        if let state = model.agents.activeState {
            Starburst(mode: state == .working && !reduceMotion ? .animated : .lit)
                .accessibilityLabel(state == .attention ? "A Claude Code session needs you" : "Claude Code is working")
        } else if model.showsMusic {
            Artwork(image: model.music.artwork, size: 14)
                .accessibilityLabel("Playing \(model.music.title ?? "")")
        }
    }

    @ViewBuilder private var rightItem: some View {
        if model.agents.activeState != nil {
            Text("\(model.agents.activeCount)")
                .font(.system(size: 11, weight: .bold)).foregroundStyle(Look.orange).fixedSize()
                .accessibilityLabel("\(model.agents.activeCount) Claude Code sessions busy")
        } else if model.showsMusic {
            PlayingBars(animate: !reduceMotion).accessibilityHidden(true)
        }
    }

    // MARK: open

    /// The page on top, the page buttons and Settings along the bottom (Skylight's layout).
    private var openContent: some View {
        VStack(spacing: 0) {
            page.padding(.horizontal, 12)
                .frame(maxWidth: .infinity).frame(height: model.pageHeight, alignment: .top)
                .padding(.top, model.topInset)
            HStack(spacing: 4) {
                ForEach(model.pages, id: \.self) { p in
                    RoundButton(symbol: p.symbol, label: p.rawValue, selected: model.page == p) { model.page = p }
                }
                Color.clear.contentShape(Rectangle()).onTapGesture { model.close() }   // the empty part of the bar closes the shelf
                if model.page == .clipboard { search.frame(width: 150) }
                RoundButton(symbol: "gearshape.fill", label: "Settings", selected: false) { model.openSettings?() }
            }
            .frame(height: ShelfModel.barHeight)
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
    }

    private var search: some View {
        @Bindable var history = model.clipboard
        return TextField("Search clipboard", text: $history.query)
            .textFieldStyle(.plain).font(.system(size: 12))
            .padding(.horizontal, 10).frame(height: 30)
            .background(Look.button, in: Capsule())
            .focused($searchFocused)
            .onAppear { searchFocused = !model.openedByHover }
            // arrows pick a tile, Return pastes it (⌥Return copies), ⌘1 to ⌘9 paste that tile; left and right still edit the search words
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                if [.leftArrow, .rightArrow].contains(press.key) && !history.query.isEmpty { return .ignored }
                history.selected = ClipboardHistory.moved(history.selected, press.key, count: history.visible.count,
                                                          columns: ClipboardPage.shelfColumns)
                return .handled
            }
            .onKeyPress(keys: [.return]) { press in
                guard history.visible.indices.contains(history.selected) else { return .ignored }
                model.use(history.visible[history.selected], paste: !press.modifiers.contains(.option))
                return .handled
            }
            .onKeyPress(characters: .decimalDigits) { press in
                guard press.modifiers.subtracting([.capsLock, .numericPad]) == .command, let n = Int(press.characters), n > 0, history.visible.indices.contains(n - 1)
                else { return .ignored }
                model.use(history.visible[n - 1], paste: true)
                return .handled
            }
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .tray: TrayPage(model: model)
        case .calendar: CalendarPage(model: model)
        case .files: FilesPage(model: model)
        case .clipboard: ClipboardPage(model: model)
        case .agents: AgentsPage(model: model)
        case .call: CallPage(model: model)
        case .focus: FocusPage(model: model)
        case .memory: MemoryPage(memory: model.memory)
        case .addOns: AddOnsPage(addOns: model.addOns)
        }
    }
}

extension Page {
    var symbol: String {
        switch self {
        case .tray: "music.note"
        case .calendar: "calendar"
        case .files: "folder.fill"
        case .clipboard: "doc.on.doc.fill"
        case .agents: "sparkle"
        case .call: "phone.fill"
        case .focus: "timer"
        case .memory: "memorychip"
        case .addOns: "puzzlepiece.extension.fill"
        }
    }
}

/// The desktop showing through, blurred (the "Glass" look).
struct GlassBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// A round 30 pt button: blue when it is the page shown.
struct RoundButton: View {
    let symbol: String
    let label: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(Circle().fill(selected ? Look.blue : Look.button))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Claude Code's "working" sign, from John's Agent Monitor: 12 orange dots in a 36 x 36 box, each pulsing on its own
/// delay (1.35 s, ease-in-out; opacity .35 and scale .75 at the ends, 1 and 1.15 at 45%). Fully lit and still while a
/// session waits for John; white at 25% and still when inactive.
struct Starburst: View {
    enum Mode { case animated, lit, inactive }
    let mode: Mode

    /// (x, y, delay in seconds) in the 36 x 36 box.
    static let dots: [(x: Double, y: Double, delay: Double)] = [
        (10, 8, 0), (18, 6, 0.12), (26, 8, 0.24), (6, 16, 0.08), (14, 14, 0.2), (22, 14, 0.32),
        (30, 16, 0.16), (10, 24, 0.28), (18, 22, 0.4), (26, 24, 0.36), (14, 30, 0.48), (22, 30, 0.44),
    ]
    static let box: Double = 36
    static let radius: Double = 2.1
    static let period: Double = 1.35
    static let peakAt: Double = 0.45
    static let low = (opacity: 0.35, scale: 0.75)
    static let high = (opacity: 1.0, scale: 1.15)
    /// #ff7a33
    static let orange = Color(red: 0xff / 255, green: 0x7a / 255, blue: 0x33 / 255)

    /// One dot's opacity and scale `t` seconds into the loop (t counts from when the animation started).
    static func state(at t: Double, delay: Double) -> (opacity: Double, scale: Double) {
        var phase = (t - delay).truncatingRemainder(dividingBy: period) / period
        if phase < 0 { phase += 1 }
        let (from, to, u) = phase < peakAt ? (low, high, phase / peakAt) : (high, low, (phase - peakAt) / (1 - peakAt))
        let e = easeInOut(u)
        return (from.opacity + (to.opacity - from.opacity) * e, from.scale + (to.scale - from.scale) * e)
    }

    /// CSS ease-in-out, cubic-bezier(0.42, 0, 0.58, 1): solves x(s) = u, returns y(s).
    static func easeInOut(_ u: Double) -> Double {
        let x = min(max(u, 0), 1)
        func bez(_ s: Double, _ p1: Double, _ p2: Double) -> Double { 3 * (1 - s) * (1 - s) * s * p1 + 3 * (1 - s) * s * s * p2 + s * s * s }
        var lo = 0.0, hi = 1.0, s = x
        for _ in 0..<40 {   // bisection: x(s) rises steadily from 0 to 1
            s = (lo + hi) / 2
            if bez(s, 0.42, 0.58) < x { lo = s } else { hi = s }
        }
        return bez(s, 0, 1)
    }

    /// How one dot looks in a mode: pulsing orange, fully lit orange, or white at 25%.
    static func look(_ mode: Mode, at t: Double, delay: Double) -> (opacity: Double, scale: Double, color: Color) {
        switch mode {
        case .animated:
            let s = state(at: t, delay: delay)
            return (s.opacity, s.scale, orange)
        case .lit: return (1, 1, orange)
        case .inactive: return (0.25, 1, .white)
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: mode != .animated)) { tl in
            Canvas { g, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                let k = Double(min(size.width, size.height)) / Self.box
                for d in Self.dots {
                    let look = Self.look(mode, at: t, delay: d.delay)
                    let opacity = look.opacity, scale = look.scale, color = look.color
                    let r = Self.radius * scale * k   // each dot scales around its own center
                    let rect = CGRect(x: d.x * k - r, y: d.y * k - r, width: 2 * r, height: 2 * r)
                    g.fill(Path(ellipseIn: rect), with: .color(color.opacity(opacity)))
                }
            }
        }
    }
}

/// Three bars that bounce while music plays (still when Reduce Motion is on).
struct PlayingBars: View {
    let animate: Bool
    var color = Color.white.opacity(0.85)
    @State private var up = false
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<3) { i in
                RoundedRectangle(cornerRadius: 1).fill(color)
                    .frame(width: 2, height: up || !animate ? 12 : 4)
                    .animation(animate ? .easeInOut(duration: 0.8).repeatForever().delay(Double(i) * 0.2) : nil, value: up)
            }
        }
        .frame(height: 12)
        .onAppear { up = true }
    }
}
