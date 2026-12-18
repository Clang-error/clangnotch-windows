import Foundation

/// The Mac's CodexManager cut to what the pill needs: the rollouts under `~/.codex/sessions`
/// written lately (the shared `CodexScan`, every 10 s off the main loop), each read through the
/// shared `CodexTurnReader`, and the newest rate limits any of them reported.
final class CodexWatcher {
    private struct Watched {
        let session: CodexSession
        let tail: SessionFileTail
        var reader = CodexTurnReader()
        var state = CodexState()
    }

    static let scanEvery: TimeInterval = 10
    /// The same limits as the Mac manager's.
    static let turnSafetyTimeout: TimeInterval = 300
    static let historyTailBytes: UInt64 = 50 * 1024

    private let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex").appendingPathComponent("sessions")
    private var sessions: [String: Watched] = [:]
    /// Questions answered from the notch: no answer line reaches the rollout that way.
    private var dismissed: Set<String> = []
    private var activity: [URL: CodexScan.Activity] = [:]
    private var sizes: [URL: UInt64] = [:]
    /// Rollouts that grew at the last pass: written lately though Windows still gives the date
    /// Codex opened them on.
    private var grown: Set<URL> = []
    private var lastScan = Date.distantPast
    private var scanning = false
    private let lock = NSLock()
    private var finishedScan: CodexScan?
    private(set) var lastDone: CompletedTurn?
    private(set) var limits = CodexRateLimits()
    private var primaryAt = Date.distantPast
    private var secondaryAt = Date.distantPast
    private static let paceFile = ClaudeUsage.folder.appendingPathComponent("codex-pace.json")
    private var pace = UsagePaceRules.History(
        (try? Data(contentsOf: paceFile)).flatMap { try? JSONDecoder().decode([String: [UsagePaceRules.Reading]].self, from: $0) } ?? [:])

    func poll(now: Date) {
        lock.lock()
        let scan = finishedScan
        finishedScan = nil
        lock.unlock()
        if let scan { apply(scan, now: now) }
        if !scanning, now.timeIntervalSince(lastScan) >= Self.scanEvery { startScan(now: now) }
        for id in Array(sessions.keys) { readNew(id, now: now) }
        settle(now: now)
        let pending = Set(sessions.values.compactMap { $0.state.pendingInputRequest?.id })
        askedAt = askedAt.filter { pending.contains($0.key) }
        for id in pending where askedAt[id] == nil { askedAt[id] = now }
    }

    /// When each open question was first seen: a thread that keeps sleeping on its question
    /// mustn't take the 질문 드롭다운 from one asked after it.
    private var askedAt: [String: Date] = [:]

    /// The session the pill speaks for: the one at work that was written last.
    var current: CodexState? {
        sessions.values.map(\.state).filter(\.isActive)
            .max { ($0.lastUpdateTime ?? .distantPast) < ($1.lastUpdateTime ?? .distantPast) }
    }

    var count: Int { sessions.count }

    func owns(_ id: String) -> Bool { sessions[id] != nil }

    func label(for id: String) -> SessionLabel {
        guard let session = sessions[id] else { return SessionLabel(title: nil, folder: "") }
        return SessionLabel(title: nil, folder: Self.folder(session.session.cwd))
    }

    /// The open notch's 세션 줄 for Codex, with when each was written last for the merge with Claude's.
    var rows: [(row: SessionRow, at: Date)] {
        sessions.map { id, watched in
            let state = watched.state
            let activity: String
            if state.pendingInputRequest != nil {
                activity = "Waiting"
            } else if let tool = state.activeTools.first {
                activity = tool.toolName
            } else if state.isActive {
                activity = "Thinking"
            } else {
                activity = (state.lastUserPrompt ?? "").split(separator: "\n").first.map(String.init) ?? ""
            }
            let row = SessionRow(id: id, agent: .codex, name: Self.folder(watched.session.cwd), model: ModelName.short(state.model),
                                 app: Self.app(watched.session), activity: activity, working: state.isActive,
                                 waiting: state.pendingInputRequest != nil)
            return (row, state.lastUpdateTime ?? watched.session.timestamp)
        }
    }

