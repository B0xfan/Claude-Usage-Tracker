import SwiftUI

/// Music page, in Skylight's look: big cover, title and artist, the progress bar, large controls, then volume and
/// the speaker list. A speech bubble beside the title opens synced lyrics over the player when the song has them.
struct TrayPage: View {
    let model: ShelfModel
    @State private var showLyrics = false
    @State private var showSpeakers = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let music = model.music
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Artwork(image: music.artwork, size: 64)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(music.hasTrack ? music.title ?? "" : music.available ? "Nothing playing" : "Music controls unavailable")
                            .font(.system(size: 17, weight: .bold)).lineLimit(1)
                        if !music.lyrics.lines.isEmpty {
                            Button { showLyrics.toggle() } label: {
                                Image(systemName: "quote.bubble.fill").font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(showLyrics ? .black : .white)
                                    .frame(width: 20, height: 20)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(showLyrics ? Color.white : Color.white.opacity(0.15)))
                            }
                            .buttonStyle(.plain).help("Lyrics").accessibilityLabel(showLyrics ? "Hide lyrics" : "Show lyrics")
                        }
                    }
                    Text(music.artist ?? (music.available ? "" : "This version of macOS blocks them"))
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Color(white: 0.6)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if model.showsMusic { PlayingBars(animate: !reduceMotion, color: Look.amber).accessibilityHidden(true) }
            }
            if showLyrics && !music.lyrics.lines.isEmpty {
                LyricsView(music: music).padding(.top, 12)
            } else {
                player(music)
            }
        }
        .padding(.horizontal, 12)
        // drawn inside the island rather than as a popover window, so pointing at it does not count as leaving the shelf
        .overlay(alignment: .bottomTrailing) {
            if showSpeakers {
                SpeakerList(sound: model.sound) { showSpeakers = false }
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color(white: 0.05)).stroke(Color(white: 0.17)))
                    .padding(.bottom, 34)
            }
        }
        .onChange(of: music.title) { showLyrics = false }
        .onAppear { model.sound.refresh() }
    }

    @ViewBuilder private func player(_ music: NowPlaying) -> some View {
        SongProgress(music: music).padding(.top, 14)
        HStack(spacing: 56) {
            control("backward.fill", "Previous track") { music.send(.previous) }
            control(music.isPlaying ? "pause.fill" : "play.fill", music.isPlaying ? "Pause" : "Play") { music.send(.toggle) }
            control("forward.fill", "Next track") { music.send(.next) }
        }
        .padding(.top, 8)
        .disabled(!music.available || !music.hasTrack)   // a play with no player loaded makes macOS open Apple Music
        volume.padding(.top, 10)
    }

    private var volume: some View {
        HStack(spacing: 12) {
            VolumeSlider(sound: model.sound)
            Button { showSpeakers.toggle() } label: {
                Image(systemName: model.sound.currentDevice?.kind.symbol ?? "hifispeaker.fill")
                    .font(.system(size: 13)).frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(showSpeakers ? 0.15 : 0)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain).help("Play sound on").accessibilityLabel("Choose where sound plays")
        }
    }

    private func control(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 26)).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .accessibilityLabel(label)
            .help(label)
    }
}

/// The Mac's volume, on the Music and Call pages.
struct VolumeSlider: View {
    let sound: SoundOutput
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").font(.system(size: 12)).foregroundStyle(Color(white: 0.85)).accessibilityHidden(true)
            if let v = sound.volume {
                Slider(value: Binding(get: { Double(v) }, set: { sound.setVolume(Float($0)) }), in: 0...1)
                    .controlSize(.small).tint(.white)
                    .accessibilityLabel("Volume")
            } else {
                Text("This speaker sets its own volume").font(Look.small).foregroundStyle(Look.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Elapsed time, the bar (click or drag to jump), time left.
struct SongProgress: View {
    let music: NowPlaying
    @State private var dragging: Double?

    static func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { tl in
            let d = music.duration ?? 0, p = dragging ?? music.position(at: tl.date) ?? 0
            HStack(spacing: 10) {
                Text(Self.clock(p)).frame(width: 36, alignment: .leading)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.2))
                        Capsule().fill(Color.white).frame(width: d > 0 ? g.size.width * min(p / d, 1) : 0)
                    }
                    .frame(height: 5).frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in if d > 0 { dragging = d * min(max(v.location.x / g.size.width, 0), 1) } }
                        .onEnded { _ in if let t = dragging { music.seek(to: t) }; dragging = nil })
                }
                .frame(height: 14)
                Text(d > 0 ? "-" + Self.clock(max(d - p, 0)) : "").frame(width: 40, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Color(white: 0.7))
            .disabled(d == 0)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Song position")
            .accessibilityValue(d > 0 ? "\(Self.clock(p)) of \(Self.clock(d))" : "Unknown")
        }
    }
}

