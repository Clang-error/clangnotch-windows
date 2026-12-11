import Foundation
import WinSDK

/// The Mac's 질문 드롭다운 (`QuestionOptionsView` under `questionHeader`), as wide as the open
/// notch: 질문 beside the notch, the session named as the 완료 드롭다운 names it, then one question
/// at a time with its options; a single pick goes on by itself, a multi-select one with 다음 or 보내기. A Claude
/// question ends with 직접 입력, an answer typed in the row (`AnswerField`). A Codex app question is answered the same way when 노치에서
/// 답하기 is on; otherwise it is only shown, as the Mac shows one it can't answer: every question with its
/// options as a list, and the way to Codex. A wait with no questions (Claude's Notification hook) says
/// where to look and gives the way there.
///
/// The 크기 손잡이 in the bottom right corner makes it about 55% by 62% of the screen with everything
/// under the first row 1.4 times the size (`k`), and back.
extension Pill {
    private static let orange = (255.0, 149.0, 0.0)
    private static let claude = (230.0, 102.0, 25.0)
    /// The Codex glow's blue, the Mac's colour for a Codex question.
    private static let codex = (51.0, 127.5, 255.0)

    private static func accent(_ notice: QuestionNotice) -> (Double, Double, Double) {
        notice.agent == .codex ? codex : claude
    }

    /// The picks' colour: the Mac's orange for Claude, the Codex blue for Codex.
    private static func pick(_ notice: QuestionNotice) -> (Double, Double, Double) {
        notice.agent == .codex ? codex : orange
    }
    private static let sessionTop = 32.0 + 8

    /// The Mac's `questionScale`: 1.4 for the question made larger with the 크기 손잡이.
    private var k: Double {
        if case .question(let notice)? = peek, notice.enlarged { return 1.4 }
        return 1
    }
    private var sessionLine: Double { 20 * k }
    private var groupLine: Double { 14 * k }
    /// The 완료 드롭다운's headline: 12.5 pt at 80%.
    private var questionLine: Double { 15 * k }
    private var labelLine: Double { 17 * k }
    private var descriptionLine: Double { 15 * k }
    private var footerHeight: Double { 28 * k }
    /// 직접 입력's row: one line, as an option without a description.
    private var customHeight: Double { 16 * k + labelLine }

    struct QuestionLayout {
        var question: [String]
        /// Per option: the label and its description's lines.
        var options: [(label: [String], description: [String])]
    }

    /// The Mac's `expandedQuestionSize`: 55% by 62% of the notch's display, at most 1100 by 700.
    static var enlargedQuestionSize: (width: Double, height: Double) {
        let screenWidth = Double(monitor.right - monitor.left) / WinText.scale
        let screenHeight = Double(monitor.bottom - monitor.top) / WinText.scale
        return (min(1100, (screenWidth * 0.55).rounded()), min(700, (screenHeight * 0.62).rounded()))
    }

    /// The body's width with this question down.
    func questionWidth(_ notice: QuestionNotice) -> Double {
        notice.enlarged ? Self.enlargedQuestionSize.width : Self.openWidth
    }

    private var shownWidth: Double {
        if case .question(let notice)? = peek { return questionWidth(notice) }
        return Self.openWidth
    }
    var questionLeft: Double { Double(windowWidth) / 2 / scale - shownWidth / 2 + 16 }
    var questionRight: Double { Double(windowWidth) / 2 / scale + shownWidth / 2 - 16 }
    private var questionClose: (x: Double, y: Double, w: Double, h: Double) { (questionRight - 22, 16 - 11, 22, 22) }

    /// Under the session's name, or in its place when the session is unknown.
    private func questionTop(_ notice: QuestionNotice) -> Double {
        Self.sessionTop + (notice.label.isEmpty ? 0 : sessionLine + 6 * k)
    }