    private static func folder(_ cwd: String) -> String {
        cwd.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? cwd
    }

    /// The question waiting on an answer, the one asked last, for the 질문 드롭다운.
    var question: (sessionId: String, request: CodexInputRequest)? {
        sessions.compactMap { id, watched in
            watched.state.pendingInputRequest.map { (id, $0, askedAt[$0.id] ?? .distantPast) }
        }
        .max { $0.2 < $1.2 }
        .map { ($0.0, $0.1) }
    }

    /// Answered from the notch: the question is done here, as the Mac's `dismissInputRequest`.
    func dismiss(requestId: String) {
        dismissed.insert(requestId)
        for (id, watched) in sessions where watched.state.pendingInputRequest?.id == requestId {
            sessions[id]?.state.pendingInputRequest = nil
        }
    }

    func state(of id: String) -> CodexState? { sessions[id]?.state }

    /// The Codex app or VS Code, not a terminal.
    func isApp(_ id: String) -> Bool { sessions[id].map { Self.app($0.session) != "Terminal" } ?? false }

    /// The Mac's `SessionAppDestination.codex(originator:source:)` labels.
    private static func app(_ session: CodexSession) -> String? {
        let origin = session.originator.lowercased()
        if origin.contains("codex desktop") || origin.contains("codex_chatgpt") { return "Codex app" }
        if origin.contains("vscode") || session.source.lowercased().contains("vscode") { return "VS Code" }
        return "Terminal"
    }

    /// The Codex card of the 한도 section; nil until a rollout has told the limits.
    func limits(now: Date) -> AgentLimits? {
        guard limits.hasData else { return nil }
        func cell(_ window: CodexRateLimitWindow?) -> LimitCell? {
            guard let window else { return nil }
            let minutes = window.windowMinutes
            let paced = pace.pace(series: "codex.\(minutes)", percent: window.usedPercent, resetsAt: window.resetsAt,
                                  window: TimeInterval(minutes * 60), now: now)
            let period = minutes == 300 ? L("5시간", "5h") : minutes == 10_080 ? L("주간", "Weekly") : "\(minutes / 60)h"
            return LimitCell(period: period, percent: window.usedPercent, resetsAt: window.resetsAt,
                             blocked: limits.limitReached && window.usedPercent >= 100, forecast: paced?.forecast, projected: paced?.projected)
        }
        let before = pace.series
        let card = AgentLimits(agent: .codex, five: cell(limits.primary), week: cell(limits.secondary))
        if pace.series != before, let encoded = try? JSONEncoder().encode(pace.series) {
            try? FileManager.default.createDirectory(at: ClaudeUsage.folder, withIntermediateDirectories: true)
            try? encoded.write(to: Self.paceFile, options: .atomic)
        }
        return card
    }

    // MARK: Finding sessions

    private func startScan(now: Date) {
        guard FileManager.default.fileExists(atPath: root.path) else { lastScan = now; return }
        scanning = true
        lastScan = now
        // A quiet working session or an open question stays listed however long it is quiet.
        let retained = Set(sessions.values.filter { $0.state.isActive || $0.state.pendingInputRequest != nil }
            .map(\.session.jsonlFile))
        let input = CodexScan.Input(roots: [.init(url: root, isRemote: false)], now: now,
                                    recentAfter: now.addingTimeInterval(-ClaudeWatcher.listedFor), retained: retained,
                                    pinned: [], readsRateLimits: !limits.hasData, activity: activity, sizes: sizes)
        Thread.detachNewThread { [weak self] in
            let scan = CodexScan.read(input)
            guard let self else { return }
            self.lock.lock()
            self.finishedScan = scan
            self.lock.unlock()
        }
    }

    private func apply(_ scan: CodexScan, now: Date) {
        scanning = false
        activity = scan.activity
        sizes = scan.sizes
        grown = scan.grown
        for event in scan.limitEvents {
            switch event {
            case .limits(let limits, let at): merge(limits, at: at)
            case .outOfUsage(let at): outOfUsage(at: at)
            }
        }
        let found = Set(scan.sessions.map(\.id))
        for session in scan.sessions where sessions[session.id] == nil { watch(session, now: now) }
        for (id, watched) in sessions where !found.contains(id) && !watched.state.isActive && watched.state.pendingInputRequest == nil {
            sessions[id] = nil
        }
    }

