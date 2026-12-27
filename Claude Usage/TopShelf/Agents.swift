import AppKit
import Network
import Observation
import Security
import SwiftUI

/// Claude Code sessions as their hooks report them: working, idle, or waiting for John.
/// Hooks post to a listener that only this Mac can reach (127.0.0.1) and must carry a secret made on first run.
@Observable
final class Agents {
    // Explicit: an implicit deinit here becomes main-actor isolated and aborts on macOS 15.
    nonisolated deinit {}
    enum State: String { case working = "Working", idle = "Idle", attention = "Needs attention" }
    struct Session: Identifiable, Equatable {
        var id: String
        var parent: String?   // the main session's id when this row is a subagent
        var name: String
        var state: State
        var detail: String
        var updated: Date
    }

    /// A permission request waiting for John: the hook is held open until he answers.
    struct Approval: Identifiable, Equatable {
        var id: String
        var sessionID: String
        var project: String
        var tool: String
        var action: String    // "run a command", "edit a file", …
        var detail: String    // the command, the file, the address
        var key: String       // fingerprint of the tool call, for "always"
        var suggestions: Data?   // Claude's own "don't ask again" rules, applied when John says Always
        var requested: Date
        /// Set when this is Claude's multiple-choice question (AskUserQuestion) rather than a permission request.
        var questions: [Question] = []
        var input: Data? = nil   // the question tool's own input, sent back with John's answers
    }

    /// One of Claude's multiple-choice questions, as the island shows it.
    struct Question: Equatable {
        struct Option: Equatable { var label: String; var note: String }
        var text: String
        var options: [Option]
        var multi: Bool
    }

    /// John's answer. "always" also lets this exact call through without asking again, until Top Shelf quits.
    enum Answer { case allow, always, deny }

    /// What to do with one hook post: answer it now, answer with Claude's decision, or hold it for John.
    enum Handling: Equatable { case done(Int), answer(String), wait(String) }

    static let port: UInt16 = 7823
    /// The port the listener opens: always `port` in the app; the tests use a spare one so a running Top Shelf is never disturbed.
    static var listenPort: UInt16 = port
    static let events = ["UserPromptSubmit", "PostToolUse", "Stop", "Notification", "SessionEnd", "SubagentStart", "SubagentStop",
                         "PermissionRequest", "PreToolUse"]
    /// Events that only need some tools: PreToolUse is wanted only for Claude's multiple-choice question.
    static let matchers = ["PreToolUse": "AskUserQuestion"]
    /// Events whose hook waits for John's answer: a permission request, and Claude's question (the only PreToolUse matched).
    static let waiting: Set<String> = ["PermissionRequest", "PreToolUse"]
    private(set) var sessions: [Session] = []
    private(set) var lastSignal: Date?
    private(set) var listenerProblem: String?
    /// Permission requests waiting for John, oldest first.
    private(set) var pending: [Approval] = []
    /// The question card on show, when the request at the front is one of Claude's questions.
    var question: Approval? { pending.first.flatMap { $0.questions.isEmpty ? nil : $0 } }
    let token: String
    private let dir: URL?
    private var listener: NWListener?
    private var timer: Timer?
    /// Hook connections held open until John answers, and the timer that gives up on each.
    @ObservationIgnored private var held: [String: NWConnection] = [:]
    @ObservationIgnored private var answers: [String: DispatchWorkItem] = [:]
    @ObservationIgnored private var slowTimers: [ObjectIdentifier: DispatchWorkItem] = [:]
    /// Calls John already said "always" to (tool call fingerprints), for this run of Top Shelf.
    @ObservationIgnored private var allowed: Set<String> = []
    /// How long a request waits before Claude asks in the terminal instead. The hook's own timeout is longer.
    static var answerTimeout: TimeInterval = 540
    /// Set by the app: a request arrived and the shelf should show it.
    @ObservationIgnored var onApproval: (() -> Void)?
    /// Set by the app: the `shelf` command reported a finished build.
    @ObservationIgnored var onBuild: ((BuildAlert.Result) -> Void)?
    /// Subagents that just stopped: a late hook post from one must not bring it back (hooks are separate processes).
    private var stopped: [String: Date] = [:]

    // MARK: sounds (main chats only)
    enum Sound { case question, finished }
    /// Set by the app to play the chosen sound; the self-test records instead.
    @ObservationIgnored var onSound: ((Sound) -> Void)?
    @ObservationIgnored private var lastQuestion: [String: Date] = [:]
    @ObservationIgnored private var finishedPlayed: Set<String> = []   // chats that already played "finished" since John's last message
    @ObservationIgnored private var finishPending: Set<String> = []    // chats that finished while their helpers still work
    @ObservationIgnored private var finishFallback: [String: DispatchWorkItem] = [:]
    static let questionGap: TimeInterval = 5
    /// After the last helper stops, the chat normally replies again (and that reply's finish plays); if it stays quiet this long, play anyway.
    static var finishFallbackDelay: TimeInterval = 30