    private func layouts(_ notice: QuestionNotice) -> [QuestionLayout] {
        if let kept = questionLines, kept.notice === notice, kept.scale == scale, kept.k == k { return kept.layouts }
        let width = questionRight - questionLeft
        let inner = width - (24 + 12 + 8) * k
        let layouts = notice.questions.map { question in
            QuestionLayout(
                question: WinText.wrap(question.question, .ui(nil), size: 12.5 * k, width: width, lines: 4),
                options: question.options.map { option in
                    (WinText.wrap(option.label, .ui(.medium), size: 13 * k, width: inner, lines: 2),
                     option.description.isEmpty ? [] : WinText.wrap(option.description, .ui(nil), size: 12 * k, width: inner, lines: 2))
                })
        }
        questionLines = (notice, scale, k, layouts)
        return layouts
    }

    private func optionHeight(_ option: (label: [String], description: [String])) -> Double {
        16 * k + Double(option.label.count) * labelLine
            + (option.description.isEmpty ? 0 : 2 * k + Double(option.description.count) * descriptionLine)
    }

    private func blockHeight(_ question: AgentInputQuestion, _ layout: QuestionLayout, custom: Bool) -> Double {
        (question.multiSelect ? groupLine + 4 * k : 0) + Double(layout.question.count) * questionLine
            + 17 * k + layout.options.map(optionHeight).reduce(0, +) + Double(layout.options.count - 1) * 5 * k
            + (custom ? 5 * k + customHeight : 0)
    }

    /// A shown-only question block: its header when there are several, the question, a rule, the
    /// options as a list.
    private func listedHeight(_ notice: QuestionNotice, _ index: Int) -> Double {
        let question = notice.questions[index], layout = layouts(notice)[index]
        let header = notice.questions.count > 1 || question.multiSelect ? groupLine + 4 * k : 0
        let options = layout.options.map { Double($0.label.count) * labelLine
            + ($0.description.isEmpty ? 0 : 2 * k + Double($0.description.count) * descriptionLine) }
        return header + Double(layout.question.count) * questionLine + 17 * k
            + options.reduce(0, +) + Double(max(0, options.count - 1)) * 5 * k
    }

    /// Sized once for the tallest question, and no taller than the open notch at its most (or the
    /// larger size's height).
    func questionHeight(_ notice: QuestionNotice) -> Double {
        let limit = notice.enlarged ? Self.enlargedQuestionSize.height : Self.contentHeight(rows: Self.maxRows, limits: 0)
        let body: Double
        if !notice.answerable {
            body = notice.questions.isEmpty ? questionLine
                : notice.questions.indices.map { listedHeight(notice, $0) }.reduce(0, +)
                    + Double(max(0, notice.questions.count - 1)) * 21 * k
        } else {
            body = zip(notice.questions, layouts(notice)).map { blockHeight($0, $1, custom: notice.allowsCustom) }.max() ?? 0
        }
        return min(questionTop(notice) + body + 10 * k + footerHeight + 12 * k, limit)
    }

    private func footerTop(_ notice: QuestionNotice) -> Double { questionHeight(notice) - 12 * k - footerHeight }

    private func optionBoxes(_ notice: QuestionNotice) -> [(x: Double, y: Double, w: Double, h: Double)] {
        rowBoxes(notice).options
    }

    /// The options that fit, then 직접 입력, whose room is kept first so a long list can't push it out.
    private func rowBoxes(_ notice: QuestionNotice)
        -> (options: [(x: Double, y: Double, w: Double, h: Double)], custom: (x: Double, y: Double, w: Double, h: Double)?) {
        let question = notice.questions[notice.step], layout = layouts(notice)[notice.step]
        var y = questionTop(notice) + (question.multiSelect ? groupLine + 4 * k : 0)
            + Double(layout.question.count) * questionLine + 17 * k
        let limit = footerTop(notice) - 10 * k - (notice.allowsCustom ? customHeight + 5 * k : 0)
        var boxes: [(x: Double, y: Double, w: Double, h: Double)] = []
        for option in layout.options {
            let h = optionHeight(option)
            guard y + h <= limit else { break }
            boxes.append((questionLeft, y, questionRight - questionLeft, h))
            y += h + 5 * k
        }
        guard notice.allowsCustom else { return (boxes, nil) }
        return (boxes, (questionLeft, y, questionRight - questionLeft, customHeight))
    }

