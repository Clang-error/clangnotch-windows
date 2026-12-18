import Foundation
import WinSDK

/// A session that finished on a question or a choice to make in plain chat, with no question hook
/// holding one (`ChatQuestionDetector`): the Mac's `ChatQuestionCenter.Item`.
final class ChatQuestion {
    let id: String
    let agent: ClosedWingAgent
    let sessionId: String
    let question: String
    let choices: [String]
    let label: SessionLabel
    let goTitle: String
    let at: Date
    /// 창만 닫기, or it came while its session was in front or the notch open: the dropdown stays
    /// up, the wings and the NEEDS YOU 카드 keep it.
    var folded = false
    /// 확인 was pressed: 알림도 지우기 and 창만 닫기 take its place.
    var confirming = false

    init(_ detected: DetectedChatQuestion, agent: ClosedWingAgent, sessionId: String, label: SessionLabel, goTitle: String, at: Date) {
        id = detected.id
        self.agent = agent
        self.sessionId = sessionId
        question = detected.question
        choices = detected.choices
        self.label = label
        self.goTitle = goTitle
        self.at = at
    }
}

/// The Mac's `ChatQuestionCenter`: one question per session, newest first, until the session works
/// again, leaves the list, a question hook takes it, or 알림도 지우기 drops it for good.
final class ChatQuestions {
    private(set) var items: [ChatQuestion] = []
    private var dismissed: Set<String> = []

    /// A finished session's answer, read for a question; nil when it asks none.
    func evaluate(_ turn: CompletedTurn, agent: ClosedWingAgent, asksByHook: Bool, label: SessionLabel, goTitle: String,
                  now: Date) -> ChatQuestion? {
        items.removeAll { $0.agent == agent && $0.sessionId == turn.sessionId }
        guard settings[.detectChatQuestions], !asksByHook,
              let detected = ChatQuestionDetector.detect(in: turn.answer, sessionId: turn.sessionId),
              !dismissed.contains(detected.id) else { return nil }
        let item = ChatQuestion(detected, agent: agent, sessionId: turn.sessionId, label: label, goTitle: goTitle, at: now)
        items.insert(item, at: 0)
        return item
    }

    /// 알림도 지우기: gone, and the same question doesn't come back.
    func dismiss(_ item: ChatQuestion) {
        dismissed.insert(item.id)
        items.removeAll { $0 === item }
    }

    func clearAll() { items.removeAll() }

    /// Keeps the questions of sessions still listed, quiet and with no question hook.
    func sync(listed: Set<String>, working: Set<String>, hooked: Set<String>) {
        items.removeAll { !listed.contains($0.sessionId) || working.contains($0.sessionId) || hooked.contains($0.sessionId) }
    }

    func has(_ agent: ClosedWingAgent) -> Bool { items.contains { $0.agent == agent } }

    /// The one the dropdown shows: the newest not folded away.
    var shown: ChatQuestion? { items.first { !$0.folded } }
}

/// The question and its choices in lines, kept per question and scale.
struct ChatLayout {
    var question: [String]
    var choices: [[String]]
}

/// The Mac's 확인 필요 드롭다운 (`ChatQuestionDropdownView` under `AskPeekHeader`), as wide as the
/// 완료 드롭다운: 확인 필요 beside the notch, the session in a small grey line with 채팅으로 질문, the
/// question and its choices, then the way to the session and 확인, which splits into 알림도 지우기
/// and 창만 닫기 (folding back when the cursor leaves them).
extension Pill {
    private static let chatTop = 32.0 + 8
    private static let chatOriginLine = 14.0
    private static let chatQuestionLine = 17.0
    private static let chatChoiceLine = 15.0
    private static let chatButton = 32.0
    private typealias Box = (x: Double, y: Double, w: Double, h: Double)

