import Foundation
import WinSDK

/// The Mac's GeminiManager cut to what the pill needs, for the Antigravity CLI (`agy`): turns
/// come from its hooks through the shared `GeminiTurns`, the running tool and the answer from the
/// transcript, and the conversations written lately are listed from `brain/`.
final class GeminiWatcher {
    private struct Session {
        let transcript: URL
        var cwd: String
        var timestamp: Date
    }

    static let scanEvery: TimeInterval = 10
    /// The same waits as the Mac manager's.
    static let quietBeforeProcessCheck: TimeInterval = 60
    static let cancelCheckEvery: TimeInterval = 1.5

    private let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini").appendingPathComponent("antigravity-cli")
    private var brain: URL { root.appendingPathComponent("brain") }
    private var logs: URL { root.appendingPathComponent("log") }
    private var presence: URL { root.appendingPathComponent("presence") }

    private var turns = GeminiTurns()
    private var sessions: [String: Session] = [:]
    private var cwds: [String: String] = [:]
    private var transcriptDates: [String: Date] = [:]
    private var processCheckedAt: [String: Date] = [:]
    private var cancelWatch = GeminiCancelWatch()
    private var lastScan = Date.distantPast
    private var lastCancelCheck = Date.distantPast
    private var hooksInstalled = false
    private(set) var lastDone: CompletedTurn?

    init() {
        cancelWatch.begin(logs: [logs])
    }

    /// The `clangnotch` entry in `~/.gemini/config/hooks.json`, once agy has been run here (looked
    /// for again at each scan until then). agy runs hook commands with `cmd.exe`.
    func installHooks() throws {
        guard !hooksInstalled, FileManager.default.fileExists(atPath: root.path) else { return }
        let command = "curl.exe -s --unix-socket \"\(HookServer.path)\" --connect-timeout 0.2 --max-time 1 -X POST "
            + "http://localhost/gemini-hook -H \"Content-Type: application/json\" --data-binary @- >NUL 2>&1 & echo {}"
        try GeminiHooks.install(in: hooksFile, entry: GeminiHooks.entry(command: command))
        hooksInstalled = true
    }

    /// Gemini turned off in settings: the entry goes, and is put back when it's turned on.
    func removeHooks() throws {
        hooksInstalled = false
        try GeminiHooks.remove(from: hooksFile)
    }

    private var hooksFile: URL { Self.hooksFile }

