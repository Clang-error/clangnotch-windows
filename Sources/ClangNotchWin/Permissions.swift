import Foundation

/// One tool approval waiting in the 권한 드롭다운.
struct PermissionNotice {
    let id = Foundation.UUID()
    /// The transcript's file name, the watcher's key for the session.
    let sessionId: String
    let folder: String
    let toolName: String
    let text: PermissionText
    /// Any of them keeps 허용 off.
    let risks: [PermissionRisk]
    let receivedAt: Date
}

/// The Mac's `PermissionRequestCenter`, cut to Claude's tool approvals: holds each
/// `PermissionRequest` hook until the notch answers, or gives no decision after 30 s, and lets one
/// go when Claude's own prompt answered it (the tool lands in the transcript) or the hook quits.
final class PermissionQueue {
    enum Decision { case allow, deny, terminal }

    static let waitLimit: TimeInterval = 30
    private static let maxQueued = 6
    /// Plan approval has its own choices: it stays in Claude's window. Questions go to `QuestionQueue` first.
    private static let passThroughTools: Set<String> = ["ExitPlanMode"]
    private static let allowBody = Data(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#.utf8)
    private static let denyBody = Data(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from ClangNotch"}}}"#.utf8)

    private(set) var items: [(notice: PermissionNotice, held: HookServer.Held)] = []
    var first: PermissionNotice? { items.first?.notice }

    func receive(_ held: HookServer.Held, now: Date) {
        guard let json = (try? JSONSerialization.jsonObject(with: held.body)) as? [String: Any],
              let toolName = json["tool_name"] as? String, !Self.passThroughTools.contains(toolName),
              items.count < Self.maxQueued else {
            HookServer.reply(held, nil)
            return
        }
        let transcript = json["transcript_path"] as? String ?? ""
        let sessionId = URL(fileURLWithPath: transcript).deletingPathExtension().lastPathComponent
        let cwd = json["cwd"] as? String ?? ""
        let folder = cwd.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let detail = PermissionText.detail(of: json["tool_input"] as? [String: Any] ?? [:], toolName: toolName)
        let notice = PermissionNotice(sessionId: sessionId, folder: folder, toolName: toolName, text: PermissionText(detail),
                                      risks: PermissionRisk.found(in: detail, toolName: toolName), receivedAt: now)
        items.append((notice, held))
    }

    func decide(_ id: Foundation.UUID, _ decision: Decision) {
        guard let index = items.firstIndex(where: { $0.notice.id == id }) else { return }
        let held = items.remove(at: index).held
        switch decision {
        case .allow: HookServer.reply(held, Self.allowBody)
        case .deny: HookServer.reply(held, Self.denyBody)
        case .terminal: HookServer.reply(held, nil)
        }
    }

    /// Requests whose time is up, whose hook went, or that Claude's own prompt answered.
    func poll(now: Date, landed: (PermissionNotice) -> Bool) {
        for (notice, held) in items {
            if HookServer.isGone(held) {
                HookServer.drop(held)
                items.removeAll { $0.notice.id == notice.id }
            } else if now.timeIntervalSince(notice.receivedAt) >= Self.waitLimit || landed(notice) {
                decide(notice.id, .terminal)
            }
        }
    }
}

/// Claude Code's `PermissionRequest` hook into `~/.claude/settings.json`: curl run directly, no
/// shell (Git Bash may not be there and PowerShell would mangle the input), posting the request to
/// the socket and printing the answer. With the app not running curl fails at once and Claude asks
/// in its own prompt. The marker header tells our hook from the user's.
enum ClaudeHooks {
    static let marker = "X-ClangNotch: PermissionRequest"
    static let event = "PermissionRequest"

    private static var file: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude").appendingPathComponent("settings.json")
    }

    private static var handler: [String: Any] {
        [
            "type": "command",
            "command": "curl.exe",
            "args": ["-s", "--unix-socket", HookServer.path, "--connect-timeout", "0.2", "--max-time", "600",
                     "-X", "POST", "http://localhost/permission-hook", "-H", "Content-Type: application/json",
                     "-H", marker, "--data-binary", "@-"],
            "timeout": 605,
        ]
    }

    private static func isOurs(_ handler: [String: Any]) -> Bool {
        (handler["args"] as? [String])?.contains(marker) == true
    }

    static func install() throws {
        try update { groups in
            var found = false
            for index in groups.indices {
                var handlers = groups[index]["hooks"] as? [[String: Any]] ?? []
                for at in handlers.indices where isOurs(handlers[at]) {
                    found = true
                    handlers[at] = handler
                }
                groups[index]["hooks"] = handlers
            }
            if !found { groups.append(["hooks": [handler]]) }
        }
    }

    /// Ours goes, with a group it leaves empty; the user's hooks stay.
    static func remove() throws {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        try update { groups in
            groups = groups.compactMap { group in
                let handlers = group["hooks"] as? [[String: Any]] ?? []
                let kept = handlers.filter { !isOurs($0) }
                guard kept.count != handlers.count else { return group }
                guard !kept.isEmpty else { return nil }
                var group = group
                group["hooks"] = kept
                return group
            }
        }
    }

    private static func update(_ change: (inout [[String: Any]]) -> Void) throws {
        let existing = FileManager.default.fileExists(atPath: file.path) ? try Data(contentsOf: file) : nil
        var settings: [String: Any] = [:]
        if let existing {
            guard let parsed = try JSONSerialization.jsonObject(with: existing) as? [String: Any] else {
                throw CocoaError(.propertyListReadCorrupt)
            }
            settings = parsed
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        let before = hooks[event] as? [[String: Any]] ?? []
        var groups = before
        change(&groups)
        guard !NSArray(array: groups).isEqual(to: before) else { return }
        if groups.isEmpty { hooks[event] = nil } else { hooks[event] = groups }
        if hooks.isEmpty { settings["hooks"] = nil } else { settings["hooks"] = hooks }
        let data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let backup = file.appendingPathExtension("clangnotch-permission-bak")
        if let existing, !FileManager.default.fileExists(atPath: backup.path) {
            try existing.write(to: backup, options: .atomic)
        }
        try data.write(to: file, options: .atomic)
    }
}
