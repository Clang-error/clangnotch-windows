import Foundation
import WinSDK

/// The Mac's NEEDS YOU 카드, on top of the open notch: what the dropdowns would bring down once it
/// closes. The waiting colour bleeds in from the top left and runs down a rail; the head says NEEDS
/// YOU with ✕, which sends it away. A question shows one step at a time with its options, picked
/// here when the notch can answer it (a single pick goes on by itself, a multi-select one with 다음
/// or 보내기) and only listed when it can't. A permission request shows the tool and what it runs;
/// it is allowed from its dropdown, so the card only offers the way to the session, as for Claude's
/// own permission prompt (Needs OK). A question asked in chat shows the session, 채팅으로 질문, the
/// question and its first choices, and the way to the session.
extension Pill {
    enum Needs {
        case question(QuestionNotice)
        case permission(PermissionNotice, go: String)
        /// Claude's own permission prompt, which no hook holds.
        case claudePrompt(sessionId: String, go: String)
        /// A question asked in chat (`ChatQuestions`).
        case chat(ChatQuestion)
    }

    private static var promptLine: String { L("Claude에서 권한 확인", "Review the permission in Claude") }

    enum NeedsHit: Equatable { case close, open, option(Int), next }

    private static let needsHeadMid = 20.0
    private static let needsBodyTop = 40.0
    private static let needsQuestionLine = 17.0
    private static let needsOption = 28.0
    private static let needsFooter = 30.0
    private static let needsBottom = 12.0
    /// The space under the card before the 한도 or 세션 section.
    static let needsGap = 12.0

    private var needsLeft: Double { Double(windowWidth) / 2 / scale - Self.openWidth / 2 + 16 }
    private var needsRight: Double { Double(windowWidth) / 2 / scale + Self.openWidth / 2 - 16 }
    /// Text starts past the rail.
    private var needsTextLeft: Double { needsLeft + 18 }

    private static let needsTone = Pill.waiting
    private static let needsNameLine = 17.0

    /// The question's lines and each option's label, wrapped once per step.
    private func needsLines(_ notice: QuestionNotice) -> (question: [String], options: [String]) {
        let key = "\(ObjectIdentifier(notice).hashValue)|\(notice.step)|\(scale)"
        if let kept = needsCache, kept.key == key { return kept.lines }
        let width = needsRight - 14 - needsTextLeft
        var lines: (question: [String], options: [String]) = ([], [])
        if notice.questions.indices.contains(notice.step) {
            let question = notice.questions[notice.step]
            lines.question = WinText.wrap(question.question, .ui(.semibold), size: 13, width: width, lines: 3)
            lines.options = question.options.map { WinText.wrap($0.label, .ui(nil), size: 12.5, width: width - 22, lines: 1).first ?? "" }
        } else {
            let name = notice.agent == .codex ? "Codex" : "Claude"
            lines.question = [L("\(name)에서 확인", "See \(name)")]
        }
        needsCache = (key, lines)
        return lines
    }

    /// A chat question's lines and its first three choices, one line each.
    private func needsLines(_ item: ChatQuestion) -> (question: [String], options: [String]) {
        let key = "chat|\(item.id)|\(scale)"
        if let kept = needsCache, kept.key == key { return kept.lines }
        let width = needsRight - 14 - needsTextLeft
        let lines = (WinText.wrap(item.question, .ui(.medium), size: 12.5, width: width, lines: 3),
                     item.choices.prefix(3).map { WinText.wrap($0, .ui(nil), size: 11.5, width: width, lines: 1).first ?? "" })
        needsCache = (key, lines)
        return lines
    }

    private func permissionLines(_ notice: PermissionNotice) -> [String] {
        Array(notice.text.lines.prefix(2)).map {
            WinText.wrap($0, .ui(nil), size: 12, width: needsRight - 14 - needsTextLeft, lines: 1).first ?? ""
        }
    }

