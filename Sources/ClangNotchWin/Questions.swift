import Foundation

/// One `AskUserQuestion` waiting in the 질문 드롭다운, with the picks made so far.
final class QuestionNotice {
    let sessionId: String
    let label: SessionLabel
    let questions: [AgentInputQuestion]
    let input: [String: Any]
    let receivedAt: Date
    /// The question shown; all are laid out, so the dropdown keeps one size.
    var step = 0
    /// Option indexes picked, per question.
    var picks: [Int: Set<Int>] = [:]
    /// A single pick shows for a moment before the next question or the answer.
    var advanceAt: Date?
    /// Claude's own picker was seen up: its going away means the terminal answered.
    var seenPending = false
    /// 터미널 열기 or GUI 열기, as for the 완료 드롭다운.
    var goTitle = ""
    var agent = ClosedWingAgent.claude
    /// Codex's are read from its session and answered in Codex: the dropdown only shows them.
    var answerable = true
    /// The asking call's id, for a Codex question.
    var requestId = ""
    /// Typed answers, per question; picked as `custom`.
    var customText: [Int: String] = [:]
    /// The question whose 직접 입력 row has the keyboard.
    var editing: Int?
    /// Made larger with the 크기 손잡이; a new question comes at the usual size.
    var enlarged = false
    static let custom = -1

    init(sessionId: String, label: SessionLabel, questions: [AgentInputQuestion], input: [String: Any], receivedAt: Date) {
        self.sessionId = sessionId
        self.label = label
        self.questions = questions
        self.input = input
        self.receivedAt = receivedAt
    }

    var canSend: Bool { questions.indices.allSatisfy { picks[$0]?.isEmpty == false } }

    /// 직접 입력, as the Mac offers it: Claude's questions only.
    var allowsCustom: Bool { agent == .claude && answerable }

    /// Each question's text to its label, or to a list of labels for a multi-select one.
    var answers: [String: Any] {
        var answers: [String: Any] = [:]
        for (index, question) in questions.enumerated() {
            // The typed answer last, after the options picked with it.
            let labels = (picks[index] ?? []).sorted { $0 == Self.custom ? false : $1 == Self.custom ? true : $0 < $1 }
                .map { $0 == Self.custom ? customText[index] ?? "" : question.options[$0].label }
            answers[question.question] = question.multiSelect ? labels : labels.first
        }
        return answers
    }
}

/// The Mac's held questions: Claude's `AskUserQuestion` comes through the `PermissionRequest`
/// hook, is held up to 590 s (the hook's own limit is 600) and answered by allowing the tool with
/// the picks in its input. One per session; a newer one lets the older go. Answered in the terminal,
/// the picker leaves the transcript and the hook is let go with no decision.
final class QuestionQueue {
    static let tool = "AskUserQuestion"
    private static let waitLimit: TimeInterval = 590

    private(set) var items: [(notice: QuestionNotice, held: HookServer.Held)] = []
    var first: QuestionNotice? { items.first?.notice }

    /// False for anything but a question, which the permission queue takes.
    func take(_ held: HookServer.Held, label: (String) -> SessionLabel, goTitle: (String) -> String, now: Date) -> Bool {
        guard let json = (try? JSONSerialization.jsonObject(with: held.body)) as? [String: Any],
              json["tool_name"] as? String == Self.tool else { return false }
        let input = json["tool_input"] as? [String: Any] ?? [:]
        let questions = ClaudeInputRequest(id: "", input: input).questions
        let transcript = json["transcript_path"] as? String ?? ""
        let sessionId = URL(fileURLWithPath: transcript).deletingPathExtension().lastPathComponent
        guard !questions.isEmpty, questions.allSatisfy({ !$0.options.isEmpty }), !sessionId.isEmpty else {
            HookServer.reply(held, nil)
            return true
        }
        if let older = items.first(where: { $0.notice.sessionId == sessionId }) { release(older.notice) }
        // The hook knows the folder even when the transcript's tail didn't say it.
        var name = label(sessionId)
        if let cwd = json["cwd"] as? String, let folder = cwd.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last {
            name.folder = String(folder)
        }
        let notice = QuestionNotice(sessionId: sessionId, label: name, questions: questions, input: input, receivedAt: now)
        notice.goTitle = goTitle(sessionId)
        items.append((notice, held))
        return true
    }

    func answer(_ notice: QuestionNotice) {
        guard let index = items.firstIndex(where: { $0.notice === notice }) else { return }
        var input = notice.input
        input["answers"] = notice.answers
        let body: [String: Any] = ["hookSpecificOutput": [
            "hookEventName": "PermissionRequest",
            "decision": ["behavior": "allow", "updatedInput": input],
        ]]
        let held = items.remove(at: index).held
        HookServer.reply(held, try? JSONSerialization.data(withJSONObject: body))
    }

    /// No decision: Claude's own picker takes it.
    func release(_ notice: QuestionNotice) {
        guard let index = items.firstIndex(where: { $0.notice === notice }) else { return }
        HookServer.reply(items.remove(at: index).held, nil)
    }

    /// Questions whose time is up, whose hook went, or that the terminal answered.
    func poll(now: Date, pending: (String) -> Bool) {
        for (notice, held) in items {
            let asking = pending(notice.sessionId)
            if HookServer.isGone(held) {
                HookServer.drop(held)
                items.removeAll { $0.notice === notice }
            } else if now.timeIntervalSince(notice.receivedAt) >= Self.waitLimit || (notice.seenPending && !asking) {
                release(notice)
            } else if asking {
                notice.seenPending = true
            }
        }
    }
}