    /// The rollout's last lines are read back as history, then the tail carries on from its end.
    private func watch(_ session: CodexSession, now: Date) {
        guard let handle = try? FileHandle(forReadingFrom: session.jsonlFile) else { return }
        let end = handle.seekToEndOfFile()
        let history = SessionFileTail.lastLines(of: session.jsonlFile, before: end, bytes: Self.historyTailBytes, keep: 100)
        var watched = Watched(session: session, tail: SessionFileTail(handle: handle, position: end,
                                                                      buffer: history?.unfinished ?? JSONLLineBuffer(),
                                                                      label: "codex." + session.id))
        for record in DecodedRecords(lines: history?.lines ?? []).items {
            read(record, into: &watched, now: now, replaying: true)
        }
        // A turn read back stays open only if the rollout and its last event are recent;
        // otherwise it ended somewhere the rollout doesn't say (the process quit).
        let modified = try? session.jsonlFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let live = (grown.contains(session.jsonlFile) || modified.map { now.timeIntervalSince($0) < Self.turnSafetyTimeout } == true)
            && watched.state.lastUpdateTime.map { now.timeIntervalSince($0) < Self.turnSafetyTimeout } == true
        if !live {
            watched.state.activeTools.removeAll()
            watched.state.isTurnInProgress = false
            watched.state.isThinking = false
            watched.state.turnStartTime = nil
            watched.state.pendingInputRequest = nil
        }
        sessions[session.id] = watched
    }

    // MARK: Reading lines

    private func readNew(_ id: String, now: Date) {
        guard var watched = sessions[id] else { return }
        let tail = watched.tail
        let records = DecodedRecords(lines: tail.queue.sync { tail.readNewLines() })
        guard !records.items.isEmpty else { return }
        for record in records.items { read(record, into: &watched, now: now, replaying: false) }
        sessions[id] = watched
    }

    private func read(_ record: CodexRecord, into watched: inout Watched, now: Date, replaying: Bool) {
        guard let effects = watched.reader.read(record, into: &watched.state, CodexTurnReader.Context(
            session: watched.session.id, now: now, replaying: replaying, remote: false, dismissed: dismissed)) else { return }
        for effect in effects {
            switch effect {
            case .finished(let turn), .held(let turn): if !replaying { lastDone = turn }
            case .limits(let limits, let at): merge(limits, at: at)
            case .outOfUsage(let at): outOfUsage(at: at)
            case .dropHeld, .tokens, .change: break
            }
        }
    }

    /// Each snapshot is the whole account's: a window missing from a newer one is gone.
    private func merge(_ incoming: CodexRateLimits, at: Date) {
        if at >= primaryAt { limits.primary = incoming.primary; primaryAt = at }
        if at >= secondaryAt { limits.secondary = incoming.secondary; secondaryAt = at }
        limits.planType = incoming.planType ?? limits.planType
    }

    private func outOfUsage(at: Date) {
        guard at >= primaryAt else { return }
        limits.limitReached = true
        if let primary = limits.primary {
            limits.primary = CodexRateLimitWindow(usedPercent: 100, windowMinutes: primary.windowMinutes, resetsAt: primary.resetsAt)
            primaryAt = at
        } else if let secondary = limits.secondary {
            limits.secondary = CodexRateLimitWindow(usedPercent: 100, windowMinutes: secondary.windowMinutes, resetsAt: secondary.resetsAt)
            secondaryAt = at
        }
    }

    /// A turn with nothing running or asked that has been quiet for five minutes is over.
    private func settle(now: Date) {
        for (id, watched) in sessions where watched.state.isActive {
            guard watched.state.activeTools.isEmpty, watched.state.pendingInputRequest == nil,
                  now.timeIntervalSince(watched.state.lastUpdateTime ?? .distantPast) > Self.turnSafetyTimeout else { continue }
            sessions[id]?.state.isThinking = false
            sessions[id]?.state.isTurnInProgress = false
            sessions[id]?.state.turnStartTime = nil
        }
    }
}
