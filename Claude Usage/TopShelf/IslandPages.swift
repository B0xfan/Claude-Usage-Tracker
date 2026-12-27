import AppKit
import SwiftUI

/// The small signs on the closed island: a call and the focus time, memory and the pet. `ShelfModel.Sign` holds their widths.
struct SignRow: View {
    let model: ShelfModel
    let signs: [ShelfModel.Sign]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: ShelfModel.signGap) {
            ForEach(signs, id: \.self) { s in sign(s).frame(width: s.rawValue) }
        }
        .font(.system(size: 11, weight: .bold).monospacedDigit())
        .lineLimit(1)
    }

    @ViewBuilder private func sign(_ s: ShelfModel.Sign) -> some View {
        switch s {
        case .call:
            if let call = model.calls.call {
                TimelineView(.periodic(from: call.since, by: 1)) { tl in
                    let time = CallWatch.clock(tl.date.timeIntervalSince(call.since))
                    HStack(spacing: 3) {
                        Image(systemName: model.calls.muted ? "mic.slash.fill" : "mic.fill").font(.system(size: 10))
                        Text(time)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("On a call in \(call.app), \(time)")
                }
                .foregroundStyle(.red)
            }
        case .focus:
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                let time = FocusTimer.clock(model.focus.left(at: tl.date))
                Text(time).accessibilityLabel("\(model.focus.phase == .work ? "Focus" : "Break") time left, \(time)")
            }
            .foregroundStyle(model.focus.isRunning ? (model.focus.phase == .work ? Look.coral : Look.passGreen) : Look.dim)
        case .memory:
            HStack(spacing: 3) {
                Image(systemName: "memorychip").font(.system(size: 10))
                Text("\(model.memory.percent)%")
            }
            .foregroundStyle(model.memory.low ? Look.amber : Look.dim)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(model.memory.low ? "Memory is running low, \(model.memory.percent) percent used" : "Memory \(model.memory.percent) percent used")
        case .pet:
            if let animal = model.pet.animal {
                let busy = model.agents.activeState != nil || model.calls.call != nil || model.focus.isOn
                PetView(animal: animal, scene: model.pet.mood(music: model.showsMusic, busy: busy).rawValue, animate: !reduceMotion).frame(height: 25)
            }
        }
    }
}

/// One earbud's or the case's battery in an alert.
struct LevelRing: View {
    let level: IslandAlert.Level
    var body: some View {
        VStack(spacing: 1) {
            Text("\(level.percent)").font(.system(size: 11, weight: .bold).monospacedDigit())
                .frame(width: 28, height: 28)
                .background {
                    Circle().stroke(Color.white.opacity(0.13), lineWidth: 3)
                    Circle().trim(from: 0, to: CGFloat(level.percent) / 100)
                        .stroke(level.percent <= 20 ? Look.orange : Look.passGreen, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            Text(level.label).font(.system(size: 9)).foregroundStyle(Look.dim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(level.label) \(level.percent) percent")
    }
}

/// A round button for the Focus page.
private struct CircleButton: View {
    let symbol: String
    let label: String
    var main = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(main ? .black : .white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(main ? Color.white : Color(white: 0.11)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

/// Call page: the app and how long, mute, where sound plays, the volume.
struct CallPage: View {
    let model: ShelfModel
    @State private var showSpeakers = false
    @State private var muteFailed = false

    var body: some View {
        let calls = model.calls
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                icon(calls.call?.path).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(calls.call?.app ?? "No call").font(.system(size: 17, weight: .bold)).lineLimit(1)
                    Text(muteFailed ? "This microphone can't be muted" : calls.muted ? "Microphone off" : "Microphone on")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Look.dim)
                }
                Spacer(minLength: 8)
                if let since = calls.call?.since {
                    TimelineView(.periodic(from: since, by: 1)) { tl in
                        Text(CallWatch.clock(tl.date.timeIntervalSince(since))).font(.system(size: 26, weight: .bold).monospacedDigit())
                    }
                }
            }
            HStack(spacing: 10) {
                wide(calls.muted ? "mic.fill" : "mic.slash.fill", calls.muted ? "Unmute" : "Mute", red: !calls.muted) {
                    let before = calls.muted
                    calls.toggleMute()
                    muteFailed = calls.muted == before
                }
                .help("Turns the Mac's microphone off for every app")
                wide(model.sound.currentDevice?.kind.symbol ?? "hifispeaker.fill", model.sound.currentDevice?.name ?? "Speaker", red: false) { showSpeakers.toggle() }
                    .help("Play sound on")
            }
            VolumeSlider(sound: model.sound)
        }
        .padding(.horizontal, 12)
        .overlay(alignment: .bottomTrailing) {   // inside the island, as on the Music page
            if showSpeakers {
                SpeakerList(sound: model.sound) { showSpeakers = false }
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.05)).stroke(Color(white: 0.17)))
            }
        }
        .onAppear { model.sound.refresh() }
    }