    private func chatLayout(_ item: ChatQuestion) -> ChatLayout {
        if let kept = chatLines, kept.item === item, kept.scale == scale { return kept.layout }
        let width = peekRight - peekLeft
        let layout = ChatLayout(question: WinText.wrap(item.question, .ui(.semibold), size: 13, width: width, lines: 4),
                                choices: item.choices.map { WinText.wrap($0, .ui(nil), size: 11.5, width: width - 9, lines: 2) })
        chatLines = (item, scale, layout)
        return layout
    }

    private func chatChoicesHeight(_ layout: ChatLayout) -> Double {
        guard !layout.choices.isEmpty else { return 0 }
        return 2 + layout.choices.map { Double($0.count) * Self.chatChoiceLine }.reduce(0, +) + Double(layout.choices.count - 1) * 3
    }

    private func chatButtonsTop(_ item: ChatQuestion) -> Double {
        let layout = chatLayout(item)
        return Self.chatTop + Self.chatOriginLine + 5 + Double(layout.question.count) * Self.chatQuestionLine
            + chatChoicesHeight(layout) + 10
    }

    func chatHeight(_ item: ChatQuestion) -> Double { chatButtonsTop(item) + Self.chatButton + 12 }

    private static var clearTitle: String { L("알림도 지우기", "Clear notice too") }
    private static var foldTitle: String { L("창만 닫기", "Close only") }

    private func ghostWidth(_ title: String) -> Double { Double(WinText.width(title, .ui(.semibold), size: 11.5)) + 28 }

    /// 확인, at least 96 wide; pressed, 알림도 지우기 and 창만 닫기 at their own widths.
    private func chatEndBoxes(_ item: ChatQuestion) -> (ok: Box?, clear: Box?, fold: Box?) {
        let top = chatButtonsTop(item)
        guard item.confirming else {
            let w = max(96, ghostWidth(L("확인", "OK")))
            return ((peekRight - w, top, w, Self.chatButton), nil, nil)
        }
        let fold = ghostWidth(Self.foldTitle), clear = ghostWidth(Self.clearTitle)
        return (nil, (peekRight - fold - 8 - clear, top, clear, Self.chatButton), (peekRight - fold, top, fold, Self.chatButton))
    }

    private func chatGoBox(_ item: ChatQuestion) -> Box {
        let ends = chatEndBoxes(item)
        let left = ends.ok?.x ?? ends.clear!.x
        return (peekLeft, chatButtonsTop(item), left - 8 - peekLeft, Self.chatButton)
    }

    /// The two ways to close, for the cursor leaving them.
    func chatPairBox(_ item: ChatQuestion) -> (x: Double, y: Double, w: Double, h: Double)? {
        let ends = chatEndBoxes(item)
        guard let clear = ends.clear, let fold = ends.fold else { return nil }
        return (clear.x - 4, clear.y - 4, fold.x + fold.w - clear.x + 8, clear.h + 8)
    }

    func chatHit(_ item: ChatQuestion, x: Double, y: Double) -> DropdownHit? {
        if Self.inside(closeBox, x, y) { return .close }
        let ends = chatEndBoxes(item)
        if let ok = ends.ok, Self.inside(ok, x, y) { return .confirm }
        if let clear = ends.clear, Self.inside(clear, x, y) { return .clearNotice }
        if let fold = ends.fold, Self.inside(fold, x, y) { return .closeOnly }
        if Self.inside(chatGoBox(item), x, y) { return .open }
        return nil
    }