    /// Where the typed text sits in 직접 입력's row: after the mark, before ↩ 보내기.
    private func customTextBox(_ box: (x: Double, y: Double, w: Double, h: Double)) -> (x: Double, y: Double, w: Double, h: Double) {
        let left = box.x + 32 * k, hint = Double(WinText.width(Self.sendHint, .ui(nil), size: 11 * k))
        return (left, box.y + 2 * k, box.x + box.w - 20 * k - hint - left, box.h - 4 * k)
    }

    private static var sendHint: String { L("↩ 보내기", "↩ Send") }

    /// The row's fill, for the text box to match: on glass what the row shows along the box's top,
    /// where the text doesn't reach.
    func customFieldColor(_ notice: QuestionNotice) -> (UInt8, UInt8, UInt8) {
        if glassAmount > 0, let frame = customFieldFrame(notice) {
            return shown(left: Int(frame.left) - windowLeft, right: Int(frame.right) - windowLeft, top: Int(frame.top) - windowTop, rows: 2)
        }
        guard notice.picks[notice.step]?.contains(QuestionNotice.custom) == true else { return (15, 15, 15) }
        let color = Self.pick(notice)
        return (UInt8(color.0 * 0.2), UInt8(color.1 * 0.2), UInt8(color.2 * 0.2))
    }

    /// The text's size in 직접 입력, in pixels, for the text box.
    var customFieldSize: Int { Int((13 * k * scale).rounded()) }

    /// The text box's place on screen, in pixels, while the row is being typed in.
    func customFieldFrame(_ notice: QuestionNotice) -> RECT? {
        guard let row = rowBoxes(notice).custom else { return nil }
        let box = customTextBox(row)
        return RECT(left: Int32(windowLeft) + Int32((box.x * scale).rounded()), top: Int32(windowTop) + Int32((box.y * scale).rounded()),
                    right: Int32(windowLeft) + Int32(((box.x + box.w) * scale).rounded()),
                    bottom: Int32(windowTop) + Int32(((box.y + box.h) * scale).rounded()))
    }

    private func backBox(_ notice: QuestionNotice) -> (x: Double, y: Double, w: Double, h: Double)? {
        guard notice.step > 0 else { return nil }
        let w = Double(WinText.width(L("이전", "Back"), .ui(.semibold), size: 12 * k)) + 33 * k
        return (questionLeft, footerTop(notice), w, footerHeight)
    }

    private func goBox(_ notice: QuestionNotice, title: String) -> (x: Double, y: Double, w: Double, h: Double) {
        let w = Double(WinText.width(title, .ui(.semibold), size: 12.5)) + 46
        return (questionRight - w, footerTop(notice), w, footerHeight)
    }

    private func nextBox(_ notice: QuestionNotice, before go: (x: Double, y: Double, w: Double, h: Double))
        -> (x: Double, y: Double, w: Double, h: Double)? {
        guard notice.questions[notice.step].multiSelect else { return nil }
        let w = Double(WinText.width(nextTitle(notice), .ui(.semibold), size: 12 * k)) + 28 * k
        return (go.x - 8 * k - w, footerTop(notice), w, footerHeight)
    }

    /// The open body's bottom corner radius (`shape`'s, fully open).
    private static let openCorner = 24.0

    /// The 크기 손잡이's arc: the body's bottom right corner, the corner's radius across.
    private func resizeArc(_ notice: QuestionNotice) -> (x: Double, y: Double, w: Double, h: Double) {
        let right = Double(windowWidth) / 2 / scale + questionWidth(notice) / 2
        return (right - Self.openCorner, questionHeight(notice) - Self.openCorner, Self.openCorner, Self.openCorner)
    }