    @ViewBuilder private func icon(_ path: String?) -> some View {
        if let path, path.hasSuffix(".app") {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().accessibilityHidden(true)
        } else {
            Image(systemName: "phone.fill").font(.system(size: 20)).frame(width: 44, height: 44)
                .background(RoundedRectangle(cornerRadius: 11).fill(Look.passGreen)).accessibilityHidden(true)
        }
    }

    private func wide(_ symbol: String, _ label: String, red: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: symbol).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                .foregroundStyle(red ? Look.coral : .white)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 12).fill(red ? Look.coral.opacity(0.2) : Color(white: 0.11)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Focus page: the ring with the time left, the round, and start or pause, skip, start over.
struct FocusPage: View {
    let model: ShelfModel

    var body: some View {
        let focus = model.focus
        HStack(spacing: 24) {
            TimelineView(.periodic(from: .now, by: 1)) { tl in
                let left = focus.left(at: tl.date)
                let whole = (focus.phase == .work ? focus.workMinutes : focus.breakMinutes) * 60
                let part = CGFloat(whole > 0 ? min(1, left / whole) : 0)
                ZStack {
                    Circle().stroke(Color.white.opacity(0.12), lineWidth: 7)
                    Circle().trim(from: 0, to: part)
                        .stroke(focus.phase == .work ? Look.coral : Look.passGreen, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 1) {
                        Text(FocusTimer.clock(left)).font(.system(size: 24, weight: .heavy).monospacedDigit())
                            .lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: 84)   // room for "1:30:00" inside the ring
                        Text(focus.phase == .work ? "Work" : "Break").font(Look.small).foregroundStyle(Look.dim)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: 8) {
                Text(focus.isOn ? "Round \(focus.round) of \(FocusTimer.rounds)" : "Focus").font(.system(size: 17, weight: .bold))
                HStack(spacing: 5) {
                    ForEach(1...FocusTimer.rounds, id: \.self) { n in
                        Circle().fill(focus.isOn && n <= focus.round ? Look.coral : Color.white.opacity(0.15)).frame(width: 8, height: 8)
                    }
                }
                .accessibilityHidden(true)
                HStack(spacing: 10) {
                    CircleButton(symbol: focus.isRunning ? "pause.fill" : "play.fill", label: focus.isRunning ? "Pause" : "Start", main: true) {
                        if focus.isRunning { focus.pause() } else { focus.start() }
                    }
                    Group {
                        CircleButton(symbol: "forward.fill", label: focus.phase == .work ? "Skip to the break" : "Skip the break") { focus.skip() }
                        CircleButton(symbol: "arrow.counterclockwise", label: "Start over") { model.resetFocus() }
                    }
                    .disabled(!focus.isOn).opacity(focus.isOn ? 1 : 0.4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.top, 4)
    }
}

/// Memory page: how much is used and the four apps using most. A click on an app opens Activity Monitor.
struct MemoryPage: View {
    let memory: MemoryWatch
    private static let colors = [Color(red: 0.65, green: 0.55, blue: 0.98), Color(red: 0.31, green: 0.70, blue: 1), Look.amber, Look.passGreen]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Memory").font(.system(size: 17, weight: .bold))
                    Text("\(MemoryWatch.gb(memory.used)) of \(MemoryWatch.gb(memory.total)) GB used").font(.system(size: 13)).foregroundStyle(Look.dim)
                }
                Spacer()
                if memory.low {
                    Text("Running low").font(.system(size: 12, weight: .bold)).foregroundStyle(Look.amber)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(Color(white: 0.11)))
                }
            }
            GeometryReader { g in
                HStack(spacing: 0) {
                    ForEach(Array(memory.top.enumerated()), id: \.element.id) { i, app in
                        Self.colors[i % Self.colors.count].frame(width: g.size.width * share(app.bytes))
                    }
                    Color(white: 0.4).frame(width: g.size.width * rest)
                }
            }
            .frame(height: 9).background(Color.white.opacity(0.13)).clipShape(Capsule()).accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(Array(memory.top.enumerated()), id: \.element.id) { i, app in
                    Button(action: openActivityMonitor) {
                        HStack(spacing: 8) {
                            Circle().fill(Self.colors[i % Self.colors.count]).frame(width: 7, height: 7)
                            Text(app.name).lineLimit(1)
                            Spacer()
                            Text("\(MemoryWatch.gb(app.bytes)) GB").fontWeight(.semibold).monospacedDigit()
                        }
                        .font(.system(size: 13)).frame(height: 25).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Open Activity Monitor")
                }
            }
        }
        .padding(.horizontal, 12)
        .onAppear { memory.wantsTop = true }
        .onDisappear { memory.wantsTop = false }
    }

    private func share(_ bytes: UInt64) -> Double { memory.total > 0 ? min(1, Double(bytes) / Double(memory.total)) : 0 }
    /// Used by everything but the apps listed. An app's own figure counts squeezed memory at full size, so this can reach zero.
    private var rest: Double { max(0, share(memory.used) - memory.top.reduce(0) { $0 + share($1.bytes) }) }

    private func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }
}

