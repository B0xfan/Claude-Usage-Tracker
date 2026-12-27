import AppKit
import Observation
import SwiftUI

/// Skylight's pixel pets, read from `PetArtData`: a 20 x 18 dot pet per frame, toys of up to 16 x 16 dots
/// drawn on a grid of the same 20 x 18,
/// and scenes made of steps that each show a frame for so many hundredths of a second.
struct PetArt {
    struct Step: Equatable { let time: Int; let frame: Int; let toy: Int; let toyX: Int; let toyY: Int }
    struct Animal {
        let name: String
        let about: String
        var frames: [[UInt8]] = []   // palette index + 1 per dot, 0 = empty
        var toys: [[UInt8]] = []
        var scenes: [String: [Step]] = [:]
        /// Its two games (Skylight's "play" scenes).
        var games: [String] { scenes.keys.filter { $0.hasPrefix("play") }.sorted() }
    }
    static let columns = 20, rows = 18, toySide = 16
    let palette: [Color]
    let animals: [Animal]

    static let shared: PetArt = {
        guard let packed = Data(base64Encoded: PetArtData.packed, options: .ignoreUnknownCharacters),
              let raw = try? (packed as NSData).decompressed(using: .zlib) as Data else { return PetArt(palette: [], animals: []) }
        return parse(String(decoding: raw, as: UTF8.self))
    }()

    /// The export's text: "P" palette, then per animal "A name|about", its "F" frames, "T" toys and "S" scenes.
    static func parse(_ text: String) -> PetArt {
        var palette: [Color] = [], animals: [Animal] = []
        var digits = [Int?](repeating: nil, count: 256)   // a table over bytes: the text is 1.7 MB and is read on the main thread
        for (i, c) in "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ".utf8.enumerated() { digits[Int(c)] = i }
        func cells(_ s: Substring) -> [UInt8] {
            let c = Array(s.utf8)
            return stride(from: 0, to: c.count - 1, by: 2).map { i in
                guard let hi = digits[Int(c[i])], let lo = digits[Int(c[i + 1])] else { return 0 }
                return UInt8(min(255, hi * 62 + lo + 1))
            }
        }
        for line in text.split(separator: "\n") {
            let body = line.dropFirst(2)
            switch line.first {
            case "P":
                palette = body.split(separator: " ").map { hex in
                    let v = Int(hex, radix: 16) ?? 0
                    return Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
                }
            case "A":
                let parts = body.split(separator: "|", maxSplits: 1)
                animals.append(Animal(name: String(parts.first ?? ""), about: parts.count > 1 ? String(parts[1]) : ""))
            case "F" where !animals.isEmpty: animals[animals.count - 1].frames.append(cells(body))
            case "T" where !animals.isEmpty: animals[animals.count - 1].toys.append(cells(body))
            case "S":
                let words = body.split(separator: " ")
                guard let name = words.first, !animals.isEmpty else { continue }
                animals[animals.count - 1].scenes[String(name)] = words.dropFirst().compactMap { w in
                    let n = w.split(separator: ",").compactMap { Int($0) }
                    return n.count == 6 ? Step(time: n[0], frame: n[1], toy: n[3], toyX: n[4], toyY: n[5]) : nil
                }
            default: continue
            }
        }
        return PetArt(palette: palette, animals: animals)
    }

    func animal(_ name: String?) -> Animal? { animals.first { $0.name == name } }
    func steps(_ animal: String, _ scene: String) -> [Step]? { self.animal(animal).flatMap { $0.scenes[scene] ?? $0.scenes["awake"] } }

    /// The step showing `t` seconds into a scene; scenes begin again, except falling asleep, which ends lying still.
    static func step(_ steps: [Step], at t: Double, once: Bool = false) -> Step? {
        let total = steps.reduce(0) { $0 + $1.time }
        guard total > 0 else { return steps.first }
        if once, t * 100 >= Double(total) { return steps.last }
        var left = Int((t * 100).rounded(.down)) % total
        for s in steps { if left < s.time { return s }; left -= s.time }
        return steps.last
    }

    /// The step that stands for a scene when nothing may move (Skylight's choice: with its note, confetti or tear).
    static func still(_ steps: [Step], _ scene: String) -> Step? {
        let i = switch scene { case "dance": 2; case "cheer": 11; case "sulk": 8; case "asleep": steps.count - 1; default: 0 }
        return steps.indices.contains(i) ? steps[i] : steps.first
    }

    static func seconds(_ steps: [Step]) -> Double { Double(steps.reduce(0) { $0 + $1.time }) / 100 }
}

