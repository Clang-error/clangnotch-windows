import Foundation

/// The Mac's answer for a Codex app question (`CodexManager.answerInputRequest`, async case) once
/// the thread's turn has ended (`CodexSleeps` takes it while the turn runs): the app's `codex queue`
/// puts the reply in the thread as its next message, in the `<send_user_message_question_reply>`
/// form the app's own question card sends. The app reads its queue every 10 seconds or so.
final class CodexAnswers {
    struct Result {
        let requestId: String
        let sessionId: String
        let sent: Bool
        let started: Date
        let finished: Date
    }

    private static let limit: TimeInterval = 15
    private let lock = NSLock()
    private var results: [Result] = []

    /// The CLI inside the app first, as on the Mac: it is the one that knows the app's queue.
    static var cli: String? {
        let local = ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? ""
        let bin = URL(fileURLWithPath: local + "\\OpenAI\\Codex\\bin")
        let bundled = (try? FileManager.default.contentsOfDirectory(at: bin, includingPropertiesForKeys: [.contentModificationDateKey]))?
            .map { $0.appendingPathComponent("codex.exe") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .max { modified($0) < modified($1) }
        return bundled?.path ?? [local + "\\Microsoft\\WinGet\\Links\\codex.exe"].first { FileManager.default.fileExists(atPath: $0) }
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    /// `questionItemId` is the app's `JSON.stringify(["request_user_input_async", callId, index])`.
    static func reply(callId: String, answers: [(index: Int, question: String, answer: String)]) -> String? {
        let items: [[String: String]] = answers.compactMap { answer in
            guard let id = json(["request_user_input_async", callId, answer.index] as [Any]) else { return nil }
            return ["questionItemId": id, "question": answer.question, "answer": answer.answer]
        }
        guard !items.isEmpty, items.count == answers.count, let body = json(items) else { return nil }
        return "<send_user_message_question_reply>\n\(body)\n</send_user_message_question_reply>"
    }

    private static func json(_ object: Any) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// The notch's picks as the reply text, one pick for each question.
    static func reply(for notice: QuestionNotice) -> String? {
        let picked = notice.questions.enumerated().compactMap { index, question in
            notice.picks[index]?.first.map { (index: index, question: question.question, answer: question.options[$0].label) }
        }
        guard picked.count == notice.questions.count else { return nil }
        return reply(callId: notice.requestId, answers: picked)
    }

    /// Runs off the main loop; `take` hands back how it went.
    func queue(_ text: String, sessionId: String, requestId: String) {
        let started = Date()
        guard let cli = Self.cli else {
            finish(Result(requestId: requestId, sessionId: sessionId, sent: false, started: started, finished: Date()))
            return
        }
        let line = [cli, "queue", "--thread", sessionId, "--message", text].map(HiddenProcess.quote).joined(separator: " ")
        Thread.detachNewThread { [self] in
            let sent = HiddenProcess.run(line, limit: Self.limit) != nil
            finish(Result(requestId: requestId, sessionId: sessionId, sent: sent, started: started, finished: Date()))
        }
    }

    private func finish(_ result: Result) {
        lock.lock()
        results.append(result)
        lock.unlock()
    }

    func take() -> [Result] {
        lock.lock()
        defer { lock.unlock() }
        let taken = results
        results.removeAll()
        return taken
    }
}
