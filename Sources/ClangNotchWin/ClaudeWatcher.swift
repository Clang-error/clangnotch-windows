import Foundation

/// The Windows side of the Mac app's ClaudeCodeManager, cut to what the pill needs: finds the
/// transcripts written lately, reads their new lines through the shared `ClaudeLine` and
/// `ClaudeTurnReader`, and keeps a `ClaudeCodeState` per session.
final class ClaudeWatcher {
    private struct Watched {
        let file: URL
        let tail: SessionFileTail
        var reader = ClaudeTurnReader()
        var state = ClaudeCodeState()
    }

    /// Sessions written within 쉬는 세션이 목록에 남는 시간 are listed in the open notch, Codex's
    /// and Antigravity's too.
    static var listedFor: TimeInterval { TimeInterval(settings.sessionKeepMinutes * 60) }
    /// The same limits as the Mac manager's.
    static let staleLineAfter: TimeInterval = 120
    static let turnSafetyTimeout: TimeInterval = 300
    static let historyTailBytes: UInt64 = 50 * 1024

    private let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude").appendingPathComponent("projects")
    private var sessions: [String: Watched] = [:]
    private var lastScan = Date.distantPast
    /// Transcripts made after this are read from their start: all of it is the session now.
    private let started = Date()
    private(set) var lastDone: (turn: CompletedTurn, at: Date)?

    func poll(now: Date) {
        if now.timeIntervalSince(lastScan) >= 3 {
            lastScan = now
            scan(now: now)
        }
        for id in Array(sessions.keys) { readNew(id, now: now) }
        settle(now: now)
    }

    /// The session the pill speaks for: the one at work that was written last.
    var current: ClaudeCodeState? {
        sessions.values.map(\.state).filter(\.isActive)
            .max { ($0.lastUpdateTime ?? .distantPast) < ($1.lastUpdateTime ?? .distantPast) }
    }