    static let hooksFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".gemini").appendingPathComponent("config").appendingPathComponent("hooks.json")

    func receive(_ body: Data, now: Date) {
        guard let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let id = json["conversationId"] as? String, !id.isEmpty else { return }
        let transcript = Self.transcript(id, in: brain)
        let finishes = turns.receive(json, at: now) { _ in GeminiTranscript.parent(transcript) }
        guard !turns.subagents.contains(id) else {
            finish(finishes)
            return
        }
        if let cwd = json["cwd"] as? String, !cwd.isEmpty { cwds[id] = cwd }
        if var session = sessions[id] {
            session.cwd = cwds[id] ?? session.cwd
            sessions[id] = session
        } else {
            sessions[id] = Session(transcript: transcript, cwd: cwds[id] ?? "", timestamp: now)
        }
        if turns.states[id]?.isTurnInProgress == true { refreshTranscript(id, force: true) }
        finish(finishes)
    }

    func poll(now: Date) {
        if now.timeIntervalSince(lastScan) >= Self.scanEvery {
            lastScan = now
            try? installHooks()
            scan(now: now)
        }
        var cancelled: Set<String> = []
        let running = Set(turns.states.filter(\.value.isTurnInProgress).keys)
        if !running.isEmpty, now.timeIntervalSince(lastCancelCheck) >= Self.cancelCheckEvery {
            lastCancelCheck = now
            cancelled = cancelWatch.newEnds(logs: [logs], running: [logs: running])
        }
        for id in running {
            refreshTranscript(id)
            if cancelled.contains(id) {
                turns.endTurn(id)
                continue
            }
            // A run killed mid-turn sends no Stop: its presence lock is let go with it.
            let quiet = now.timeIntervalSince(turns.states[id]?.lastUpdateTime ?? now)
            if quiet > Self.quietBeforeProcessCheck,
               now.timeIntervalSince(processCheckedAt[id] ?? .distantPast) > Self.quietBeforeProcessCheck {
                processCheckedAt[id] = now
                if !Self.isHeld(presence.appendingPathComponent("\(id).lock").path) { turns.endTurn(id) }
            }
        }
    }

    /// The session the pill speaks for: the one at work that was written last.
    var current: GeminiState? {
        sessions.keys.compactMap { turns.states[$0] }.filter(\.isTurnInProgress)
            .max { ($0.lastUpdateTime ?? .distantPast) < ($1.lastUpdateTime ?? .distantPast) }
    }

    func owns(_ id: String) -> Bool { sessions[id] != nil }

    func label(for id: String) -> SessionLabel {
        SessionLabel(title: nil, folder: Self.folder(sessions[id]?.cwd ?? ""))
    }

    /// The open notch's 세션 줄 for Gemini, with when each was written last.
    var rows: [(row: SessionRow, at: Date)] {
        sessions.map { id, session in
            let state = turns.states[id] ?? GeminiState()
            let activity: String
            if let tool = state.activeTool {
                activity = tool.displayName
            } else if state.isTurnInProgress {
                activity = "Thinking"
            } else {
                activity = (state.lastUserPrompt ?? "").split(separator: "\n").first.map(String.init) ?? ""
            }
            let name = Self.folder(session.cwd)
            let row = SessionRow(id: id, agent: .gemini, name: name.isEmpty ? "Gemini" : name, model: ModelName.short(state.model),
                                 app: "Terminal", activity: activity, working: state.isTurnInProgress)
            return (row, state.lastUpdateTime ?? session.timestamp)
        }
    }

    private static func folder(_ cwd: String) -> String {
        cwd.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? cwd
    }

    private static func transcript(_ id: String, in brain: URL) -> URL {
        brain.appendingPathComponent(id).appendingPathComponent(".system_generated")
            .appendingPathComponent("logs").appendingPathComponent("transcript_full.jsonl")
    }

    private static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    // MARK: Turns

    private func finish(_ finishes: [GeminiTurns.Finish]) {
        for finish in finishes {
            let summary = sessions[finish.id].flatMap { GeminiTranscript.read($0.transcript) }
            turns.update(finish.id) { Self.apply(summary, to: &$0, refreshTool: false) }
            lastDone = CompletedTurn(sessionId: finish.id, answer: summary?.lastAnswer ?? "", elapsed: finish.elapsed)
        }
    }

    private func refreshTranscript(_ id: String, force: Bool = false) {
        guard let session = sessions[id], let modified = Self.modified(session.transcript) else { return }
        let changed = modified != transcriptDates[id]
        guard changed || force else { return }
        transcriptDates[id] = modified
        let summary = GeminiTranscript.read(session.transcript)
        turns.update(id) { state in
            Self.apply(summary, to: &state, refreshTool: state.isTurnInProgress)
            if changed { state.lastUpdateTime = max(state.lastUpdateTime ?? modified, modified) }
        }
    }

    private static func apply(_ summary: GeminiTranscript.Summary?, to state: inout GeminiState, refreshTool: Bool) {
        guard let summary else { return }
        if let model = summary.model { state.model = model }
        if let prompt = summary.lastUserPrompt, !prompt.isEmpty { state.lastUserPrompt = prompt }
        if refreshTool { state.activeTool = summary.runningTool }
        if state.recentTools.isEmpty { state.recentTools = summary.finishedTools }
    }

    // MARK: Finding sessions

    /// Conversations written within the list time, and any with a turn running; subagents left out.
    private func scan(now: Date) {
        guard let ids = try? FileManager.default.contentsOfDirectory(atPath: brain.path) else { return }
        var found: Set<String> = []
        for id in ids where !turns.subagents.contains(id) {
            let transcript = Self.transcript(id, in: brain)
            guard let modified = Self.modified(transcript) else { continue }
            let working = turns.states[id]?.isTurnInProgress == true
            guard working || now.timeIntervalSince(modified) < ClaudeWatcher.listedFor else { continue }
            if turns.states[id] == nil, GeminiTranscript.isSubagent(transcript) {
                turns.markSubagent(id)
                continue
            }
            found.insert(id)
            if sessions[id] == nil {
                sessions[id] = Session(transcript: transcript, cwd: cwds[id] ?? workspace(for: id), timestamp: modified)
            }
            if turns.states[id] == nil {
                var state = GeminiState()
                Self.apply(GeminiTranscript.read(transcript), to: &state, refreshTool: false)
                state.lastUpdateTime = modified
                turns.add(id, state)
            }
        }
        for id in sessions.keys where !found.contains(id) && turns.states[id]?.isTurnInProgress != true {
            sessions[id] = nil
        }
        turns.keep(Set(sessions.keys))
    }

    /// agy's prompt history names the folder of interactive conversations (not `-p` ones).
    private func workspace(for id: String) -> String {
        guard let text = try? String(contentsOf: root.appendingPathComponent("history.jsonl"), encoding: .utf8) else { return "" }
        for line in text.split(separator: "\n").reversed() {
            guard let json = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  json["conversationId"] as? String == id, let workspace = json["workspace"] as? String else { continue }
            return workspace
        }
        return ""
    }

    /// agy holds `presence/<conversation>.lock` with `LockFileEx` while the conversation is open.
    private static func isHeld(_ path: String) -> Bool {
        let handle = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_READ), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                        DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return GetLastError() == DWORD(ERROR_SHARING_VIOLATION) }
        defer { CloseHandle(handle) }
        var overlapped = OVERLAPPED()
        guard LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY), 0, 1, 0, &overlapped) else { return true }
        UnlockFileEx(handle, 0, 1, 0, &overlapped)
        return false
    }
}