    /// The Mac's handle is there for a question with questions to show.
    private func hasResizeHandle(_ notice: QuestionNotice) -> Bool { !notice.questions.isEmpty }

    /// The arc with room around it, as the Mac pads it by 8.
    private func resizeHitBox(_ notice: QuestionNotice) -> (x: Double, y: Double, w: Double, h: Double) {
        let arc = resizeArc(notice)
        return (arc.x - 8, arc.y - 8, arc.w + 8, arc.h + 8)
    }

    private func nextTitle(_ notice: QuestionNotice) -> String {
        notice.step == notice.questions.count - 1 ? L("보내기", "Send") : L("다음", "Next")
    }

    private func nextReady(_ notice: QuestionNotice) -> Bool {
        notice.picks[notice.step]?.isEmpty == false && (notice.step < notice.questions.count - 1 || notice.canSend)
    }

    func questionHit(_ notice: QuestionNotice, x: Double, y: Double) -> DropdownHit? {
        if Self.inside(questionClose, x, y) { return .close }
        let go = goBox(notice, title: notice.goTitle)
        if Self.inside(go, x, y) { return .terminal }
        guard notice.answerable else {
            return hasResizeHandle(notice) && Self.inside(resizeHitBox(notice), x, y) ? .resize : nil
        }
        if let next = nextBox(notice, before: go), Self.inside(next, x, y), nextReady(notice) { return .next }
        if let back = backBox(notice), Self.inside(back, x, y) { return .back }
        let rows = rowBoxes(notice)
        for (index, box) in rows.options.enumerated() where Self.inside(box, x, y) { return .option(index) }
        if let custom = rows.custom, Self.inside(custom, x, y) { return .custom }
        if hasResizeHandle(notice), Self.inside(resizeHitBox(notice), x, y) { return .resize }
        return nil
    }