    /// The folder a session runs in, which names it.
    private static func folder(_ session: Watched) -> String {
        session.state.cwd.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init)
            ?? session.file.deletingLastPathComponent().lastPathComponent
    }

    /// A session's title and folder, as the Mac's dropdowns name it.
    func label(for id: String) -> SessionLabel {
        guard let session = sessions[id] else { return SessionLabel(title: nil, folder: "") }
        return SessionLabel(title: session.state.title, folder: Self.folder(session))
    }

    func entrypoint(for id: String) -> ClaudeEntrypoint? { sessions[id]?.state.entrypoint }

    /// Claude's own picker for a question is up.
    func asking(in id: String) -> Bool {
        sessions[id]?.state.pendingInputRequests.contains { !$0.isWrapUp } == true
    }

    /// Claude's `Notification` hook, as the Mac's `handleNotificationHook` takes it: a permission prompt
    /// shows Needs OK in the wings; an MCP form or a background agent's wait comes down as a 질문 드롭다운
    /// with nothing to pick. `idle_prompt` isn't asked for: every finished session would sit there.
    static let attentionTypes = ["elicitation_dialog", "elicitation_url_dialog", "agent_needs_input", "permission_prompt"]

    func notify(_ body: Data, now: Date) {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let path = json["transcript_path"] as? String, let type = json["notification_type"] as? String,
              Self.attentionTypes.contains(type) else { return }
        let id = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        // A new session's first prompt can beat the scan.
        if sessions[id] == nil { scan(now: now) }
        readNew(id, now: now)
        guard var session = sessions[id], !session.state.isAwaitingInput else { return }
        if type == "permission_prompt" {
            session.state.needsPermission = true
        } else {
            session.state.pendingInputRequests.append(
                ClaudeInputRequest(id: session.state.activeTools.first?.id ?? "notification", input: nil))
        }
        sessions[id] = session
    }

    var needsPermission: Bool { sessions.values.contains { $0.state.needsPermission } }

    /// ✕ on the wait: it goes until the hook tells of another.
    func dismissWait(_ requestId: String, in id: String) {
        sessions[id]?.state.pendingInputRequests.removeAll { $0.id == requestId && $0.questions.isEmpty }
    }

    /// A wait the Notification hook told of, answered in Claude's own window.
    var inputWait: (id: String, request: ClaudeInputRequest)? {
        sessions.lazy.compactMap { id, session in
            session.state.pendingInputRequests.first { $0.questions.isEmpty && !$0.isWrapUp }.map { (id, $0) }
        }.first
    }

    /// A question the Claude app asks in its own window, read from its session: no hook holds it.
    var appQuestion: (id: String, request: ClaudeInputRequest)? {
        sessions.lazy.compactMap { id, session in
            guard session.state.entrypoint == .desktop else { return nil }
            return session.state.pendingInputRequests.first { !$0.questions.isEmpty && !$0.isWrapUp }.map { (id, $0) }
        }.first
    }

    /// The tool finished in the transcript since then: Claude's own prompt was answered.
    func toolLanded(in id: String, tool: String, since: Date) -> Bool {
        sessions[id]?.state.recentTools.contains { $0.toolName == tool && ($0.endTime ?? .distantPast) >= since } == true
    }

    /// The open notch's 세션 줄 for Claude, with when each was written last for the merge with Codex's.
    var rows: [(row: SessionRow, at: Date)] {
        sessions.map { id, session in
            let state = session.state
            let folder = Self.folder(session)
            let activity: String
            if state.isAwaitingInput {
                activity = "Waiting"
            } else if let tool = state.activeTools.first {
                activity = tool.displayName
            } else if state.isActive {
                activity = "Thinking"
            } else {
                let said = state.recentMessages.last { $0.role == .user }?.text
                activity = (state.title ?? said ?? "").split(separator: "\n").first.map(String.init) ?? ""
            }
            return (SessionRow(id: id, agent: .claude, name: folder, model: ModelName.short(state.model),
                               app: Self.appName(state.entrypoint), activity: activity, working: state.isActive),
                    state.lastUpdateTime ?? .distantPast)
        }
    }

    private static func appName(_ entrypoint: ClaudeEntrypoint) -> String? {
        switch entrypoint {
        case .terminal: return "Terminal"
        case .desktop: return "Claude app"
        case .vscode: return "VS Code"
        case .sdk: return "SDK"
        case .ssh, .unknown: return nil
        }
    }

    // MARK: Finding sessions

    private func scan(now: Date) {
        let fm = FileManager.default
        var recent: [String: URL] = [:]
        for project in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            let files = (try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for listed in files where listed.pathExtension == "jsonl" {
                let file = Self.reachable(listed)
                guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                      now.timeIntervalSince(modified) < Self.listedFor else { continue }
                recent[file.deletingPathExtension().lastPathComponent] = file
            }
        }
        for (id, file) in recent where sessions[id] == nil { watch(id, file: file, now: now) }
        for (id, session) in sessions where recent[id] == nil && !session.state.isActive {
            sessions[id] = nil
        }
    }

    /// A path past Windows' 260 characters (the Claude app's scratch folders make them) is listed,
    /// but Foundation can open it and read its dates only with the `\\?\` prefix.
    private static func reachable(_ file: URL) -> URL {
        let path = file.path.replacingOccurrences(of: "/", with: "\\")
        guard path.count >= 248 else { return file }
        return URL(fileURLWithPath: #"\\?\"# + path)
    }

    /// The transcript's last lines are read back as history, then the tail carries on from its end.
    /// One made while the app runs is read whole as it comes: its first prompt can already sit
    /// behind the request blob (the whole system prompt) Claude Code writes at its first request.
    private func watch(_ id: String, file: URL, now: Date) {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return }
        if let made = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate, made > started {
            sessions[id] = Watched(file: file, tail: SessionFileTail(handle: handle, position: 0,
                                                                     buffer: JSONLLineBuffer(), label: "claude." + id))
            readNew(id, now: now)
            return
        }
        let end = handle.seekToEndOfFile()
        let history = SessionFileTail.lastLines(of: file, before: end, bytes: Self.historyTailBytes, keep: 50)
        var session = Watched(file: file, tail: SessionFileTail(handle: handle, position: end,
                                                                 buffer: history?.unfinished ?? JSONLLineBuffer(),
                                                                 label: "claude." + id))
        for line in history?.lines ?? [] where !line.isEmpty {
            apply(line, to: &session, id: id, now: now, replaying: true)
        }
        // A turn read back stays open only if the file was written lately; otherwise it ended
        // somewhere the transcript doesn't say (the process quit).
        let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let live = modified.map { now.timeIntervalSince($0) < Self.staleLineAfter } == true
        if !live {
            session.state.activeTools.removeAll()
            session.state.pendingInputRequests.removeAll { !$0.isWrapUp }
            session.state.isThinking = false
            session.state.turnStartTime = nil
        } else if session.state.turnStartTime != nil {
            session.state.turnStartTime = session.state.lastUpdateTime
        }
        sessions[id] = session
    }

    // MARK: Reading lines

    private func readNew(_ id: String, now: Date) {
        guard var session = sessions[id] else { return }
        let tail = session.tail
        let lines = tail.queue.sync { tail.readNewLines() }
        guard !lines.isEmpty else { return }
        for line in lines where !line.isEmpty {
            apply(line, to: &session, id: id, now: now, replaying: false)
        }
        sessions[id] = session
    }

    /// The Mac manager's `applyLine`, without the parts that need its other watchers
    /// (subagents, background shells, the registry, hooks).
    private func apply(_ text: String, to session: inout Watched, id: String, now: Date, replaying: Bool) {
        guard let line = ClaudeLine(text) else { return }
        switch line.kind {
        case .requestBlob, .continued:
            return
        case .title(let title):
            session.state.title = title
            return
        case .compacted, .entry:
            break
        }
        // The folder the session runs in, which names its row.
        if let cwd = line.json["cwd"] as? String, !cwd.isEmpty { session.state.cwd = cwd }
        let lineDate = line.at ?? (replaying ? .distantPast : now)
        let old = (!replaying && now.timeIntervalSince(lineDate) > Self.staleLineAfter)
            || lineDate < (session.state.lastUpdateTime ?? .distantPast)
        if old {
            if let message = line.message { session.state.remember(from: message) }
            return
        }
        if case .compacted(let tokens) = line.kind {
            session.state.compacted(to: tokens)
            return
        }
        if line.interrupted { session.state.dropTurn() }
        if let entrypoint = line.entrypoint { session.state.entrypoint = entrypoint }
        guard let message = line.message else { return }
        let effects = session.reader.read(message: message, into: &session.state, ClaudeTurnReader.Context(
            session: id, now: now, at: lineDate, replaying: replaying, source: line.source, toolResult: line.toolResult))
        for effect in effects {
            if case .ended(let turn) = effect, !replaying { lastDone = (turn, now) }
        }
    }

    /// A turn with nothing pending that has been quiet for five minutes is over (the Mac
    /// manager's safety timeout; it also asks the session's process, which this doesn't yet).
    private func settle(now: Date) {
        for (id, session) in sessions where session.state.isActive {
            guard session.state.activeTools.isEmpty, !session.state.isAwaitingInput,
                  now.timeIntervalSince(session.state.lastUpdateTime ?? .distantPast) > Self.turnSafetyTimeout else { continue }
            sessions[id]?.state.isThinking = false
            sessions[id]?.state.turnStartTime = nil
        }
    }
}