    func drawChat(_ item: ChatQuestion, alpha: Double, now: Date) {
        let age = now.timeIntervalSince(peekShownAt)
        let width = peekRight - peekLeft, layout = chatLayout(item)

        // The agent and 확인 필요 beside the notch; ✕ drops the notice.
        popIn(age: age, alpha: alpha, box: (peekLeft - 4, 0, width + 8, 32)) {
            draw(AgentIcon.of(item.agent), x: peekLeft + 6.5, y: 16, size: 13)
            text(L("확인 필요", "Needs reply"), .ui(.semibold), size: 12, x: peekLeft + 19, clip: 120, y: 16, rgb: Pill.waiting, alpha: 1)
            let close = closeBox
            roundRect(close.x, close.y, close.w, close.h, radius: 11, fill: (Pill.white, hovering(close) ? 0.14 : 0.08), stroke: nil)
            cross(x: close.x + 11, y: 16)
        }

        // The session and 채팅으로 질문, the question, its choices.
        let block = chatButtonsTop(item) - 10 - Self.chatTop
        popIn(age: age, alpha: alpha, box: (peekLeft - 2, Self.chatTop - 2, width + 4, block + 4)) {
            var x = peekLeft
            let mid = Self.chatTop + Self.chatOriginLine / 2
            x = sessionLabel(item.label, size: 11, x: x, y: mid, prominent: false)
            text(L("채팅으로 질문", "Asked in chat"), .ui(nil), size: 10.5, x: x, clip: max(0, peekRight - x), y: mid, rgb: Pill.white, alpha: 0.5)
            var y = Self.chatTop + Self.chatOriginLine + 5
            for line in layout.question {
                text(line, .ui(.semibold), size: 13, x: peekLeft, clip: width, y: y + Self.chatQuestionLine / 2, rgb: Pill.white, alpha: 1)
                y += Self.chatQuestionLine
            }
            if !layout.choices.isEmpty { y += 2 }
            for (index, choice) in layout.choices.enumerated() {
                if index > 0 { y += 3 }
                for (lineIndex, line) in choice.enumerated() {
                    if lineIndex == 0 { dot(x: peekLeft + 2, y: y + Self.chatChoiceLine / 2, radius: 2, rgb: Pill.white, alpha: 0.5) }
                    text(line, .ui(nil), size: 11.5, x: peekLeft + 9, clip: width - 9, y: y + Self.chatChoiceLine / 2, rgb: Pill.white, alpha: 0.8)
                    y += Self.chatChoiceLine
                }
            }
        }

        // The way to the session, then 확인 or the two ways to close.
        let go = chatGoBox(item), ends = chatEndBoxes(item)
        popIn(age: age, delay: 0.07, alpha: alpha, box: (peekLeft - 4, go.y - 4, width + 8, go.h + 8)) {
            roundRect(go.x, go.y, go.w, go.h, radius: 10, fill: (Pill.white, hovering(go) ? 0.18 : 0.12), stroke: nil)
            let titleWidth = Double(WinText.width(item.goTitle, .ui(.semibold), size: 11.5))
            let left = go.x + (go.w - 13 - 5 - titleWidth) / 2, mid = go.y + go.h / 2
            terminalGlyph(x: left, y: mid)
            text(item.goTitle, .ui(.semibold), size: 11.5, x: left + 18, clip: titleWidth + 2, y: mid, rgb: Pill.white, alpha: 1)
            if let ok = ends.ok { ghostButton(L("확인", "OK"), in: ok) }
            if let clear = ends.clear { ghostButton(Self.clearTitle, in: clear) }
            if let fold = ends.fold { ghostButton(Self.foldTitle, in: fold) }
        }
        opacity = 1
    }

    /// The Mac's `SessionLabelText`: the title strong, the folder dim beside it; where the next
    /// text starts.
    func sessionLabel(_ label: SessionLabel, size: Double, x: Double, y: Double, prominent: Bool) -> Double {
        let hasTitle = !(label.title ?? "").isEmpty
        var x = x
        if let title = label.title, hasTitle {
            let w = min(Double(WinText.width(title, .ui(.semibold), size: size)), max(0, peekRight - x))
            text(title, .ui(.semibold), size: size, x: x, clip: w + 1, y: y, rgb: Pill.white, alpha: prominent ? 1 : 0.7)
            x += w + 6
        }
        if !label.folder.isEmpty, x < peekRight {
            let face: WinText.Face = .ui(prominent && !hasTitle ? .semibold : nil)
            let w = min(Double(WinText.width(label.folder, face, size: size)), peekRight - x)
            text(label.folder, face, size: size, x: x, clip: w + 1, y: y, rgb: Pill.white, alpha: prominent ? (hasTitle ? 0.5 : 1) : 0.5)
            x += w + 8
        }
        return x
    }
}
