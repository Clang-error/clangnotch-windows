import Foundation

/// What the pill shows: nothing, or a label with the time the turn has run.
struct AgentActivity: Equatable {
    var label: String
    var since: Date
}

/// Reads the newest Claude Code transcript under %USERPROFILE%\.claude\projects and says
/// what the session is doing from its last lines.
enum ClaudeTranscriptProbe {
    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude").appendingPathComponent("projects")

    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    static func newestTranscript() -> (URL, Date)? {
        let fm = FileManager.default
        guard let projects = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return nil }
        var best: (URL, Date)?
        for project in projects {
            guard let files = try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for file in files where file.pathExtension == "jsonl" {
                guard let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { continue }
                if best == nil || date > best!.1 { best = (file, date) }
            }
        }
        return best
    }

    static func current(now: Date = Date()) -> AgentActivity? {
        guard let (url, modified) = newestTranscript(), now.timeIntervalSince(modified) < 600 else { return nil }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let tail: UInt64 = 256 * 1024
        try? handle.seek(toOffset: size > tail ? size - tail : 0)
        guard let data = try? handle.readToEnd(), let text = String(data: data, encoding: .utf8) else { return nil }

        var pending: [(id: String, name: String)] = []
        var turnStart: Date?
        var lastIsText = false
        var lastTime = modified
        for line in text.split(separator: "\n").dropFirst(size > tail ? 1 : 0) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = object["type"] as? String, type == "user" || type == "assistant",
                  let message = object["message"] as? [String: Any] else { continue }
            if let t = object["timestamp"] as? String, let d = stamp.date(from: t) { lastTime = d }
            let blocks = message["content"] as? [[String: Any]] ?? []
            if type == "user" {
                let results = blocks.compactMap { $0["type"] as? String == "tool_result" ? $0["tool_use_id"] as? String : nil }
                if results.isEmpty {
                    turnStart = lastTime
                    pending.removeAll()
                } else {
                    pending.removeAll { results.contains($0.id) }
                }
                lastIsText = false
            } else {
                let uses = blocks.compactMap { b -> (String, String)? in
                    guard b["type"] as? String == "tool_use", let id = b["id"] as? String, let name = b["name"] as? String else { return nil }
                    return (id, name)
                }
                pending += uses.map { (id: $0.0, name: $0.1) }
                lastIsText = uses.isEmpty && blocks.contains { $0["type"] as? String == "text" }
            }
        }
        guard let start = turnStart else { return nil }
        if let tool = pending.last { return AgentActivity(label: tool.name, since: start) }
        // A reply with no tool after it ended the turn; give it a moment in case more follows.
        if lastIsText && now.timeIntervalSince(lastTime) > 3 { return nil }
        if now.timeIntervalSince(lastTime) > 120 { return nil }
        return AgentActivity(label: "Thinking", since: start)
    }
}