/// Add-ons page: the card one add-on printed, with a row to pick another when there are several.
struct AddOnsPage: View {
    let addOns: AddOns

    var body: some View {
        let shown = addOns.shown
        VStack(alignment: .leading, spacing: 8) {
            if shown.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(shown) { a in
                            let on = a.id == current(shown)?.id
                            Button { addOns.selected = a.id } label: {
                                Text(a.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(on ? .black : .white)
                                    .padding(.horizontal, 10).padding(.vertical, 4)
                                    .background(Capsule().fill(on ? Color.white : Color(white: 0.11)))
                            }
                            .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
            if let a = current(shown) {
                ScrollView { card(a).frame(maxWidth: .infinity, alignment: .leading) }
            } else {
                Text("Nothing to show now").font(Look.title).foregroundStyle(Look.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 12)
    }

    private func current(_ shown: [AddOns.AddOn]) -> AddOns.AddOn? { shown.first { $0.id == addOns.selected } ?? shown.first }

    @ViewBuilder private func card(_ a: AddOns.AddOn) -> some View {
        let c = a.card
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let logo = a.logo {
                    Image(nsImage: logo).resizable().aspectRatio(contentMode: .fit).frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
                }
                if let s = c?.symbol { Image(systemName: s).font(.system(size: 16, weight: .semibold)).foregroundStyle(c?.tint ?? Look.amber).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 1) {
                    // always says whose card it is, so an add-on cannot pass for Usage Shelf itself
                    Text("ADD-ON · \(a.name)").font(.system(size: 11, weight: .bold)).foregroundStyle(Look.dim).lineLimit(1)
                    if let problem = a.problem { Text(problem).font(Look.small).foregroundStyle(Look.amber) }
                    else if let t = a.updated { Text("Updated \(t.formatted(date: .omitted, time: .shortened))").font(Look.small).foregroundStyle(Look.dim) }
                    else { Text("Waiting for its first card").font(Look.small).foregroundStyle(Look.dim) }
                }
            }
            if let t = c?.title { Text(t).font(.system(size: 26, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.6) }
            if let t = c?.text { Text(t).font(.system(size: 13, weight: .medium)).foregroundStyle(c?.tint ?? Look.amber).lineLimit(2) }
            ForEach(Array((c?.lines ?? []).prefix(2).enumerated()), id: \.offset) { _, l in
                Text(l).font(.system(size: 12)).foregroundStyle(Look.dim).lineLimit(1)
            }
            if let t = c?.long { Text(String(t.prefix(4000))).font(.system(size: 12)) }
            if let boxes = c?.boxes, !boxes.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(boxes.prefix(3).enumerated()), id: \.offset) { _, b in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(b.value).font(.system(size: 14, weight: .bold))
                            Text(b.label).font(Look.small).foregroundStyle(Look.dim)
                        }
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.11)))
                    }
                }
            }
            if let actions = c?.actions, !actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(Array(actions.prefix(3).enumerated()), id: \.offset) { _, act in
                        Button { addOns.run(a, action: act.id) } label: {
                            Text(act.label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                .padding(.horizontal, 14).frame(height: 28)
                                .background(Capsule().fill(Color(white: 0.11)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