    /// The card's height, 0 with nothing waiting.
    var needsHeight: Double {
        switch needs {
        case nil: return 0
        case .question(let notice)?:
            let lines = needsLines(notice)
            return Self.needsBodyTop + Double(lines.question.count) * Self.needsQuestionLine + 8
                + Double(lines.options.count) * Self.needsOption + 6 + Self.needsFooter + Self.needsBottom
        case .permission(let notice, _)?:
            return Self.needsBodyTop + Self.needsQuestionLine + Double(permissionLines(notice).count) * 16 + 10
                + Self.needsFooter + Self.needsBottom
        case .claudePrompt?:
            return Self.needsBodyTop + Self.needsQuestionLine + 10 + Self.needsFooter + Self.needsBottom
        case .chat(let item)?:
            let lines = needsLines(item)
            return Self.needsBodyTop + Self.needsNameLine + 4 + Double(lines.question.count) * Self.needsQuestionLine
                + Double(lines.options.count) * 16 + 10 + Self.needsFooter + Self.needsBottom
        }
    }

    /// The card's top, scrolled with the list.
    private var needsTop: Double { 44 + 4 - listScroll }

    private typealias Box = (x: Double, y: Double, w: Double, h: Double)

    /// Every place to click on the card, from its top.
    private func needsBoxes() -> [(hit: NeedsHit, box: Box)] {
        guard let needs else { return [] }
        let top = needsTop, height = needsHeight
        var boxes: [(hit: NeedsHit, box: Box)] = [(.close, (needsRight - 32, top + Self.needsHeadMid - 10, 20, 20))]
        let footerTop = top + height - Self.needsBottom - Self.needsFooter
        let go: String
        switch needs {
        case .question(let notice):
            go = notice.goTitle
            let lines = needsLines(notice)
            if notice.answerable {
                let first = top + Self.needsBodyTop + Double(lines.question.count) * Self.needsQuestionLine + 8
                for index in lines.options.indices {
                    boxes.append((.option(index), (needsTextLeft - 6, first + Double(index) * Self.needsOption, needsRight - 8 - needsTextLeft, Self.needsOption - 2)))
                }
                if notice.questions.indices.contains(notice.step), notice.questions[notice.step].multiSelect || notice.step > 0 {
                    let title = nextTitle(notice), width = Double(WinText.width(title, .ui(.semibold), size: 12.5)) + 28
                    boxes.append((.next, (needsRight - 14 - width, footerTop, width, Self.needsFooter)))
                }
            }
        case .permission(_, let title), .claudePrompt(_, let title):
            go = title
        case .chat(let item):
            go = item.goTitle
        }
        if !go.isEmpty {
            boxes.append((.open, (needsTextLeft - 6, footerTop, Double(WinText.width(go, .ui(.semibold), size: 12.5)) + 46, Self.needsFooter)))
        }
        return boxes
    }

    private func nextTitle(_ notice: QuestionNotice) -> String {
        notice.step < notice.questions.count - 1 ? L("다음", "Next") : L("보내기", "Send")
    }

    /// What a click at a screen point on the card does.
    func needsHit(at point: POINT) -> NeedsHit? {
        let x = Double(Int(point.x) - windowLeft) / scale, y = Double(Int(point.y) - windowTop) / scale
        guard y >= 44 else { return nil }
        return needsBoxes().first { Self.inside($0.box, x, y) }?.hit
    }