/// The lyric lines: the one being sung large and bright, the next ones smaller and blurred. Click a line to jump there.
struct LyricsView: View {
    let music: NowPlaying
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { tl in
            let lines = music.lyrics.lines
            let now = Lyrics.current(lines, at: music.position(at: tl.date) ?? 0) ?? -1
            VStack(alignment: .leading, spacing: 4) {
                ForEach(max(now, 0)..<min(max(now, 0) + 4, lines.count), id: \.self) { i in
                    Button { music.seek(to: lines[i].time) } label: {
                        Text(lines[i].text.isEmpty ? "♪" : lines[i].text)
                            .font(.system(size: i == now ? 24 : 19, weight: .heavy))
                            .opacity(i == now ? 1 : 0.3)
                            .blur(radius: i == now ? 0 : 0.8)
                            .lineLimit(1).minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: now)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// Where sound plays: the outputs the Mac lists, the current one ticked.
struct SpeakerList: View {
    let sound: SoundOutput
    var picked: () -> Void = {}
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Play sound on").font(.system(size: 11, weight: .medium)).foregroundStyle(Color(white: 0.6)).padding(.horizontal, 8).padding(.bottom, 4)
            ScrollView { VStack(alignment: .leading, spacing: 2) { ForEach(sound.devices) { d in
                Button { sound.choose(d); picked() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: d.kind.symbol).frame(width: 18)
                        Text(d.name).lineLimit(1)
                        Spacer(minLength: 12)
                        if d.id == sound.current { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)) }
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(d.id == sound.current ? Color.white.opacity(0.09) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(d.id == sound.current ? .isSelected : [])
            } } }
            .frame(maxHeight: 120)
            if sound.devices.isEmpty { Text("No speakers found").font(.system(size: 12)).padding(8) }
        }
        .padding(8)
        .frame(width: 240)
    }
}

/// Calendar page: the next event and the weather, as the old tray's right-hand card.
struct CalendarPage: View {
    let model: ShelfModel
    var body: some View {
        CalendarCard(calendar: model.calendar, weather: model.weather)
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .frame(height: 106)
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else { LinearGradient(colors: [Color(white: 0.35), Color(white: 0.15)], startPoint: .topLeading, endPoint: .bottomTrailing) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 30 ? 10 : 3))
        .accessibilityHidden(true)
    }
}

/// Calendar card: near-black with a deep blue glow, the next event (or "No events today") in the middle,
/// the weather underneath.
struct CalendarCard: View {
    let calendar: CalendarService
    let weather: WeatherService

    /// Why there is no weather, in plain words; nil while it is simply loading.
    static func weatherNote(_ w: WeatherService) -> String? {
        if w.source == .current && w.locationOff { return "Location is off. Choose a place in Settings." }
        if w.source == .place && w.chosen == nil { return "Choose a place in Settings for the weather." }
        if w.offline { return "No weather: no internet connection." }
        return nil
    }

    var body: some View {
        ZStack {
            Color.black
            RadialGradient(colors: [Color(red: 8 / 255, green: 25 / 255, blue: 51 / 255), .clear], center: .topLeading, startRadius: 0, endRadius: 230)
            RadialGradient(colors: [Color(red: 5 / 255, green: 15 / 255, blue: 32 / 255), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 170)
            VStack(spacing: 3) {
                if let e = calendar.next {
                    Text(e.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(CalendarService.when(e, now: calendar.now)).font(.system(size: 12)).foregroundStyle(Look.dim)
                } else {
                    Text(calendar.access == false ? "Calendar access is off" : "No events today").font(.system(size: 14, weight: .semibold))
                }
                if let t = weather.temperature, let code = weather.code {
                    Text([t.formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0)))),
                          WeatherService.describe(code), weather.place].compactMap { $0 }.joined(separator: "  "))
                        .font(.system(size: 11)).foregroundStyle(Look.dim).lineLimit(1).padding(.top, 4)
                } else if let note = Self.weatherNote(weather) {
                    Text(note).font(.system(size: 11)).foregroundStyle(Look.dim).lineLimit(1).padding(.top, 4)
                }
            }
            .padding(.horizontal, 14)
        }
    }
}
