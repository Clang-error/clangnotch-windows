import Foundation

/// The Mac's `CodexAnswerHook`: a `PreToolUse` hook on Codex's `clock.sleep`. A Codex app thread
/// that asks with `request_user_input_async` keeps its turn and sleeps until the answer comes; the
/// app's question card stays open only while that turn runs, and the queue isn't read until it
/// ends. So each of those sleeps is held (`CodexSleeps`), and a pick from the notch comes back as
/// the sleep denied with the answer as its reason.
///
/// On Windows Codex runs hooks in its own PowerShell, in a sandbox that can't connect to a Unix
/// socket, so the hook and the app talk through files instead: the hook leaves its input as
/// `<id>.req` in `folder` and waits for `<id>.reply`. It waits only while the app keeps `alive`
/// fresh; with ClangNotch not running it ends at once and the sleep runs as asked.
enum CodexAnswerHook {
    static let marker = "# ClangNotch Codex answer"
    /// Seconds a sleep is held; the rest of it runs as a shorter sleep.
    static let maxHold = 50
    static let aliveFile = "alive"
    /// Older than this, `alive` means the app is gone.
    static let aliveLimit: TimeInterval = 5

    /// Outside AppData: the sandbox sees a copy of AppData of its own.
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".clangnotch").appendingPathComponent("codex-sleep")

    private static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").appendingPathComponent("hooks.json")
    }

    static var command: String {
        let d = "'" + folder.path.replacingOccurrences(of: "/", with: "\\").replacingOccurrences(of: "'", with: "''") + "'"
        let polls = (maxHold + 5) * 10
        return "$d = \(d); $a = Join-Path $d '\(aliveFile)'; "
            + "if ((Test-Path $a) -and ((Get-Date) - (Get-Item $a).LastWriteTime).TotalSeconds -lt \(Int(aliveLimit))) { "
            + "$id = [guid]::NewGuid().ToString('N'); $q = Join-Path $d \"$id.req\"; $r = Join-Path $d \"$id.reply\"; "
            + "[IO.File]::WriteAllText(\"$q.tmp\", (@($input) -join '')); Move-Item \"$q.tmp\" $q; "
            + "for ($i = 0; $i -lt \(polls); $i++) { "
            + "if (Test-Path $r) { [IO.File]::ReadAllText($r); Remove-Item $r; exit 0 }; "
            + "if (-not (Test-Path $q)) { exit 0 }; Start-Sleep -Milliseconds 100 }; "
            + "Remove-Item $q -ErrorAction SilentlyContinue } \(marker)"
    }

    static func sync(enabled: Bool) throws {
        try HookSettingsFile.sync(file, event: "PreToolUse", marker: marker, backupSuffix: "clangnotch-codex-answer-bak",
                                  group: enabled ? ["matcher": "clocksleep", "hooks": [[
                                      "type": "command", "command": command, "timeout": maxHold + 10,
                                  ] as [String: Any]]] : nil)
    }

    static func answerBody(_ reply: String) -> Data? {
        body(["permissionDecision": "deny",
              "permissionDecisionReason": "Not an error: the user answered your question from the notch.\n" + reply])
    }

    static func sleepBody(_ input: [String: Any], milliseconds: Int) -> Data? {
        var input = input
        input["duration_ms"] = milliseconds
        return body(["permissionDecision": "allow", "updatedInput": input])
    }

    private static func body(_ output: [String: Any]) -> Data? {
        var output = output
        output["hookEventName"] = "PreToolUse"
        return try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": output])
    }
}

/// The sleeps held for a thread with an open question, and answers picked while none was held.
/// Driven from the main loop, which also keeps `alive` fresh while answering is on.
final class CodexSleeps {
    private struct Hold {
        let request: URL
        let input: [String: Any]
        let duration: Int
        let start: Date
    }

    private var holds: [String: Hold] = [:]
    /// Picked while the thread's turn runs between sleeps: the next sleep takes it.
    private var waiting: [String: (requestId: String, reply: String)] = [:]
    private var touched = Date.distantPast

    func poll(codex: CodexWatcher, now: Date, queue: (_ sessionId: String, _ reply: String) -> Void) {
        let fm = FileManager.default
        if now.timeIntervalSince(touched) >= 1 {
            touched = now
            try? fm.createDirectory(at: CodexAnswerHook.folder, withIntermediateDirectories: true)
            try? Data().write(to: CodexAnswerHook.folder.appendingPathComponent(CodexAnswerHook.aliveFile))
        }
        let held = Set(holds.values.map(\.request))
        let requests = ((try? fm.contentsOfDirectory(at: CodexAnswerHook.folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "req" && !held.contains($0) }
        for request in requests { receive(request, codex: codex, now: now) }

        for (sessionId, hold) in holds {
            guard fm.fileExists(atPath: hold.request.path) else {
                holds[sessionId] = nil
                continue
            }
            let spent = Int(now.timeIntervalSince(hold.start) * 1000)
            let asked = codex.state(of: sessionId).map { $0.pendingInputRequest != nil } ?? true
            guard spent >= min(hold.duration, CodexAnswerHook.maxHold * 1000) || !asked else { continue }
            holds[sessionId] = nil
            reply(hold.request, CodexAnswerHook.sleepBody(hold.input, milliseconds: max(1, hold.duration - spent)))
        }
        // The turn may end without another sleep: the answer then goes to the queue.
        for (sessionId, answer) in waiting where codex.state(of: sessionId)?.isTurnInProgress != true {
            waiting[sessionId] = nil
            queue(sessionId, answer.reply)
        }
    }

    /// False when the thread's turn has ended: only Codex's queue reaches it then.
    func deliver(sessionId: String, requestId: String, reply text: String, codex: CodexWatcher) -> Bool {
        if let hold = holds.removeValue(forKey: sessionId) {
            reply(hold.request, CodexAnswerHook.answerBody(text))
            return true
        }
        guard codex.state(of: sessionId)?.isTurnInProgress == true else { return false }
        waiting[sessionId] = (requestId, text)
        return true
    }

    private func receive(_ request: URL, codex: CodexWatcher, now: Date) {
        guard let data = try? Data(contentsOf: request),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sessionId = json["session_id"] as? String else {
            reply(request, nil)
            return
        }
        if let answer = waiting.removeValue(forKey: sessionId) {
            reply(request, CodexAnswerHook.answerBody(answer.reply))
            return
        }
        // A thread started moments ago may not be found yet: it is held while the scan looks.
        if let state = codex.state(of: sessionId), state.pendingInputRequest?.isAsync != true {
            reply(request, nil)
            return
        }
        let input = json["tool_input"] as? [String: Any] ?? [:]
        let duration = (input["duration_ms"] as? NSNumber)?.intValue ?? 60_000
        if let old = holds.updateValue(Hold(request: request, input: input, duration: duration, start: now), forKey: sessionId) {
            reply(old.request, nil)
        }
    }

    /// The hook prints what it finds: a decision, or nothing for none (the sleep runs as asked).
    private func reply(_ request: URL, _ body: Data?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: request.path) else { return }
        let reply = request.deletingPathExtension().appendingPathExtension("reply")
        let temporary = request.deletingPathExtension().appendingPathExtension("tmp")
        try? (body ?? Data()).write(to: temporary)
        try? fm.moveItem(at: temporary, to: reply)
        try? fm.removeItem(at: request)
    }
}