    init(dir: URL?, live: Bool) {
        self.dir = dir
        token = Self.loadOrMakeToken(dir: dir)
        guard live else { return }
        startListener()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.prune(now: Date()) }
    }

    /// What the dot beside the notch shows: attention wins over working; nil when every session is idle.
    var activeState: State? {
        sessions.contains { $0.state == .attention } ? .attention : sessions.contains { $0.state == .working } ? .working : nil
    }

    // MARK: the secret

    /// The hook sends the secret from a file only John's account can read: `X-Top-Shelf-Token: <64 hex>`.
    static func headerFile(_ dir: URL?) -> URL? { dir?.appendingPathComponent("agent-header") }

    static func loadOrMakeToken(dir: URL?) -> String {
        if let f = headerFile(dir), let line = try? String(contentsOf: f, encoding: .utf8),
           let t = line.split(separator: ":").last?.trimmingCharacters(in: .whitespacesAndNewlines), t.count == 64 {
            return t
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { fatalError("no system randomness") }
        let t = bytes.map { String(format: "%02x", $0) }.joined()
        if let f = headerFile(dir) {
            FileManager.default.createFile(atPath: f.path, contents: Data("X-Top-Shelf-Token: \(t)\n".utf8), attributes: [.posixPermissions: 0o600])
        }
        return t
    }

    // MARK: listener

    private func startListener() {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.listenPort)!)
        params.acceptLocalOnly = true
        do { listener = try NWListener(using: params) } catch { listenerProblem = "Could not listen for agents: \(error.localizedDescription)"; return }
        listener?.stateUpdateHandler = { [weak self] state in
            if case .failed(let e) = state { DispatchQueue.main.async { self?.listenerProblem = "Could not listen for agents: \(e.localizedDescription)" } }
        }
        listener?.newConnectionHandler = { [weak self] c in self?.serve(c) }
        listener?.start(queue: .main)
    }

    private func serve(_ c: NWConnection, buffer: Data = Data()) {
        if buffer.isEmpty {
            c.start(queue: .main)
            let t = DispatchWorkItem { c.cancel() }   // no slow or stuck clients
            slowTimers[ObjectIdentifier(c)] = t
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: t)
        }
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, error == nil else {
                self?.cancelSlowTimer(c)
                c.cancel()
                return
            }
            let all = buffer + (data ?? Data())
            switch Self.parse(all) {
            case .incomplete where !done && all.count < Self.maxRequest: self.serve(c, buffer: all)
            case .complete(let req):
                switch self.handle(req, now: Date()) {
                case .done(let status): self.reply(c, status)
                case .answer(let body): self.reply(c, 200, body: body)
                case .wait(let id): self.hold(id, c)
                }
            default: self.reply(c, 400)
            }
        }
    }

    private func cancelSlowTimer(_ c: NWConnection) {
        slowTimers.removeValue(forKey: ObjectIdentifier(c))?.cancel()
    }

    /// Keeps a permission hook's connection open, past the 5 s cut-off, until John answers.
    private func hold(_ id: String, _ c: NWConnection) {
        cancelSlowTimer(c)
        held[id] = c
    }

    private func reply(_ c: NWConnection, _ status: Int, body: String = "") {
        cancelSlowTimer(c)
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found"][status] ?? "Error"
        let text = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        c.send(content: Data(text.utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: request handling (no network, so the self-test can drive it)

    static let maxRequest = 256 * 1024
    struct Request { var method: String; var path: String; var headers: [String: String]; var body: Data }
    enum Parsed { case incomplete, complete(Request), bad }

    static func parse(_ d: Data) -> Parsed {
        guard let end = d.range(of: Data("\r\n\r\n".utf8)) else { return d.count > 16384 ? .bad : .incomplete }
        guard let head = String(data: d[d.startIndex..<end.lowerBound], encoding: .utf8) else { return .bad }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3 else { return .bad }
        var headers: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let colon = l.firstIndex(of: ":") else { return .bad }
            headers[l[..<colon].lowercased()] = l[l.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0, length <= maxRequest else { return .bad }
        let body = d[end.upperBound...]
        if body.count < length { return .incomplete }
        return .complete(Request(method: String(first[0]), path: String(first[1]), headers: headers, body: Data(body.prefix(length))))
    }

    /// Returns what to do with one hook post and updates the sessions.
    func handle(_ r: Request, now: Date) -> Handling {
        guard r.method == "POST", r.path == "/event" || r.path == "/build" else { return .done(404) }
        guard let given = r.headers["x-top-shelf-token"], Self.same(given, token) else { return .done(401) }
        if r.path == "/build" {   // the `shelf` command finished a build or test run
            guard let b = BuildAlert.parse(r.body) else { return .done(400) }
            onBuild?(b)
            return .done(200)
        }
        guard let json = try? JSONSerialization.jsonObject(with: r.body) as? [String: Any],
              let id = json["session_id"] as? String, let event = json["hook_event_name"] as? String else { return .done(400) }
        lastSignal = now
        let oneOff = r.headers["x-claude-entrypoint"]?.hasPrefix("sdk") == true
        // A permission request or a question from one of John's chats holds the hook open until he answers in the shelf,
        // so Claude waits for him there instead of in the terminal. Helpers and background runs answer nothing.
        // an older install posts questions from a hook that does not wait, so the terminal keeps those
        let asksQuestion = event == "PreToolUse" && json["tool_name"] as? String == "AskUserQuestion" && r.headers["x-top-shelf-waits"] != nil
        if event == "PermissionRequest" || asksQuestion, !oneOff, Self.agentID(json) == nil {
            return ask(json, event: event, sessionID: id, now: now, oneOff: oneOff)
        }
        apply(id: id, event: event, json: json, now: now, oneOff: oneOff)
        return .done(200)
    }

    /// Puts a permission request on the shelf and keeps Claude waiting for John's answer.
    private func ask(_ json: [String: Any], event: String, sessionID: String, now: Date, oneOff: Bool) -> Handling {
        let cwd = json["cwd"] as? String ?? ""
        if Self.isHelperFolder(cwd) { return .done(200) }
        let tool = json["tool_name"] as? String ?? "a tool"
        let input = json["tool_input"] as? [String: Any] ?? [:]
        // Questions are answered from their PreToolUse hook; a permission prompt for one, if Claude shows it, stays in the terminal.
        if event == "PermissionRequest" && tool == "AskUserQuestion" { return .done(200) }
        let questions = event == "PreToolUse" ? Self.questions(input) : []
        if event == "PreToolUse" && questions.isEmpty {   // a question the island cannot read: the terminal asks it as usual
            apply(id: sessionID, event: event, json: json, now: now, oneOff: oneOff)
            return .done(200)
        }
        let key = Self.fingerprint(tool, input)
        if questions.isEmpty, allowed.contains(key) { return .answer(Self.body(.allow)) }   // John said "always" to this exact call
        var a = Approval(id: UUID().uuidString, sessionID: sessionID, project: Self.projectName(cwd), tool: tool,
                         action: Self.action(tool), detail: Self.detail(tool, input), key: key,
                         suggestions: Self.suggestions(json), requested: now)
        if !questions.isEmpty {
            a.questions = questions
            a.input = try? JSONSerialization.data(withJSONObject: input)
            a.action = "has a question"
            a.detail = questions[0].text
        }
        sounds(id: sessionID, event: event, json: json, now: now)   // the question sound, once
        apply(id: sessionID, event: "Notification",
              json: ["notification_type": "permission_prompt", "message": a.action, "cwd": cwd], now: now, oneOff: oneOff)
        if let i = sessions.firstIndex(where: { $0.id == sessionID }) {
            sessions[i].detail = (a.questions.isEmpty ? "wants to " : "") + a.action + (a.detail.isEmpty ? "" : ": " + a.detail)
            sessions[i].updated = now
        }
        pending.append(a)
        let work = DispatchWorkItem { [weak self] in self?.finish(a.id, body: "") }   // no answer: Claude asks in the terminal
        answers[a.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.answerTimeout, execute: work)
        onApproval?()
        return .wait(a.id)
    }

    /// John's answer for a waiting request. The held hook returns it to Claude, which carries on (or stops).
    /// Returns the body Claude is given, or nil when the request is no longer waiting.
    @discardableResult
    func decide(_ id: String, _ answer: Answer) -> String? {
        guard let a = pending.first(where: { $0.id == id }), a.questions.isEmpty else { return nil }
        if answer == .always { allowed.insert(a.key) }
        let body = Self.body(answer, suggestions: a.suggestions)
        finish(id, body: body)
        return body
    }

    /// John's answers to a question card: question text to the chosen label (several joined with ", ") or his own words.
    /// Returns the body Claude is given, or nil when the question is no longer waiting.
    @discardableResult
    func answer(_ id: String, _ replies: [String: String]) -> String? {
        guard let a = pending.first(where: { $0.id == id }), !a.questions.isEmpty else { return nil }
        let body = Self.questionBody(a.input, replies)
        finish(id, body: body)
        return body
    }

    /// "Answer in the terminal": the held hook returns nothing, so Claude Code shows the question there as usual.
    func askInTerminal(_ id: String) { finish(id, body: "") }

    /// Claude Code's answer for the question hook: the question tool's own input plus `answers`, allowed to run.
    static func questionBody(_ input: Data?, _ replies: [String: String]) -> String {
        var updated = input.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        updated["answers"] = replies
        let root: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PreToolUse", "permissionDecision": "allow",
                                                          "updatedInput": updated]]
        guard let data = try? JSONSerialization.data(withJSONObject: root) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The questions in AskUserQuestion's input; empty when any of them cannot be read, so the terminal asks instead.
    static func questions(_ input: [String: Any]) -> [Question] {
        guard let list = input["questions"] as? [[String: Any]], !list.isEmpty else { return [] }
        let out: [Question] = list.compactMap { q in
            guard let text = q["question"] as? String, !text.isEmpty,
                  let options = (q["options"] as? [[String: Any]])?.compactMap({ o -> Question.Option? in
                      guard let label = o["label"] as? String, !label.isEmpty else { return nil }
                      return Question.Option(label: label, note: o["description"] as? String ?? "")
                  }), !options.isEmpty else { return nil }
            return Question(text: text, options: options, multi: q["multiSelect"] as? Bool ?? false)
        }
        return out.count == list.count ? out : []
    }

    /// Claude Code's answer for the permission hook: an empty body means "ask in the terminal".
    static func body(_ answer: Answer, suggestions: Data? = nil) -> String {
        var decision: [String: Any] = ["behavior": answer == .deny ? "deny" : "allow"]
        if answer == .deny {
            decision["message"] = "Denied in Top Shelf"
        } else if answer == .always {
            let rules = allowRules(suggestions)
            if !rules.isEmpty { decision["updatedPermissions"] = rules }   // Claude stops asking for this itself
        }
        let root: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
        guard let data = try? JSONSerialization.data(withJSONObject: root) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Claude's suggested rules for this request, kept for an Always answer.
    static func suggestions(_ json: [String: Any]) -> Data? {
        guard let list = json["permission_suggestions"] as? [[String: Any]], !list.isEmpty else { return nil }
        return try? JSONSerialization.data(withJSONObject: list)
    }

    /// Only the "add an allow rule" suggestions: Always must never switch permission modes or deny anything.
    static func allowRules(_ suggestions: Data?) -> [[String: Any]] {
        guard let suggestions,
              let list = try? JSONSerialization.jsonObject(with: suggestions) as? [[String: Any]] else { return [] }
        return list.filter { ($0["type"] as? String) == "addRules" && ($0["behavior"] as? String) == "allow" }
    }

    /// Sends the answer (or nothing) and takes the request off the shelf.
    private func finish(_ id: String, body: String) {
        answers.removeValue(forKey: id)?.cancel()
        pending.removeAll { $0.id == id }
        if let c = held.removeValue(forKey: id) { reply(c, 200, body: body) }
    }

    /// The chat moved on: anything still waiting for it was answered (or abandoned) in the terminal.
    private func finishWaiting(sessionID: String) {
        for a in pending.filter({ $0.sessionID == sessionID }) { finish(a.id, body: "") }
    }

    /// Main sessions and their subagents. Events from inside a subagent carry its `agent_id`; the subagent gets its own
    /// row under its session. A session counts as busy only for its own work: handing a job to a subagent leaves it
    /// waiting (not counted) until it does something itself again, so one subagent at work reads 1, not 2.
    private func apply(id: String, event: String, json: [String: Any], now: Date, oneOff: Bool = false) {
        // Helper sessions run by plugins (the remember plugin's summarizer) work in the system temporary folder; not John's chats.
        if let cwd = json["cwd"] as? String, Self.isHelperFolder(cwd) { return }
        // The tool ran, a new turn started, or the chat ended: nothing is waiting for John any more.
        if ["UserPromptSubmit", "PostToolUse", "Stop"].contains(event) { finishWaiting(sessionID: id) }
        let agent = Self.agentID(json)
        let kind = (json["agent_type"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Subagent"
        if agent == nil && !oneOff { sounds(id: id, event: event, json: json, now: now) }   // John's chats only, not background runs
        switch event {
        case "SessionEnd":
            finishWaiting(sessionID: id)
            sessions.removeAll { $0.id == id || $0.parent == id }
            lastQuestion[id] = nil; finishedPlayed.remove(id); finishPending.remove(id); finishFallback.removeValue(forKey: id)?.cancel()
            return
        case "SubagentStop":
            if let agent { sessions.removeAll { $0.id == agent }; stopped[agent] = now }
            stopped = stopped.filter { now.timeIntervalSince($0.value) < 60 }
            if finishPending.contains(id), !sessions.contains(where: { $0.parent == id }) { scheduleFinishFallback(id) }
            return
        default: break
        }
        if let agent, stopped[agent] != nil { return }
        let update: (State, String)?
        switch event {
        case "UserPromptSubmit", "SubagentStart": update = (.working, "working")
        case "PostToolUse": update = (.working, Self.activity(json["tool_name"] as? String))
        case "Stop": update = (.idle, "finished its turn")
        case "Notification":
            switch json["notification_type"] as? String {
            case "permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "agent_needs_input":
                update = (.attention, json["message"] as? String ?? "needs you")
            case "idle_prompt": update = (.idle, "waiting for you")
            default: update = nil
            }
        default: update = nil
        }
        guard let update else { return }
        let who = agent == nil ? "Claude Code" : kind
        let detail = update.0 == .attention ? update.1 : "\(who), \(update.1)"
        let name = agent == nil ? (json["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code" : kind
        upsert(Session(id: agent ?? id, parent: agent == nil ? nil : id, name: name, state: update.0, detail: detail, updated: now))
        if agent != nil, let i = sessions.firstIndex(where: { $0.id == id }) {
            if event == "SubagentStart", sessions[i].state == .working { sessions[i].state = .idle; sessions[i].detail = "Claude Code, waiting on a subagent" }
            sessions[i].updated = now   // keeps the session (and so its subagents) from being pruned as quiet
        } else if agent != nil {
            let cwdName = (json["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Claude Code"
            upsert(Session(id: id, parent: nil, name: cwdName, state: .idle, detail: "Claude Code, waiting on a subagent", updated: now))
        }
        prune(now: now)
    }

    /// Question: the instant signals only (a permission prompt, Claude's multiple-choice question, a connected tool's form),
    /// at most one per chat every few seconds. Finished: once per message John sends, held back while the chat's helpers work.
    private func sounds(id: String, event: String, json: [String: Any], now: Date) {
        if ["UserPromptSubmit", "PostToolUse", "PreToolUse", "PermissionRequest", "Stop"].contains(event) {
            finishFallback.removeValue(forKey: id)?.cancel()   // the chat is working again; its own finish will play
        }
        switch event {
        case "UserPromptSubmit":
            finishedPlayed.remove(id); finishPending.remove(id)
        case "PermissionRequest", "PreToolUse", "Notification":
            let asks = event == "PermissionRequest"
                || (event == "PreToolUse" && json["tool_name"] as? String == "AskUserQuestion")
                || ["elicitation_dialog", "elicitation_url_dialog"].contains(json["notification_type"] as? String ?? "")
            guard asks, lastQuestion[id].map({ now.timeIntervalSince($0) >= Self.questionGap }) ?? true else { return }
            lastQuestion[id] = now
            onSound?(.question)
        case "Stop":
            if helpersWorking(id: id, json: json) { finishPending.insert(id); return }
            finishPending.remove(id)
            playFinished(id)
        default: break
        }
    }

    private func playFinished(_ id: String) {
        guard !finishedPlayed.contains(id) else { return }
        finishedPlayed.insert(id)
        onSound?(.finished)
    }

    /// Helpers still running: Claude's own list when the Stop carries it, otherwise the helper rows seen so far.
    private func helpersWorking(id: String, json: [String: Any]) -> Bool {
        if let tasks = json["background_tasks"] as? [[String: Any]] {
            // any helper not yet in a finished state (the docs don't list the status values)
            let done: Set<String> = ["completed", "complete", "failed", "killed", "cancelled", "canceled", "stopped", "error"]
            return tasks.contains { $0["type"] as? String == "subagent" && !done.contains(($0["status"] as? String ?? "").lowercased()) }
        }
        return sessions.contains { $0.parent == id }
    }

    private func scheduleFinishFallback(_ id: String) {
        finishFallback[id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.finishPending.contains(id) else { return }
            self.finishPending.remove(id); self.finishFallback[id] = nil
            self.playFinished(id)
        }
        finishFallback[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.finishFallbackDelay, execute: work)
    }

    private func upsert(_ s: Session) {
        sessions.removeAll { $0.id == s.id }
        sessions.insert(s, at: 0)
    }

    /// Main sessions newest first, each followed by its subagents.
    var ordered: [Session] {
        sessions.filter { $0.parent == nil }.flatMap { main in [main] + sessions.filter { $0.parent == main.id } }
    }

    /// Sessions and subagents that are working or waiting for John: the number beside the notch.
    var activeCount: Int { sessions.filter { $0.state != .idle }.count }


    static func isHelperFolder(_ cwd: String) -> Bool {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
        return URL(fileURLWithPath: cwd).resolvingSymlinksInPath().path.hasPrefix(tmp)
    }

    static func agentID(_ json: [String: Any]) -> String? {
        (json["agent_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func projectName(_ cwd: String) -> String {
        cwd.isEmpty ? "Claude Code" : URL(fileURLWithPath: cwd).lastPathComponent
    }

    /// What the tool is about to do, in the words the card uses: "run a command", "edit a file", …
    static func action(_ tool: String) -> String {
        if tool.hasPrefix("mcp__"), let name = tool.split(separator: "__").last { return "use " + name }
        switch tool {
        case "Bash", "BashOutput", "KillShell": return "run a command"
        case "Edit", "Write", "MultiEdit", "NotebookEdit": return "edit a file"
        case "Read", "Grep", "Glob": return "read a file"
        case "WebFetch": return "fetch a page"
        case "WebSearch": return "search the web"
        default: return "use " + tool
        }
    }

    /// The one line under the project name: the command, the file, the address, the words looked for.
    static func detail(_ tool: String, _ input: [String: Any]) -> String {
        func text(_ key: String) -> String? { (input[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        var s = text("command") ?? text("file_path") ?? text("path") ?? text("url") ?? text("query")
        if s == nil, let p = text("pattern") { s = "“\(p)”" }
        if s == nil, !input.isEmpty { s = compact(input) }
        let out = s ?? ""
        return out.count > 160 ? String(out.prefix(159)) + "…" : out
    }

    /// A small, stable JSON one-liner for tools with no obvious field.
    static func compact(_ input: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]) else { return "" }
        return String(decoding: d, as: UTF8.self)
    }

    /// A fingerprint of one tool call, for "always" answers.
    static func fingerprint(_ tool: String, _ input: [String: Any]) -> String {
        tool + "\u{0}" + compact(input)
    }

    static func activity(_ tool: String?) -> String {
        switch tool {
        case "Edit", "Write", "MultiEdit", "NotebookEdit": "editing files"
        case "Bash": "running commands"
        case "Read", "Grep", "Glob": "reading files"
        case "WebFetch", "WebSearch": "searching the web"
        default: "working"
        }
    }

    /// Sessions quiet for over an hour leave the list (a closed terminal sends nothing).
    func prune(now: Date) {
        sessions.removeAll { now.timeIntervalSince($0.updated) > 3600 }
        let mains = Set(sessions.filter { $0.parent == nil }.map(\.id))
        sessions.removeAll { $0.parent.map { !mains.contains($0) } ?? false }   // subagents never outlive their session
    }

    /// Compares secrets without stopping at the first difference.
    static func same(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    // MARK: one-click hook install

    /// The command every hook runs: post the event in the background, never slow Claude down, never fail it.
    /// It also passes how Claude was started: "cli" for a chat window, "sdk-…" for one-off background runs (claude -p, tools, tests).
    static let hookCommand = #"curl -s -m 2 -o /dev/null -H @"$HOME/Library/Application Support/Top Shelf/agent-header" -H "X-Claude-Entrypoint: ${CLAUDE_CODE_ENTRYPOINT:-}" -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:7823/event || true"#
    /// The permission hook waits for John's answer and prints it as Claude Code's decision. It gives up before the
    /// hook's own timeout, and prints nothing then, so Claude asks in the terminal as it always did.
    static let approvalCommand = #"curl -s -m 570 -H @"$HOME/Library/Application Support/Top Shelf/agent-header" -H 'X-Top-Shelf-Waits: 1' -H "X-Claude-Entrypoint: ${CLAUDE_CODE_ENTRYPOINT:-}" -H 'Content-Type: application/json' --data-binary @- http://127.0.0.1:7823/event || true"#
    static let marker = "127.0.0.1:7823/event"

    static func command(for event: String) -> String { waiting.contains(event) ? approvalCommand : hookCommand }

    /// The hook entry for an event. Only the hooks that wait for John's answer may not be async.
    static func hookEntry(_ event: String) -> [String: Any] {
        if waiting.contains(event) { return ["type": "command", "command": approvalCommand, "timeout": hookTimeout] }
        return ["type": "command", "command": hookCommand, "async": true, "timeout": 5]
    }

    /// Claude Code kills a hook after its timeout; this one outlasts Top Shelf's own wait.
    static var hookTimeout: Int { Int(answerTimeout.rounded()) + 60 }

    /// True only when every event Top Shelf listens to is connected (an older install lacks the subagent events).
    static func hooksInstalled(settings: URL) -> Bool {
        guard let data = try? Data(contentsOf: settings),
              let hooks = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { e in   // the current command, so an older install is offered the update
            (hooks[e] as? [[String: Any]] ?? []).contains { g in
                (g["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String) == command(for: e) }
            }
        }
    }

    enum InstallError: Error { case unreadable, unwritable }

    /// Writes a file that never exists with looser permissions than `mode`, not even for a moment:
    /// a new file is created with the mode, filled, then renamed over the target. `replace: false` refuses an existing target.
    static func writeKeepingPrivate(_ data: Data, to url: URL, mode: Int, replace: Bool = true) throws {
        if !replace && FileManager.default.fileExists(atPath: url.path) { throw InstallError.unwritable }
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).top-shelf-\(UUID().uuidString)")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, mode_t(mode))
        guard fd >= 0 else { throw InstallError.unwritable }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try h.write(contentsOf: data)
            try h.synchronize()
            try h.close()
            guard fchmodIfNeeded(tmp, mode), rename(tmp.path, url.path) == 0 else { throw InstallError.unwritable }
        } catch {
            unlink(tmp.path)
            throw error
        }
    }

    /// Rewrites the settings file itself (same file, same permissions) instead of swapping in a new one:
    /// Claude Code sessions that are already open watch the file and miss a swapped-in replacement.
    /// shortcut: a crash mid-write could leave the file half-written; the backup made just before covers that.
    static func writeInPlace(_ data: Data, to url: URL, mode: Int) throws {
        let exists = FileManager.default.fileExists(atPath: url.path)
        let fd = open(url.path, exists ? (O_WRONLY | O_TRUNC) : (O_WRONLY | O_CREAT | O_EXCL), mode_t(mode))
        guard fd >= 0 else { throw InstallError.unwritable }
        let h = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try h.write(contentsOf: data)
        try h.synchronize()
        try h.close()
        if !exists { guard fchmodIfNeeded(url, mode) else { throw InstallError.unwritable } }
    }

    /// open() trims the mode by the umask; set it exactly so a 0640 original stays 0640.
    private static func fchmodIfNeeded(_ url: URL, _ mode: Int) -> Bool { chmod(url.path, mode_t(mode)) == 0 }

    /// Backs up Claude Code's settings file, then adds the Top Shelf hooks (once; existing hooks are kept).
    /// Returns the backup's location (nil when there was no settings file yet).
    @discardableResult
    static func installHooks(settings: URL, now: Date = Date()) throws -> URL? {
        let fm = FileManager.default
        var root: [String: Any] = [:]
        var backup: URL?
        // Claude Code's settings can hold secrets: the backup and the new file keep the original's permissions (0600 if new).
        var mode = 0o600
        if fm.fileExists(atPath: settings.path) {
            mode = (try fm.attributesOfItem(atPath: settings.path)[.posixPermissions] as? Int) ?? 0o600
            let data = try Data(contentsOf: settings)
            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw InstallError.unreadable }
            root = obj
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss"
            let stamp = f.string(from: now)
            let b = settings.deletingLastPathComponent().appendingPathComponent("settings.json.top-shelf-backup-\(stamp)")
            try writeKeepingPrivate(data, to: b, mode: mode, replace: false)
            backup = b
        } else {
            try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in events {
            var groups = hooks[event] as? [[String: Any]] ?? []
            // an older Top Shelf hook is brought up to date in place, never added twice
            groups = groups.map { g in
                var g = g
                g["hooks"] = (g["hooks"] as? [[String: Any]] ?? []).map { h in
                    var h = h
                    // only Top Shelf's own curl command, never a script of John's that posts to the same address
                    if let c = h["command"] as? String, c.hasPrefix("curl "), c.contains(marker) {
                        h["command"] = Self.command(for: event)
                        if waiting.contains(event) {   // an older install posted and forgot; this one waits
                            h["async"] = nil
                            h["timeout"] = Self.hookTimeout
                        }
                    }
                    return h
                }
                return g
            }
            let present = groups.contains { g in
                (g["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String)?.contains(marker) == true }
            }
            if !present {
                var g: [String: Any] = ["hooks": [Self.hookEntry(event)]]
                if let m = matchers[event] { g["matcher"] = m }
                groups.append(g)
            }
            hooks[event] = groups
        }
        root["hooks"] = hooks
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
        try writeInPlace(out, to: settings, mode: mode)
        return backup
    }

    static var claudeSettings: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json") }
}

struct AgentsPage: View {
    let model: ShelfModel
    @State private var installNote: String?
    @State private var installed = Agents.hooksInstalled(settings: Agents.claudeSettings)

    var body: some View {
        let agents = model.agents
        if let q = agents.question { QuestionCard(model: model, ask: q).id(q.id) } else { list(agents) }
    }

    private func list(_ agents: Agents) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let a = agents.pending.first { approvalCard(a) }
            if agents.sessions.isEmpty {
                Text(installed ? "No Claude Code sessions right now." : "Top Shelf can show what your Claude Code sessions are doing.")
                    .font(Look.small).foregroundStyle(Look.dim)
            }
            ScrollView {
                VStack(spacing: 6) { ForEach(agents.ordered) { row($0) } }
            }
            .scrollIndicators(.never)
            HStack {
                Text(footer(agents)).font(Look.small).foregroundStyle(Look.dim).lineLimit(1)
                Spacer()
                if !installed {
                    Button("Connect Claude Code") { install() }
                        .buttonStyle(.plain).font(Look.small)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Look.blue, in: Capsule())
                }
            }
        }
    }

    /// The request Claude is waiting on: what it wants to do, and John's answer.
    private func approvalCard(_ a: Agents.Approval) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(Look.orange).frame(width: 7, height: 7)
                Text(a.project).font(Look.title).lineLimit(1)
                Text(a.action).font(Look.small).foregroundStyle(Look.dim).lineLimit(1)
                Spacer(minLength: 6)
                if model.agents.pending.count > 1 {
                    Text("\(model.agents.pending.count) waiting").font(Look.small).foregroundStyle(Look.orange).fixedSize()
                }
            }
            Text(a.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.white.opacity(0.9))
                .lineLimit(1).truncationMode(.middle)
            HStack(spacing: 6) {
                answer("Allow", .allow, a, filled: true)
                answer("Always", .always, a, filled: false)
                answer("Deny", .deny, a, filled: false)
                Spacer(minLength: 4)
                Text("Claude is waiting").font(.system(size: 10)).foregroundStyle(Look.dim).lineLimit(1)
            }
        }
        .padding(.horizontal, 11).padding(.vertical, 7)
        .background(Look.cardGradient, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Look.orange.opacity(0.55), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private func answer(_ title: String, _ kind: Agents.Answer, _ a: Agents.Approval, filled: Bool) -> some View {
        Button(title) {
            model.agents.decide(a.id, kind)
            if model.agents.pending.isEmpty { model.close() }   // the next request keeps the shelf open
        }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(filled ? Color.white : Color(white: 0.9))
            .padding(.horizontal, 10).frame(height: 20)
            .background(filled ? Look.blue : Look.button, in: Capsule())
            .contentShape(Capsule())
            .help(kind == .always ? "Allow this and stop asking for it in this project" : title)
    }

    private func row(_ s: Agents.Session) -> some View {
        if s.parent != nil { return AnyView(subRow(s)) }
        return AnyView(HStack(spacing: 10) {
            Circle().fill(s.state == .attention ? Look.orange : s.state == .working ? Look.green : Look.dim).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 0) {
                Text(s.name).font(Look.title).lineLimit(1)
                Text(s.detail).font(Look.small).foregroundStyle(Look.dim).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(s.state.rawValue).font(Look.small)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(s.state == .attention ? Look.orange : s.state == .working ? Look.green : Look.dim)
                .background((s.state == .attention ? Look.orange : s.state == .working ? Look.green : Look.dim).opacity(0.2), in: Capsule())
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Look.cardGradient, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine))
    }

    /// A subagent: one line under its session.
    private func subRow(_ s: Agents.Session) -> some View {
        HStack(spacing: 8) {
            Circle().fill(s.state == .attention ? Look.orange : s.state == .working ? Look.green : Look.dim).frame(width: 6, height: 6)
            Text(s.detail).font(Look.small).foregroundStyle(Look.dim).lineLimit(1)
            Spacer(minLength: 8)
            Text(s.state.rawValue).font(.system(size: 10)).foregroundStyle(s.state == .attention ? Look.orange : s.state == .working ? Look.green : Look.dim)
        }
        .padding(.horizontal, 12).frame(height: 24)
        .padding(.leading, 24)
        .accessibilityElement(children: .combine)
    }

    private func footer(_ a: Agents) -> String {
        if let p = a.listenerProblem { return p }
        if let note = installNote { return note }
        guard let t = a.lastSignal else { return installed ? "Connected. No signal yet." : "Not connected yet." }
        return "Last signal " + t.formatted(.relative(presentation: .named))
    }

    private func install() {
        do {
            let backup = try Agents.installHooks(settings: Agents.claudeSettings)
            installed = true
            installNote = backup == nil ? "Connected. New Claude Code sessions will show here."
                                        : "Connected. Your old Claude Code settings were saved as a backup."
        } catch {
            installNote = "Could not connect: Claude Code's settings file could not be read. Nothing was changed."
        }
    }
}

/// Claude's multiple-choice question, Skylight-style: one question at a time, a click answers it, or type your own words.
/// Several choices allowed: tick boxes and a Send button. "Answer in the terminal" hands it back to Claude Code.
struct QuestionCard: View {
    let model: ShelfModel
    let ask: Agents.Approval
    @State private var step = 0
    @State private var replies: [String: String] = [:]
    @State private var ticked: Set<Int> = []
    @State private var typed = ""
    @State private var hovered: Int?

    var body: some View {
        let q = ask.questions[min(step, ask.questions.count - 1)]
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                Text("!").font(.system(size: 13, weight: .heavy)).foregroundStyle(Look.amber)
                    .frame(width: 26, height: 26).background(Color(red: 0x2b / 255, green: 0x21 / 255, blue: 0x16 / 255), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Claude · \(ask.project)").font(Look.title).lineLimit(1)
                    Text("Has a question").font(Look.small).foregroundStyle(Look.amber)
                }
                Spacer(minLength: 6)
                if ask.questions.count > 1 {
                    Text("\(step + 1) of \(ask.questions.count)").font(Look.small).foregroundStyle(Look.dim).fixedSize()
                }
            }
            Text(q.text).font(.system(size: 14, weight: .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in option(i, o, q) }
                }
            }
            .scrollIndicators(.never)
            HStack(spacing: 6) {
                TextField("Something else", text: $typed).textFieldStyle(.plain).font(.system(size: 12))
                    .onSubmit { sendTyped(q) }
                Button { sendTyped(q) } label: {
                    Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22).background(Color(white: 0.23), in: Circle())
                }
                .buttonStyle(.plain).disabled(typedAnswer.isEmpty).accessibilityLabel("Send your own answer")
            }
            .padding(.leading, 12).padding(.trailing, 4).frame(height: 30)
            .background(Look.button, in: RoundedRectangle(cornerRadius: 11))
            HStack(spacing: 8) {
                if q.multi {
                    Button(step + 1 < ask.questions.count ? "Next" : "Send") {
                        send(ticked.sorted().map { q.options[$0].label }.joined(separator: ", "), q)
                    }
                    .buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 22)
                    .background(ticked.isEmpty ? Look.button : Look.blue, in: Capsule())
                    .disabled(ticked.isEmpty)
                }
                Spacer()
                Button("Answer in the terminal") {
                    model.agents.askInTerminal(ask.id)
                    if model.agents.pending.isEmpty { model.close() }
                }
                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Look.dim)
                .help("Claude shows this question in the terminal instead")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var typedAnswer: String { typed.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func option(_ i: Int, _ o: Agents.Question.Option, _ q: Agents.Question) -> some View {
        let on = ticked.contains(i) || hovered == i
        return Button {
            if q.multi { if ticked.contains(i) { ticked.remove(i) } else { ticked.insert(i) } } else { send(o.label, q) }
        } label: {
            HStack(spacing: 8) {
                if q.multi { Image(systemName: ticked.contains(i) ? "checkmark.square.fill" : "square").font(.system(size: 13)) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(o.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !o.note.isEmpty {
                        Text(o.note).font(Look.small).foregroundStyle(on ? Color.black.opacity(0.6) : Look.dim).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(on ? Color.white : Color(white: 0x1c / 255), in: RoundedRectangle(cornerRadius: 11))
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
        .accessibilityAddTraits(ticked.contains(i) ? .isSelected : [])
    }

    private func sendTyped(_ q: Agents.Question) {
        guard !typedAnswer.isEmpty else { return }
        send(typedAnswer, q)
    }

    /// Records this question's answer, then shows the next one or sends them all to Claude.
    private func send(_ answer: String, _ q: Agents.Question) {
        replies[q.text] = answer
        typed = ""; ticked = []; hovered = nil
        if step + 1 < ask.questions.count { step += 1; return }
        model.agents.answer(ask.id, replies)
        if model.agents.pending.isEmpty { model.close() }   // the next request keeps the shelf open
    }
}