    func drawNeeds() {
        guard let needs else { return }
        let top = needsTop, height = needsHeight, left = needsLeft, right = needsRight
        let agent: ClosedWingAgent
        switch needs {
        case .question(let notice): agent = notice.agent
        case .permission, .claudePrompt: agent = .claude
        case .chat(let item): agent = item.agent
        }
        let tone = Self.needsTone
        roundRect(left, top, right - left, height, radius: 14, fill: (Pill.white, 0.05), stroke: (Pill.white, 0.08))
        // The agent's colour from the top left corner.
        let s = scale
        paint(left, top, min(240, right - left), min(140, height), rgb: tone) { px, py in
            let dx = px / s - left, dy = py / s - top
            return 0.16 * exp(-(dx * dx + dy * dy) / (2 * 80 * 80)) * Self.insideRounded(dx, dy, w: right - left, h: height, r: 14)
        }
        roundRect(left + 4, top + 10, 3, height - 20, radius: 1.5, fill: (tone, 1), stroke: nil)

        draw(AgentIcon.of(agent), x: needsTextLeft + 6, y: top + Self.needsHeadMid, size: 13)
        text("NEEDS YOU", .ui(.semibold), size: 12, x: needsTextLeft + 19, clip: 120, y: top + Self.needsHeadMid, rgb: tone, alpha: 1)
        let boxes = needsBoxes()
        for (hit, box) in boxes where hit == .close {
            roundRect(box.x, box.y, box.w, box.h, radius: 10, fill: (Pill.white, hovering(box) ? 0.14 : 0.08), stroke: nil)
            cross(x: box.x + 10, y: box.y + 10)
        }

        var y = top + Self.needsBodyTop
        let width = right - 14 - needsTextLeft
        switch needs {
        case .question(let notice):
            let lines = needsLines(notice)
            for line in lines.question {
                text(line, .ui(.semibold), size: 13, x: needsTextLeft, clip: width, y: y + Self.needsQuestionLine / 2, rgb: Pill.white, alpha: 0.92)
                y += Self.needsQuestionLine
            }
            y += 8
            let multi = notice.questions.indices.contains(notice.step) && notice.questions[notice.step].multiSelect
            let picked = notice.picks[notice.step] ?? []
            for (index, label) in lines.options.enumerated() {
                let mid = y + (Self.needsOption - 2) / 2
                if let box = boxes.first(where: { $0.hit == .option(index) })?.box, hovering(box) || picked.contains(index) {
                    roundRect(box.x, box.y, box.w, box.h, radius: 8, fill: picked.contains(index) ? (tone, 0.22) : (Pill.white, 0.07), stroke: nil)
                }
                if notice.answerable {
                    mark(x: needsTextLeft + 5, y: mid, square: multi, on: picked.contains(index), rgb: tone)
                } else {
                    dot(x: needsTextLeft + 5, y: mid, radius: 2, rgb: Pill.white, alpha: 0.5)
                }
                text(label, .ui(nil), size: 12.5, x: needsTextLeft + 18, clip: width - 22, y: mid, rgb: Pill.white,
                     alpha: notice.answerable ? 0.88 : 0.7)
                y += Self.needsOption
            }
            if notice.questions.count > 1 {
                let footerMid = top + height - Self.needsBottom - Self.needsFooter / 2
                let step = "\(notice.step + 1)/\(notice.questions.count)"
                let stepWidth = Double(WinText.width(step, .ui(nil), size: 11.5))
                let nextLeft = boxes.first { $0.hit == .next }?.box.x ?? right - 14
                text(step, .ui(nil), size: 11.5, x: nextLeft - 10 - stepWidth, clip: stepWidth + 2, y: footerMid, rgb: Pill.white, alpha: 0.45)
            }
            for (hit, box) in boxes where hit == .next {
                let ready = notice.picks[notice.step]?.isEmpty == false
                roundRect(box.x, box.y, box.w, box.h, radius: 10, fill: ready ? (tone, hovering(box) ? 0.5 : 0.38) : (Pill.white, 0.07), stroke: nil)
                let title = nextTitle(notice)
                text(title, .ui(.semibold), size: 12.5, x: box.x + 14, clip: box.w, y: box.y + box.h / 2, rgb: Pill.white, alpha: ready ? 1 : 0.4)
            }
        case .permission(let notice, _):
            text(notice.toolName, .ui(.semibold), size: 13, x: needsTextLeft, clip: width, y: y + Self.needsQuestionLine / 2, rgb: Pill.white, alpha: 0.92)
            y += Self.needsQuestionLine
            for line in permissionLines(notice) {
                text(line, .ui(nil), size: 12, x: needsTextLeft, clip: width, y: y + 8, rgb: Pill.white, alpha: 0.65)
                y += 16
            }
        case .claudePrompt:
            text(Self.promptLine, .ui(.semibold), size: 13, x: needsTextLeft, clip: width, y: y + Self.needsQuestionLine / 2,
                 rgb: Pill.white, alpha: 0.92)
        case .chat(let item):
            // The session, then 채팅으로 질문 on a faint capsule of the waiting colour.
            let mid = y + Self.needsNameLine / 2
            var x = needsTextLeft
            let hasTitle = !(item.label.title ?? "").isEmpty
            if let title = item.label.title, hasTitle {
                let w = min(Double(WinText.width(title, .ui(.semibold), size: 12)), right - 14 - x)
                text(title, .ui(.semibold), size: 12, x: x, clip: w + 1, y: mid, rgb: Pill.white, alpha: 1)
                x += w + 6
            }
            if !item.label.folder.isEmpty, x < right - 14 {
                let face: WinText.Face = .ui(hasTitle ? nil : .semibold)
                let w = min(Double(WinText.width(item.label.folder, face, size: 12)), right - 14 - x)
                text(item.label.folder, face, size: 12, x: x, clip: w + 1, y: mid, rgb: Pill.white, alpha: hasTitle ? 0.5 : 1)
                x += w + 6
            }
            let tag = L("채팅으로 질문", "Asked in chat"), tagWidth = Double(WinText.width(tag, .ui(.semibold), size: 9.5)) + 12
            if x + tagWidth <= right - 14 {
                roundRect(x, mid - 8, tagWidth, 16, radius: 8, fill: (tone, 0.14), stroke: nil)
                text(tag, .ui(.semibold), size: 9.5, x: x + 6, clip: tagWidth - 6, y: mid, rgb: tone, alpha: 1)
            }
            y += Self.needsNameLine + 4
            let lines = needsLines(item)
            for line in lines.question {
                text(line, .ui(.medium), size: 12.5, x: needsTextLeft, clip: width, y: y + Self.needsQuestionLine / 2, rgb: Pill.white, alpha: 0.92)
                y += Self.needsQuestionLine
            }
            for line in lines.options {
                text(line, .ui(nil), size: 11.5, x: needsTextLeft, clip: width, y: y + 8, rgb: Pill.white, alpha: 0.7)
                y += 16
            }
        }
        for (hit, box) in boxes where hit == .open {
            let title: String
            switch needs {
            case .question(let notice): title = notice.goTitle
            case .permission(_, let go), .claudePrompt(_, let go): title = go
            case .chat(let item): title = item.goTitle
            }
            roundRect(box.x, box.y, box.w, box.h, radius: 10, fill: (Pill.white, hovering(box) ? 0.18 : 0.12), stroke: nil)
            terminalGlyph(x: box.x + 14, y: box.y + box.h / 2)
            text(title, .ui(.semibold), size: 12.5, x: box.x + 32, clip: box.w, y: box.y + box.h / 2, rgb: Pill.white, alpha: 1)
        }
    }

    /// A radio circle, or a check box for a multi-select question, filled when picked.
    private func mark(x: Double, y: Double, square: Bool, on: Bool, rgb: (Double, Double, Double)) {
        let size = 11.0
        roundRect(x - size / 2, y - size / 2, size, size, radius: square ? 3 : size / 2,
                  fill: on ? (rgb, 1) : (Pill.white, 0.04), stroke: on ? nil : (Pill.white, 0.45))
        if on { dot(x: x, y: y, radius: square ? 2.2 : 2.5, rgb: Pill.white, alpha: 1) }
    }

    /// 1 inside a rounded box of this size from its top left corner, 0 outside, so the tint keeps to the card.
    private static func insideRounded(_ x: Double, _ y: Double, w: Double, h: Double, r: Double) -> Double {
        guard x >= 0, y >= 0, x <= w, y <= h else { return 0 }
        let cx = min(max(x, r), w - r), cy = min(max(y, r), h - r)
        let d = ((x - cx) * (x - cx) + (y - cy) * (y - cy)).squareRoot()
        return min(max(r - d + 0.5, 0), 1)
    }
}