    func drawQuestion(_ notice: QuestionNotice, alpha: Double, now: Date) {
        let goTitle = notice.goTitle
        let age = now.timeIntervalSince(peekShownAt)
        let width = questionRight - questionLeft

        // The agent and 질문 beside the notch; ✕ leaves it to the agent's own picker.
        popIn(age: age, alpha: alpha, box: (questionLeft - 4, 0, width + 8, 32)) {
            draw(AgentIcon.of(notice.agent), x: questionLeft + 6.5, y: 16, size: 13)
            text(L("질문", "Question"), .ui(.semibold), size: 12, x: questionLeft + 19, clip: 100, y: 16, rgb: Self.accent(notice), alpha: 1)
            let close = questionClose
            roundRect(close.x, close.y, close.w, close.h, radius: 11, fill: (Pill.white, hovering(close) ? 0.14 : 0.08), stroke: nil)
            cross(x: close.x + 11, y: 16)
        }

        // The session, the question and the footer come with the dropdown; the options rise in
        // one after another.
        opacity = alpha

        // The session: its name at full ink, the folder beside it dimmer, or the folder alone.
        let label = notice.label, hasTitle = !(label.title ?? "").isEmpty
        var x = questionLeft
        let sessionMid = Self.sessionTop + sessionLine / 2
        if let title = label.title, hasTitle {
            let w = min(Double(WinText.width(title, .ui(.semibold), size: 15 * k)), questionRight - x)
            text(title, .ui(.semibold), size: 15 * k, x: x, clip: w + 1, y: sessionMid, rgb: Pill.white, alpha: 1)
            x += w + 6 * k
        }
        if !label.folder.isEmpty, x < questionRight {
            text(label.folder, .ui(hasTitle ? nil : .semibold), size: 15 * k, x: x, clip: questionRight - x, y: sessionMid,
                 rgb: Pill.white, alpha: hasTitle ? 0.7 : 1)
        }
        if hasResizeHandle(notice) { drawResizeHandle(notice) }

        guard notice.answerable else {
            drawListed(notice, alpha: alpha)
            opacity = 1
            return
        }
        let question = notice.questions[notice.step], layout = layouts(notice)[notice.step]

        // The question.
        var y = questionTop(notice)
        if question.multiSelect {
            text(L("\(question.header) (복수 선택)", "\(question.header) (multiple choice)"), .ui(.semibold), size: 10.5 * k,
                 x: questionLeft, clip: width, y: y + groupLine / 2, rgb: Self.pick(notice), alpha: 1)
            y += groupLine + 4 * k
        }
        for line in layout.question {
            text(line, .ui(nil), size: 12.5 * k, x: questionLeft, clip: width, y: y + questionLine / 2, rgb: Pill.white, alpha: 0.8)
            y += questionLine
        }
        y += 8 * k
        roundRect(questionLeft, y, width, 1, radius: 0, fill: (Pill.white, 0.1), stroke: nil)

        // The options, each a row with its circle or box.
        let picked = notice.picks[notice.step] ?? []
        let rows = rowBoxes(notice)
        for (index, box) in rows.options.enumerated() {
            popIn(.rise, age: age, delay: Double(min(index, 6)) * 0.035, alpha: alpha, box: (box.x - 2, box.y - 2, box.w + 4, box.h + 4)) {
                drawOption(index, in: box, question: question, layout: layout, picked: picked.contains(index), color: Self.pick(notice))
            }
        }
        if let box = rows.custom {
            popIn(.rise, age: age, delay: Double(min(rows.options.count, 6)) * 0.035, alpha: alpha,
                  box: (box.x - 2, box.y - 2, box.w + 4, box.h + 4)) {
                drawCustom(notice, in: box, multiSelect: question.multiSelect, picked: picked.contains(QuestionNotice.custom))
            }
        }

        // 이전 or where else to answer, then 다음 or 보내기, then the way to the session.
        opacity = alpha
        let mid = footerTop(notice) + footerHeight / 2
        if let back = backBox(notice) {
            roundRect(back.x, back.y, back.w, back.h, radius: 10 * k, fill: hovering(back) ? (Pill.white, 0.06) : nil,
                      stroke: (Pill.white, 0.22))
            chevron(x: back.x + 10 * k, y: mid)
            text(L("이전", "Back"), .ui(.semibold), size: 12 * k, x: back.x + 23 * k, clip: back.w, y: mid, rgb: Pill.white, alpha: 0.75)
        } else if !notice.allowsCustom {
            // With 직접 입력 there are no other answers to give elsewhere.
            let name = notice.agent == .codex ? "Codex" : "Claude"
            text(L("다른 답은 \(name)에서", "Other answers in \(name)"), .ui(nil), size: 11.5 * k, x: questionLeft, clip: width / 2, y: mid,
                 rgb: Pill.white, alpha: 0.4)
        }
        let go = goBox(notice, title: goTitle)
        if let next = nextBox(notice, before: go) {
            let ready = nextReady(notice)
            roundRect(next.x, next.y, next.w, next.h, radius: 10 * k, fill: ready ? (Self.pick(notice), 1) : (Pill.white, 0.08), stroke: nil)
            let title = nextTitle(notice), w = Double(WinText.width(title, .ui(.semibold), size: 12 * k))
            text(title, .ui(.semibold), size: 12 * k, x: next.x + (next.w - w) / 2, clip: w + 2, y: mid,
                 rgb: ready ? (0, 0, 0) : Pill.white, alpha: ready ? 1 : 0.4)
        }
        drawGo(go, title: goTitle, mid: mid)
        opacity = 1
    }

    /// The way to the session: the terminal glyph and its title, which keep their size in the larger
    /// question as the Mac's `PeekBarButton` keeps them; only its height grows.
    private func drawGo(_ go: (x: Double, y: Double, w: Double, h: Double), title: String, mid: Double) {
        roundRect(go.x, go.y, go.w, go.h, radius: 10 * k, fill: (Pill.white, hovering(go) ? 0.18 : 0.12), stroke: nil)
        terminalGlyph(x: go.x + 14, y: mid)
        text(title, .ui(.semibold), size: 12.5, x: go.x + 32, clip: go.w, y: mid, rgb: Pill.white, alpha: 1)
    }

