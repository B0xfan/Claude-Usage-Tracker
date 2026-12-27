import Foundation
import Observation

/// Work rounds with breaks between them (25 and 5 minutes to start), four rounds, then it stops.
@Observable
final class FocusTimer {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    enum Phase: Equatable { case work, rest }
    static let rounds = 4

    var workMinutes: Double = TopShelfDefaults.store.object(forKey: "focusWork") as? Double ?? 25 {
        didSet { TopShelfDefaults.store.set(workMinutes, forKey: "focusWork") }
    }
    var breakMinutes: Double = TopShelfDefaults.store.object(forKey: "focusBreak") as? Double ?? 5 {
        didSet { TopShelfDefaults.store.set(breakMinutes, forKey: "focusBreak") }
    }
    var pauseMusic: Bool = TopShelfDefaults.store.object(forKey: "focusPauseMusic") as? Bool ?? true {
        didSet { TopShelfDefaults.store.set(pauseMusic, forKey: "focusPauseMusic") }
    }

    private(set) var phase: Phase = .work
    private(set) var round = 1
    /// When the running phase ends; nil while paused or stopped.
    private(set) var endsAt: Date?
    /// Seconds left in a paused phase; nil while running or stopped.
    private(set) var pausedLeft: TimeInterval?
    /// A phase ended: (the phase that ended, the round it was in). The model shows the alert and pauses music.
    @ObservationIgnored var onPhaseEnd: ((Phase, Int) -> Void)?
    @ObservationIgnored private var timer: Timer?

    var isRunning: Bool { endsAt != nil }
    /// Running or paused: shown on the pill.
    var isOn: Bool { endsAt != nil || pausedLeft != nil }
    var inWork: Bool { isRunning && phase == .work }

    func left(at now: Date = Date()) -> TimeInterval {
        if let endsAt { return max(0, endsAt.timeIntervalSince(now)) }
        return pausedLeft ?? workMinutes * 60
    }

    func start(now: Date = Date()) {
        if let p = pausedLeft { endsAt = now.addingTimeInterval(p); pausedLeft = nil }
        else if endsAt == nil { phase = .work; round = 1; endsAt = now.addingTimeInterval(workMinutes * 60) }
        tickEverySecond()
    }

    func pause(now: Date = Date()) {
        guard let e = endsAt else { return }
        pausedLeft = max(0, e.timeIntervalSince(now)); endsAt = nil
        timer?.invalidate(); timer = nil
    }

    /// Ends the running phase now: work goes to its break, a break to the next round.
    func skip(now: Date = Date()) { if isOn { advance(now: now) } }

    func reset() {
        endsAt = nil; pausedLeft = nil; phase = .work; round = 1
        timer?.invalidate(); timer = nil
    }

    /// Called every second while running; moves on when the time is up.
    func tick(now: Date = Date()) {
        guard let e = endsAt, now >= e else { return }
        advance(now: now)
    }

    private func advance(now: Date) {
        let ended = phase, inRound = round
        let wasPaused = pausedLeft != nil
        pausedLeft = nil
        if phase == .work {
            phase = .rest; endsAt = now.addingTimeInterval(breakMinutes * 60)
        } else if round < Self.rounds {
            round += 1; phase = .work; endsAt = now.addingTimeInterval(workMinutes * 60)
        } else {
            reset()
        }
        if wasPaused, endsAt != nil { pause(now: now) }   // skipping while paused stays paused
        onPhaseEnd?(ended, inRound)
    }

    private func tickEverySecond() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    static func clock(_ s: TimeInterval) -> String {
        let n = Int(s.rounded(.up))
        return String(format: "%d:%02d", n / 60, n % 60)
    }
}
