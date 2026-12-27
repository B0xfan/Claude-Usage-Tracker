import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Top Shelf Settings, laid out as the approved settings mockup (settings-mockup.html), in the Mac's own grouped style.
struct TopShelfSettingsView: View {
    @Bindable var model: ShelfModel
    /// Set only in the Usage Shelf Settings window, where the shelf may be missing from the notch.
    var showShelf: (() -> Void)? = nil
    /// Which part a Usage Shelf Settings page shows.
    enum Part { case shelf, screenshots, claudeCode }
    var part: Part = .shelf
    @State private var shrinkTo: Int?

    var body: some View {
        Form {
            if part == .shelf { shelfSections }
            if part == .claudeCode {
                SoundSettings(model: model)
                Section("Claude Code") {
                    Toggle("Open the shelf when a chat needs permission", isOn: $model.openForApproval)
                        .toggleStyle(.switch)
                    Text("Answer Allow, Always or Deny from the shelf, so the chat carries on without the terminal.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if part == .screenshots { ScreenshotSettings(shots: model.screenshots) }
        }
        .formStyle(.grouped)   // a grouped Form scrolls by itself when the window is shorter than its content
        .frame(minHeight: 200)
    }

    @ViewBuilder private var shelfSections: some View {
            if let showShelf {
                Section("Shelf") {
                    LabeledContent("Shelf missing from the notch?") {
                        Button("Show the shelf", action: showShelf)
                    }
                }
            }
            IslandSettings(model: model)
            IslandPageSettings(model: model)
            FocusSettings(focus: model.focus)
            PetSettings(pet: model.pet)
            AddOnSettings(addOns: model.addOns)
            Section("Opening") {
                Picker("Open the shelf by", selection: $model.openMode) {
                    ForEach(ShelfModel.OpenMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                delay("Hover open delay", "Pointer waits on the notch before it opens", $model.hoverDelay, upTo: 1.5)
                    .disabled(model.openMode == .click)   // hover never opens it in Click mode
                delay("Hover close delay", "Time after the pointer leaves before it closes", $model.hoverCloseDelay, upTo: 3)
            }
            Section("Keeping things") {
                Picker("Keep dropped files for", selection: $model.keepFilesFor) {
                    Text("1 hour").tag(3600.0); Text("1 day").tag(86400.0); Text("1 week").tag(604800.0); Text("Until removed").tag(0.0)
                }
                Picker("Keep clipboard items for", selection: $model.keepClipsFor) {
                    Text("1 day").tag(86400.0); Text("1 week").tag(604800.0); Text("1 month").tag(2592000.0)
                }
                Picker(selection: Binding(get: { model.keepClipsMax }, set: { n in
                    // a smaller size deletes clips for good, so ask first when it would
                    if model.clipboard.clips.filter({ !$0.pinned }).count > n { shrinkTo = n } else { model.keepClipsMax = n }
                })) {
                    Text("200").tag(200); Text("1,000").tag(1000); Text("5,000").tag(5000)
                } label: {
                    Text("Keep up to")
                    Text("Pinned clips never count toward this.")
                }
                .pickerStyle(.segmented)
                .confirmationDialog("Delete older clips?", isPresented: Binding(get: { shrinkTo != nil }, set: { if !$0 { shrinkTo = nil } })) {
                    Button("Delete \(((model.clipboard.clips.filter { !$0.pinned }.count) - (shrinkTo ?? 0)).formatted()) clips", role: .destructive) {
                        if let n = shrinkTo { model.keepClipsMax = n }
                        shrinkTo = nil
                    }
                } message: {
                    Text("Only the newest \((shrinkTo ?? 0).formatted()) are kept. Pinned clips stay. This can't be undone.")
                }
            }
            WeatherSettings(weather: model.weather)
    }

    private func delay(_ title: String, _ hint: String, _ value: Binding<Double>, upTo max: Double) -> some View {
        LabeledContent {
            HStack(spacing: 10) {
                Slider(value: value, in: 0...max, step: 0.1).frame(width: 200).labelsHidden()
                Text(String(format: "%.1f s", value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
            }
        } label: {
            Text(title)
            Text(hint)
        }
    }
}

/// The island's style and look, as in the approved Skylight mockup.
struct IslandSettings: View {
    @Bindable var model: ShelfModel
    var body: some View {
        Section("Island") {
            Picker("Style", selection: $model.style) {
                ForEach(ShelfModel.Style.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Picker("Look", selection: Binding(get: { model.theme }, set: { t in
                if t == .picture && model.picture == nil { choosePicture() } else { model.theme = t }
            })) {
                ForEach(ShelfModel.Theme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if model.theme == .picture {
                LabeledContent("Picture") { Button("Choose…", action: choosePicture) }
            }
            Toggle(isOn: $model.hideWhenCovered) {
                Text("Hide while a window is under it")
                Text("Floating style only. Point at the top middle to bring it back.")
            }
            .toggleStyle(.switch)
            .disabled(model.style != .floating)
            Toggle(isOn: $model.lowBatteryAlert) {
                Text("Low battery alert")
                Text("At 20%, 10% and 5%, once each time.")
            }
            .toggleStyle(.switch)
            Toggle("Plugged in and unplugged alert", isOn: $model.plugAlert).toggleStyle(.switch)
            Toggle(isOn: $model.buildAlerts) {
                Text("Build alerts")
                Text("Type shelf before a command, as in \"shelf npm test\". The island shows whether it passed.")
            }
            .toggleStyle(.switch)
            if model.buildAlerts {
                LabeledContent("Shelf command") {
                    if shelfReady { Text("Set up").foregroundStyle(.secondary) } else { Button("Set up", action: setUpShelf) }
                }
                if let shelfNote { Text(shelfNote).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }

    @State private var shelfReady = BuildAlert.installed()
    @State private var shelfNote: String?
    private func setUpShelf() {
        do { try BuildAlert.install(); shelfReady = true; shelfNote = nil } catch BuildAlert.InstallError.taken {
            shelfNote = "Another program called shelf is already in ~/.local/bin, so it was left alone."
        } catch { shelfNote = "Could not set it up: \(error.localizedDescription)" }
    }

    private func choosePicture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture for the island"
        if panel.runModal() == .OK, let url = panel.url { model.setPicture(from: url) }
    }
}

/// Which pages the island offers, and what calls, Bluetooth devices and memory show on it.
struct IslandPageSettings: View {
    @Bindable var model: ShelfModel
    var body: some View {
        Section {
            Toggle("Focus", isOn: $model.showFocus).toggleStyle(.switch)
            Toggle("Memory", isOn: $model.showMemory).toggleStyle(.switch)
            Toggle(isOn: $model.showAddOns) {
                Text("Add-ons")
                Text("Shows once at least one add-on is on.")
            }
            .toggleStyle(.switch)
        } header: {
            Text("Pages on the island")
        }
        Section("Calls and devices") {
            Toggle(isOn: $model.callsOn) {
                Text("Calls")
                Text("While an app uses your microphone: the time on the island, and a page to mute. Mute turns off the Mac's microphone itself, so the calling app may still show you as unmuted. It comes back on when the call ends.")
            }
            .toggleStyle(.switch)
            Toggle(isOn: $model.deviceAlerts) {
                Text("Earbud and Bluetooth alerts")
                Text("When a device connects, with its battery if it says.")
            }
            .toggleStyle(.switch)
            Picker(selection: $model.memorySign) {
                ForEach(MemoryWatch.Chip.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            } label: {
                Text("Memory sign")
                Text("Low is what the Mac itself calls low, as in Activity Monitor.")
            }
            .pickerStyle(.segmented)
        }
    }
}

struct FocusSettings: View {
    @Bindable var focus: FocusTimer
    var body: some View {
        Section("Focus timer") {
            Stepper("Work: \(Int(focus.workMinutes)) minutes", value: $focus.workMinutes, in: 5...90, step: 5)
            Stepper("Break: \(Int(focus.breakMinutes)) minutes", value: $focus.breakMinutes, in: 1...30, step: 1)
            Toggle(isOn: $focus.pauseMusic) {
                Text("Pause music in breaks")
                Text("It plays again when the break is over, unless you are in a call.")
            }
            .toggleStyle(.switch)
        }
    }
}

struct PetSettings: View {
    @Bindable var pet: Pet
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Section("Pet") {
            Picker(selection: $pet.animal) {
                Text("None").tag(String?.none)
                ForEach(PetArt.shared.animals, id: \.name) { Text($0.name).tag(String?.some($0.name)) }
            } label: {
                Text("Animal")
                if let a = PetArt.shared.animal(pet.animal) { Text(a.about) }
            }
            if let animal = pet.animal {
                LabeledContent("Name") {
                    HStack(spacing: 10) {
                        PetView(animal: animal, scene: "awake", animate: !reduceMotion).frame(width: 40, height: 36)
                        TextField("Name", text: $pet.name, prompt: Text(animal)).textFieldStyle(.roundedBorder).labelsHidden().frame(width: 160)
                    }
                }
                Toggle(isOn: $pet.popUps) {
                    Text("Comes by to say hi")
                    Text("Never in a call, a focus round or over a fullscreen app.")
                }
                .toggleStyle(.switch)
                Picker("At most every", selection: $pet.popUpMinutes) {
                    ForEach([15.0, 30, 45, 60, 90, 120], id: \.self) { Text("\(Int($0)) minutes").tag($0) }
                }
                .disabled(!pet.popUps)
            }
        }
    }
}

/// Add-ons found in their folder. Each row shows the exact command before it is turned on.
struct AddOnSettings: View {
    let addOns: AddOns
    var body: some View {
        Section {
            ForEach(addOns.list) { a in
                Toggle(isOn: Binding(get: { addOns.isOn(a) }, set: { addOns.setOn(a, $0) })) {
                    Text(a.name)
                    if let c = a.command {
                        Text("Runs \(AddOns.shown(c)) every \(Duration.seconds(a.interval).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide)))")
                    } else {
                        Text("Its plugin.json gives no command for the Mac")
                    }
                    if addOns.isOn(a), let problem = a.problem { Text(problem).foregroundStyle(.orange) }
                }
                .toggleStyle(.switch)
                .disabled(a.command == nil)
            }
            LabeledContent(addOns.list.isEmpty ? "No add-ons yet" : "Add-ons folder") {
                HStack(spacing: 8) {
                    Button("Look again") { addOns.reload() }
                    Button("Open folder") { addOns.openFolder() }
                }
            }
        } header: {
            Text("Add-ons")
        } footer: {
            Text("An add-on is a program and can do anything you can, so turn on only ones you trust. Skylight's plugins work here too. If an add-on's command changes, it is off again until you turn it on.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { addOns.reload() }
    }
}

/// Weather for the current location or a picked place, as in the approved settings mockup.
struct WeatherSettings: View {
    @Bindable var weather: WeatherService
    @State private var query = ""
    @State private var results: [WeatherService.Place]?
    @State private var searchFailed = false

    var body: some View {
        Section("Weather") {
            Picker("Weather for", selection: $weather.source) {
                Text("Use current location").tag(WeatherService.Source.current)
                Text("Choose a place").tag(WeatherService.Source.place)
            }
            .pickerStyle(.segmented)
            if weather.source == .current && weather.locationOff {
                Text("Location access is off for Usage Shelf, so it can't tell where you are. Choose a place instead, or allow Usage Shelf in System Settings, Privacy & Security, Location Services.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if weather.source == .place {
                LabeledContent("Place") {
                    Text(weather.chosen?.label ?? "None chosen yet").foregroundStyle(weather.chosen == nil ? .secondary : .primary)
                }
                TextField("Search for a city", text: $query, prompt: Text("Search for a city")).textFieldStyle(.roundedBorder).labelsHidden()
                if searchFailed {
                    Text("Can't search right now. Check the internet connection.").font(.callout).foregroundStyle(.secondary)
                } else if let results, results.isEmpty {
                    Text("No places found").font(.callout).foregroundStyle(.secondary)
                } else if let results {
                    ForEach(results, id: \.self) { p in
                        Button { weather.chosen = p; query = "" } label: {
                            HStack(spacing: 6) {
                                Text(p.name)
                                Text([p.region, p.country].filter { !$0.isEmpty }.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .task(id: query) {   // searches shortly after typing stops
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { results = nil; searchFailed = false; return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let found = await WeatherService.search(q)
            guard !Task.isCancelled else { return }
            results = found; searchFailed = found == nil
        }
    }
}

/// Sounds for John's main chats, as in the approved settings mockup.
struct SoundSettings: View {
    @Bindable var model: ShelfModel
    @State private var choices: [AlertSounds.Choice] = []   // filled when Settings opens, not on every redraw

    var body: some View {
        Section {
            Toggle("When a chat has a question", isOn: $model.questionSoundOn).toggleStyle(.switch)
            row($model.questionSound, on: model.questionSoundOn, label: "When a chat has a question")
            Toggle("When a chat finishes", isOn: $model.finishedSoundOn).toggleStyle(.switch)
            row($model.finishedSound, on: model.finishedSoundOn, label: "When a chat finishes")
        } header: {
            Text("Sounds")
        } footer: {
            Text("Only your main chats make sounds. Their helpers (subagents) stay quiet.").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { choices = AlertSounds.all() }   // picks up sounds added to ~/Library/Sounds since
    }

    private func row(_ file: Binding<String>, on: Bool, label: String) -> some View {
        LabeledContent("Sound") {
            HStack(spacing: 8) {
                Picker("Sound", selection: file) {
                    ForEach(choices, id: \.file) { Text($0.name).tag($0.file) }
                    if !choices.isEmpty, !choices.contains(where: { $0.file == file.wrappedValue }) {
                        Text("\(file.wrappedValue) (missing)").tag(file.wrappedValue)   // a saved sound that was deleted
                    }
                }
                .labelsHidden().fixedSize()
                .accessibilityLabel("Sound: \(label)")
                Button { AlertSounds.play(file.wrappedValue) } label: { Image(systemName: "play.fill") }
                    .buttonStyle(.borderless).help("Play").accessibilityLabel("Play")
            }
        }
        .disabled(!on)
    }
}

/// Screenshot naming, shrinking and moving (from File Sorter and Clop), as in the approved screenshot settings mockup.
struct ScreenshotSettings: View {
    @Bindable var shots: Screenshots
    @State private var newWord = ""
    @State private var adding = false
    @State private var moved: Int?

    var body: some View {
        Section {
            Toggle(isOn: $shots.nameOn) {
                Text("Name new screenshots with Apple Intelligence")
                Text("Like \u{201C}Login page (2026-11-19 12.39.10).png\u{201D}")
            }
            .toggleStyle(.switch)
            Toggle(isOn: $shots.shrinkOn) {
                Text("Shrink new screenshots")
                Text("Named and shrunk in one step, so the file is saved only once")
            }
            .toggleStyle(.switch)
            Toggle(isOn: $shots.shrinkCopiedOn) {
                Text("Shrink copied pictures")
                Text("A picture you copy is made smaller before you paste it")
            }
            .toggleStyle(.switch)
            Picker(selection: $shots.level) {
                ForEach(ShrinkLevel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            } label: {
                Text("Shrink by")
                Text(shots.level.help)
            }
            .pickerStyle(.segmented)
            .disabled(!shots.shrinkOn && !shots.shrinkCopiedOn)
            folderRow("Watch for screenshots in", shots.watchFolder) { shots.watchFolder = $0 }
            LabeledContent {
                HStack(spacing: 6) {
                    ForEach(shots.words, id: \.self) { w in
                        HStack(spacing: 3) {
                            Text(w)
                            Button { shots.words.removeAll { $0 == w } } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                                .buttonStyle(.borderless).accessibilityLabel("Remove \(w)")
                        }
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(.quaternary))
                    }
                    if adding {
                        TextField("Word", text: $newWord).frame(width: 90).textFieldStyle(.roundedBorder)
                            .onSubmit {
                                let w = newWord.trimmingCharacters(in: .whitespaces)
                                if !w.isEmpty, !shots.words.contains(where: { $0.caseInsensitiveCompare(w) == .orderedSame }) { shots.words.append(w) }
                                newWord = ""; adding = false
                            }
                    } else {
                        Button("+ Add") { adding = true }.buttonStyle(.borderless)
                    }
                }
            } label: {
                Text("Files that count as screenshots")
                Text("A file whose name contains any of these words")
            }
        } header: {
            Text("Screenshots")
        } footer: {
            Text("Names come from Apple Intelligence on this Mac. Nothing leaves your Mac. Without Apple Intelligence, screenshots are only shrunk.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Moving screenshots") {
            folderRow("Move screenshots to", shots.moveFolder) { shots.moveFolder = $0 }
            LabeledContent("Move them now") {
                HStack(spacing: 8) {
                    if let moved { Text(moved == 1 ? "Moved 1" : "Moved \(moved)").foregroundStyle(.secondary) }
                    Button("Move") { moved = shots.moveAll() }
                }
            }
        }
    }

    /// A folder shown the Finder way ("Pictures › Screenshots"), with a Choose… button.
    private func folderRow(_ title: String, _ url: URL, set: @escaping (URL) -> Void) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text(Self.shown(url)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                Button("Choose…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.canCreateDirectories = true
                    panel.directoryURL = url
                    if panel.runModal() == .OK, let picked = panel.url { set(picked) }
                }
            }
        }
    }

    static func shown(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = url.path.hasPrefix(home + "/") ? String(url.path.dropFirst(home.count + 1)) : url.path
        return path.split(separator: "/").joined(separator: " \u{203A} ")
    }
}