    /// Every question with its options as a dotted list, then where to answer and the way there.
    private func drawListed(_ notice: QuestionNotice, alpha: Double) {
        let width = questionRight - questionLeft, limit = footerTop(notice) - 10 * k, accent = Self.accent(notice)
        var y = questionTop(notice)
        let name = notice.agent == .codex ? "Codex" : "Claude"
        if notice.questions.isEmpty {
            text(L("\(name)에서 확인", "See \(name)"), .ui(nil), size: 11 * k, x: questionLeft, clip: width, y: y + questionLine / 2,
                 rgb: Pill.white, alpha: 0.7)
        }
        for (index, question) in notice.questions.enumerated() {
            let layout = layouts(notice)[index]
            if index > 0 {
                y += 10 * k
                guard y < limit else { break }
                roundRect(questionLeft, y, width, 1, radius: 0, fill: (Pill.white, 0.1), stroke: nil)
                y += 11 * k
            }
            if notice.questions.count > 1 || question.multiSelect {
                let header = question.multiSelect ? L("\(question.header) (복수 선택)", "\(question.header) (multiple choice)") : question.header
                text(header, .ui(.semibold), size: 10.5 * k, x: questionLeft, clip: width, y: y + groupLine / 2, rgb: accent, alpha: 1)
                y += groupLine + 4 * k
            }
            for line in layout.question where y + questionLine <= limit {
                text(line, .ui(nil), size: 12.5 * k, x: questionLeft, clip: width, y: y + questionLine / 2, rgb: Pill.white, alpha: 0.8)
                y += questionLine
            }
            y += 8 * k
            roundRect(questionLeft, y, width, 1, radius: 0, fill: (Pill.white, 0.1), stroke: nil)
            y += 9 * k
            for (optionIndex, option) in layout.options.enumerated() {
                if optionIndex > 0 { y += 5 * k }
                let textX = questionLeft + 9 * k
                for (lineIndex, label) in option.label.enumerated() where y + labelLine <= limit {
                    if lineIndex == 0 { dot(x: questionLeft + 2 * k, y: y + labelLine / 2, radius: 2 * k, rgb: Pill.white, alpha: 0.5) }
                    text(label, .ui(nil), size: 13 * k, x: textX, clip: questionRight - textX, y: y + labelLine / 2, rgb: Pill.white, alpha: 0.85)
                    y += labelLine
                }
                if !option.description.isEmpty { y += 2 * k }
                for description in option.description where y + descriptionLine <= limit {
                    text(description, .ui(nil), size: 12 * k, x: textX, clip: questionRight - textX, y: y + descriptionLine / 2,
                         rgb: Pill.white, alpha: 0.5)
                    y += descriptionLine
                }
            }
        }

        opacity = alpha
        let mid = footerTop(notice) + footerHeight / 2
        if !notice.questions.isEmpty {
            text(L("\(name)에서 답하기", "Answer in \(name)"), .ui(nil), size: 11.5 * k, x: questionLeft, clip: width / 2, y: mid,
                 rgb: Pill.white, alpha: 0.4)
        }
        drawGo(goBox(notice, title: notice.goTitle), title: notice.goTitle, mid: mid)
    }