/// The pet chosen in Settings, its mood, and when it may pop up to say hi.
@Observable
final class Pet {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    enum Mood: String { case asleep, awake, dance, cheer, sulk }
    /// nil = no pet (the default).
    var animal: String? = TopShelfDefaults.store.string(forKey: "petAnimal") {
        didSet { TopShelfDefaults.store.set(animal, forKey: "petAnimal") }
    }
    var name: String = TopShelfDefaults.store.string(forKey: "petName") ?? "" {
        didSet { TopShelfDefaults.store.set(name, forKey: "petName") }
    }
    var popUps: Bool = TopShelfDefaults.store.object(forKey: "petPopUps") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(popUps, forKey: "petPopUps") }
    }
    /// Minutes between pop-ups (15 to 120).
    var popUpMinutes: Double = TopShelfDefaults.store.object(forKey: "petPopUpMinutes") as? Double ?? 45 {
        didSet { TopShelfDefaults.store.set(popUpMinutes, forKey: "petPopUpMinutes") }
    }
    /// A build result makes it cheer or sulk: in the alert, then for a few seconds on the pill.
    private(set) var reaction: Mood?
    @ObservationIgnored private var reactionWork: DispatchWorkItem?
    /// The game it plays while popped up.
    private(set) var game: String?
    @ObservationIgnored private var lastPopUp = Date()

    var displayName: String { name.isEmpty ? (animal ?? "") : name }

    func react(passed: Bool) {
        guard animal != nil else { return }
        reaction = passed ? .cheer : .sulk
        reactionWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.reaction = nil }
        reactionWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + ShelfModel.alertSeconds + 4, execute: w)
    }

    /// Its mood on the pill: a reaction, then music, then something going on, else asleep.
    func mood(music: Bool, busy: Bool) -> Mood { reaction ?? (music ? .dance : busy ? .awake : .asleep) }

    /// True when it is time to pop up: the switch is on, enough minutes went by, and nothing important is on.
    func duePopUp(now: Date = Date(), quiet: Bool) -> Bool {
        animal != nil && popUps && quiet && now.timeIntervalSince(lastPopUp) >= popUpMinutes * 60
    }

    /// Picks one of its games for the pop-up and returns how long it lasts.
    func startPopUp(now: Date = Date()) -> TimeInterval {
        lastPopUp = now
        guard let a = PetArt.shared.animal(animal), let g = a.games.randomElement(), let steps = a.scenes[g] else { game = nil; return 4 }
        game = g
        return PetArt.seconds(steps)
    }
}

/// Draws a pet scene from its start, with any toy in it; the drawing is fitted into the frame given to it.
struct PetView: View {
    let animal: String
    let scene: String
    var animate = true
    @State private var start = Date()
    /// Fast asleep: nothing moves any more, so nothing is redrawn.
    @State private var resting = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !animate || resting)) { tl in
            if let steps = PetArt.shared.steps(animal, scene),
               let s = animate && !resting ? PetArt.step(steps, at: max(0, tl.date.timeIntervalSince(start)), once: scene == "asleep")
                                           : PetArt.still(steps, scene) {
                PetDrawing(animal: animal, scene: scene, step: s)
            }
        }
        .task(id: scene) {
            start = Date(); resting = false
            guard scene == "asleep" else { return }
            try? await Task.sleep(for: .seconds(5))   // falling asleep takes just over 4 seconds
            if !Task.isCancelled { resting = true }
        }
        .accessibilityHidden(true)
    }
}

/// One step of a scene. Its own view, so nothing is drawn again until the step changes.
private struct PetDrawing: View, Equatable {
    let animal: String
    let scene: String
    let step: PetArt.Step

    var body: some View {
        Canvas { g, size in
            guard let a = PetArt.shared.animal(animal), let steps = PetArt.shared.steps(animal, scene) else { return }
            // the box that holds the pet and, in games, the toy's path
            let toys = steps.filter { $0.toy >= 0 }
            let minX = min(0, toys.map(\.toyX).min() ?? 0), minY = min(0, toys.map(\.toyY).min() ?? 0)
            let maxX = max(PetArt.columns, (toys.map(\.toyX).max() ?? 0) + PetArt.toySide)
            let maxY = max(PetArt.rows, (toys.map(\.toyY).max() ?? 0) + PetArt.toySide)
            let k = min(size.width / CGFloat(maxX - minX), size.height / CGFloat(maxY - minY))
            let ox = (size.width - k * CGFloat(maxX - minX)) / 2 - CGFloat(minX) * k
            let oy = (size.height - k * CGFloat(maxY - minY)) / 2 - CGFloat(minY) * k
            func draw(_ cells: [UInt8], columns: Int, at x0: Int, _ y0: Int) {
                let pal = PetArt.shared.palette
                for (i, c) in cells.enumerated() where c > 0 && Int(c) <= pal.count {
                    let r = CGRect(x: ox + CGFloat(x0 + i % columns) * k, y: oy + CGFloat(y0 + i / columns) * k, width: k + 0.3, height: k + 0.3)
                    g.fill(Path(r), with: .color(pal[Int(c) - 1]))
                }
            }
            if a.frames.indices.contains(step.frame) { draw(a.frames[step.frame], columns: PetArt.columns, at: 0, 0) }
            if step.toy >= 0, a.toys.indices.contains(step.toy) { draw(a.toys[step.toy], columns: PetArt.columns, at: step.toyX, step.toyY) }
        }
    }
}