    /// One option: its row, its circle or box, the label and the description.
    private func drawOption(_ index: Int, in box: (x: Double, y: Double, w: Double, h: Double), question: AgentInputQuestion,
                            layout: QuestionLayout, picked on: Bool, color: (Double, Double, Double)) {
        slab(box, picked: on, over: hovering(box), color: color, stroke: on ? (color, 0.7) : nil)
        let option = layout.options[index]
        var line = box.y + 8 * k + labelLine / 2
        mark(x: box.x + 12 * k, y: line, multiSelect: question.multiSelect, picked: on, color: color)
        let textX = box.x + 32 * k, clip = box.x + box.w - 12 * k - textX
        for label in option.label {
            text(label, .ui(.medium), size: 13 * k, x: textX, clip: clip, y: line, rgb: Pill.white, alpha: 1)
            line += labelLine
        }
        line += 2 * k - labelLine / 2 + descriptionLine / 2
        for description in option.description {
            text(description, .ui(nil), size: 12 * k, x: textX, clip: clip, y: line, rgb: Pill.white, alpha: 0.5)
            line += descriptionLine
        }
    }

    /// 직접 입력: a pencil, or the pick's mark, then the typed text or the placeholder. While typed in,
    /// the text box lies over the text and ↩ 보내기 says how to send.
    private func drawCustom(_ notice: QuestionNotice, in box: (x: Double, y: Double, w: Double, h: Double),
                            multiSelect: Bool, picked on: Bool) {
        let color = Self.pick(notice), editing = notice.editing == notice.step
        slab(box, picked: on, over: hovering(box) && !editing, color: color, stroke: on || editing ? (color, 0.7) : nil)
        let mid = box.y + box.h / 2
        if on {
            mark(x: box.x + 12 * k, y: mid, multiSelect: multiSelect, picked: true, color: color)
        } else {
            pencil(x: box.x + 12 * k, y: mid)
        }
        let field = customTextBox(box)
        if editing {
            let hint = Self.sendHint, w = Double(WinText.width(hint, .ui(nil), size: 11 * k))
            text(hint, .ui(nil), size: 11 * k, x: box.x + box.w - 12 * k - w, clip: w + 2, y: mid, rgb: Pill.white, alpha: 0.35)
        } else {
            let typed = notice.customText[notice.step] ?? ""
            text(typed.isEmpty ? L("직접 입력…", "Type an answer…") : typed, .ui(.medium), size: 13 * k, x: field.x,
                 clip: box.x + box.w - 12 * k - field.x, y: mid, rgb: Pill.white, alpha: typed.isEmpty ? 0.5 : 1)
        }
    }

    /// A choice's row, the Mac's `notchPiece(slab: true)`: on black a faint white fill, on 리퀴드
    /// 글래스 a dark slab the text reads on, the pick's colour laid in when picked.
    private func slab(_ box: (x: Double, y: Double, w: Double, h: Double), picked on: Bool, over: Bool,
                      color: (Double, Double, Double), stroke: ((Double, Double, Double), Double)?) {
        let glass = glassAmount, radius = 10 * k
        if glass > 0 { roundRect(box.x, box.y, box.w, box.h, radius: radius, fill: ((0, 0, 0), 0.45 * glass), stroke: nil) }
        let fill: ((Double, Double, Double), Double) = on ? (color, glass > 0 ? 0.25 : 0.2) : (Pill.white, (over ? 0.1 : 0.06) * (1 - glass) + (over ? 0.05 : 0) * glass)
        roundRect(box.x, box.y, box.w, box.h, radius: radius, fill: fill, stroke: stroke)
    }

    /// The Mac's `CornerResizeHandle`: a white arc along the corner, its ends trimmed, brighter under
    /// the cursor.
    private func drawResizeHandle(_ notice: QuestionNotice) {
        let arc = resizeArc(notice), inset = 7.0, s = scale
        // The Mac's quad curve from the left end to the top end, bending at the inset corner.
        let a = (arc.x, arc.y + arc.h - inset), c = (arc.x + arc.w - inset, arc.y + arc.h - inset), b = (arc.x + arc.w - inset, arc.y)
        let points = (0...16).map { i -> (Double, Double) in
            let t = 0.18 + 0.64 * Double(i) / 16, u = 1 - t
            return ((u * u * a.0 + 2 * u * t * c.0 + t * t * b.0) * s, (u * u * a.1 + 2 * u * t * c.1 + t * t * b.1) * s)
        }
        let shown = opacity
        opacity = shown * (hovering(resizeHitBox(notice)) ? 1 : 0.75)
        paint(arc.x - 2, arc.y - 2, arc.w + 2, arc.h + 2, rgb: Pill.white) { px, py in
            var d = Double.greatestFiniteMagnitude
            for i in 1..<points.count { d = min(d, Pill.segment(px, py, points[i - 1], points[i], upTo: 1)) }
            return min(max(1.5 * s - d + 0.5, 0), 1)
        }
        opacity = shown
    }

    /// SF Symbols' pencil at 12 pt: a slanted body and its point.
    private func pencil(x: Double, y: Double) {
        let s = scale * k, tip = (x * scale + 1.5 * s, y * scale + 5 * s), end = (x * scale + 10.5 * s, y * scale - 4 * s)
        let shown = opacity
        opacity = shown * 0.4
        paint(x, y - 6 * k, 13 * k, 12 * k, rgb: Pill.white) { px, py in
            let d = Pill.segment(px, py, end, tip, upTo: 1)
            // Narrowing over the last fifth to the point.
            let along = min(max(((px - end.0) * (tip.0 - end.0) + (py - end.1) * (tip.1 - end.1))
                / ((tip.0 - end.0) * (tip.0 - end.0) + (tip.1 - end.1) * (tip.1 - end.1)), 0), 1)
            let half = 1.5 * s * (along > 0.8 ? (1 - along) / 0.2 : 1)
            return min(max(half - d + 0.5, 0), 1)
        }
        opacity = shown
    }

    /// SF Symbols' circle and checkmark.circle.fill, or square and checkmark.square.fill, at 12 pt.
    private func mark(x: Double, y: Double, multiSelect: Bool, picked: Bool, color: (Double, Double, Double)) {
        let s = scale * k, cx = x * scale + 6 * s, cy = y * scale, half = 5.5 * s
        let rgb = picked ? color : Pill.white
        let tick = [(cx - 2.6 * s, cy + 0.1 * s), (cx - 0.7 * s, cy + 2.1 * s), (cx + 2.8 * s, cy - 2.2 * s)]
        let shown = opacity
        if !picked { opacity = shown * 0.4 }
        paint(x - 1, y - 7 * k, 14 * k, 14 * k, rgb: rgb) { px, py in
            // Distance from the circle's or the rounded box's edge, negative inside.
            let edge: Double
            if multiSelect {
                let r = 2.5 * s, qx = abs(px - cx) - (half - r), qy = abs(py - cy) - (half - r)
                edge = (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot() + min(max(qx, qy), 0) - r
            } else {
                edge = hypot(px - cx, py - cy) - half
            }
            guard picked else { return min(max(0.6 * s - abs(edge) + 0.5, 0), 1) }
            let fill = min(max(0.5 - edge, 0), 1)
            let d = min(Pill.segment(px, py, tick[0], tick[1], upTo: 1), Pill.segment(px, py, tick[1], tick[2], upTo: 1))
            return fill * (1 - min(max(0.75 * s - d + 0.5, 0), 1))
        }
        opacity = shown
    }

    /// SF Symbols' chevron.left, 9 pt wide.
    private func chevron(x: Double, y: Double) {
        let s = scale * k, ox = x * scale, oy = y * scale
        let a = (ox + 6 * s, oy - 4 * s), b = (ox + 2 * s, oy), c = (ox + 6 * s, oy + 4 * s)
        let shown = opacity
        opacity = shown * 0.75
        paint(x, y - 6 * k, 9 * k, 12 * k, rgb: Pill.white) { px, py in
            let d = min(Pill.segment(px, py, a, b, upTo: 1), Pill.segment(px, py, b, c, upTo: 1))
            return min(max(0.8 * s - d + 0.5, 0), 1)
        }
        opacity = shown
    }
}
