import Foundation
import WinSDK

/// One 세션 줄 of the open notch.
struct SessionRow: Equatable {
    let id: String
    let agent: ClosedWingAgent
    let name: String
    /// Named short ("Opus 5.5").
    let model: String?
    /// "Terminal", "Claude app", "VS Code".
    let app: String?
    /// What it does now, or its title when quiet.
    let activity: String
    let working: Bool
    /// A question or a permission request waits on the user in it.
    var waiting = false
    /// Claude's subagents at work, oldest first: the 서브에이전트 줄 under it.
    var subagents: [ClaudeSubagent] = []
}

/// The open notch, drawn into the same body as the wings: the header (the state, how many
/// sessions, quit), the 한도 card and the sessions' card, the Mac's 에이전트 탭 cut to what
/// Windows reads yet.
/// Sizes in DIPs, the Mac's points.
extension Pill {
    /// The body's width between its top corners (the Mac's 600 pt frame less its 19 pt corners).
    static let openWidth = 562.0
    /// The Mac's open notch height, whatever it holds: what is taller scrolls under the header.
    static let openHeight = 492.0
    /// The question dropdown's height is limited to an open notch of this many sessions and no limits.
    static let maxRows = 6
    private static let pad = 16.0
    private static let headerMid = 22.0
    private static let headerBottom = 44.0
    /// A section's title sits this far under its top, its card this far.
    private static let titleMid = 14.0
    private static let cardOffset = 28.0
    private static let sectionGap = 6.0
    private static let rowHeight = 54.0
    /// The Mac's 서브에이전트 줄: four at most, then "+N개 더", with 4 under the last.
    private static let subagentLine = 26.0, moreLine = 22.0, subagentLimit = 4
    private static let limitsHeight = 95.0

    private static let cardGap = 8.0

    /// The 한도 section's cards, `count` of them, from its card top.
    private static func limitsSpan(_ count: Int) -> Double {
        Double(count) * limitsHeight + Double(max(0, count - 1)) * cardGap
    }

    /// Where the sessions' section starts: under the 한도 cards when there are any.
    private static func sessionsTop(limits: Int) -> Double {
        limits > 0 ? headerBottom + cardOffset + limitsSpan(limits) + sectionGap : headerBottom
    }

    /// The height of an open notch listing this many plain 세션 줄, its header included.
    static func contentHeight(rows: Int, limits: Int) -> Double {
        contentHeight(card: Double(rows) * rowHeight, limits: limits)
    }

    private static func contentHeight(card: Double, limits: Int) -> Double {
        guard card > 0 else { return limits > 0 ? headerBottom + cardOffset + limitsSpan(limits) + pad : headerBottom }
        return sessionsTop(limits: limits) + cardOffset + card + pad
    }

    /// A 세션 줄 with its subagent lines.
    private static func span(_ row: SessionRow) -> Double {
        let count = row.subagents.count
        guard count > 0 else { return rowHeight }
        return rowHeight + Double(min(count, subagentLimit)) * subagentLine + (count > subagentLimit ? moreLine : 0) + 4
    }

    /// Each row's top from the sessions' card top, and the card's height.
    private var sessionLayout: (tops: [Double], height: Double) {
        var tops: [Double] = [], y = 0.0
        for row in sessions {
            tops.append(y)
            y += Self.span(row)
        }
        return (tops, y)
    }

    /// The NEEDS YOU 카드 and the space under it, which push the sections down.
    private var needsSpan: Double { needs == nil ? 0 : 4 + needsHeight + Self.needsGap }

    /// How far the list under the header can scroll.
    private var maxListScroll: Double {
        max(0, needsSpan + Self.contentHeight(card: sessionLayout.height, limits: limits.count) - Self.openHeight)
    }

    /// The wheel over the open notch, three lines a notch.
    func scrollList(by lines: Int) {
        listScroll = min(max(listScroll + Double(lines) * 18, 0), maxListScroll)
    }

    private var openLeft: Double { Double(windowWidth) / 2 / scale - Self.openWidth / 2 }

    enum HeaderButton: CaseIterable { case settings, quit }

    /// The Mac's control group at the right end of the header: a capsule of 26-wide cells.
    private static let cellWidth = 26.0, cellInset = 2.0

    private var controlsBox: (x: Double, y: Double, w: Double, h: Double) {
        let w = Double(HeaderButton.allCases.count) * Self.cellWidth + 2 * Self.cellInset
        return (openLeft + Self.openWidth - Self.pad - w, Self.headerMid - 13, w, 26)
    }

    private func cellMid(_ button: HeaderButton) -> Double {
        let index = Double(HeaderButton.allCases.firstIndex(of: button) ?? 0)
        return controlsBox.x + Self.cellInset + (index + 0.5) * Self.cellWidth
    }

    /// The header button at a screen point in the open notch.
    func headerButton(at point: POINT) -> HeaderButton? {
        let x = Double(Int(point.x) - windowLeft) / scale, y = Double(Int(point.y) - windowTop) / scale
        let box = controlsBox
        guard y >= box.y, y <= box.y + box.h else { return nil }
        return HeaderButton.allCases.first { abs(x - cellMid($0)) <= Self.cellWidth / 2 }
    }

    /// The 세션 줄 at a screen point in the open notch, for a click to bring its window forward.
    func sessionHit(at point: POINT) -> String? {
        let x = Double(Int(point.x) - windowLeft) / scale, y = Double(Int(point.y) - windowTop) / scale
        guard let index = rowIndex(x: x, y: y) else { return nil }
        return sessions[index].id
    }

    /// The 세션 줄 under a point of the open notch (DIPs from the window's top), scrolled as shown.
    /// Its subagent lines are not part of it, as on the Mac.
    private func rowIndex(x: Double, y: Double) -> Int? {
        let left = openLeft + Self.pad, right = openLeft + Self.openWidth - Self.pad
        let cardTop = needsSpan + Self.sessionsTop(limits: limits.count) + Self.cardOffset
        guard x >= left, x <= right, y >= Self.headerBottom, y < Self.openHeight else { return nil }
        let listed = y + listScroll - cardTop
        let tops = sessionLayout.tops
        guard listed >= 0, let index = tops.lastIndex(where: { $0 <= listed }),
              listed < tops[index] + Self.rowHeight else { return nil }
        return index
    }

    private static let clay = (217.0, 119.0, 87.0)

    func drawOpen(alpha: Double) {
        guard alpha > 0 else { return }
        let left = openLeft + Self.pad, right = openLeft + Self.openWidth - Self.pad
        opacity = alpha

        // Header: the state chip, then each agent's icon and session count; settings and quit at the right.
        let working = sessions.contains(where: \.working)
        let state = working ? L("작업 중", "Working") : L("대기 중", "Idle")
        let stateWidth = Double(WinText.width(state, .ui(.semibold), size: 12))
        let chipWidth = 12 + 7 + 6 + stateWidth + 12
        roundRect(left, Self.headerMid - 13, chipWidth, 26, radius: 13, fill: (Pill.white, 0.05), stroke: (Pill.white, 0.22))
        dot(x: left + 12 + 3.5, y: Self.headerMid, radius: 3.5, rgb: working ? Self.clay : Pill.white, alpha: working ? 1 : 0.45)
        text(state, .ui(.semibold), size: 12, x: left + 12 + 7 + 6, clip: stateWidth + 2, y: Self.headerMid, rgb: Pill.white, alpha: 0.9)
        var iconX = left + chipWidth + 18
        for agent in [ClosedWingAgent.claude, .codex, .gemini] {
            let count = sessions.filter { $0.agent == agent }.count
            guard count > 0 else { continue }
            draw(AgentIcon.of(agent), x: iconX, y: Self.headerMid, size: 14)
            let number = "\(count)"
            let width = Double(WinText.width(number, .ui(.semibold), size: 13))
            text(number, .ui(.semibold), size: 13, x: iconX + 11, clip: width + 2, y: Self.headerMid, rgb: Pill.white, alpha: 0.9)
            iconX += 11 + width + 18
        }
        if waitingCount > 0 { drawWaiting(left: iconX - 7, alpha: alpha) }
        let controls = controlsBox
        roundRect(controls.x, controls.y, controls.w, controls.h, radius: 13, fill: (Pill.white, 0.05), stroke: (Pill.white, 0.22))
        opacity = alpha * 0.75
        draw(.gear, x: cellMid(.settings), y: Self.headerMid, size: 13.3)
        opacity = alpha
        powerGlyph(x: cellMid(.quit), y: Self.headerMid)

        // Under the header, the list as scrolled, cut at the header and the body's bottom.
        listScroll = min(listScroll, maxListScroll)
        let shift = listScroll
        clipRows = Int((Self.headerBottom * scale).rounded())..<Int((Self.openHeight * scale).rounded())
        defer { clipRows = nil }
        drawNeeds()
        let pushed = needsSpan - shift
        if !limits.isEmpty {
            text(L("한도", "Limits"), .ui(.semibold), size: 12, x: left + 6, clip: 200, y: Self.headerBottom + Self.titleMid + pushed,
                 rgb: Pill.white, alpha: 0.55)
            for (index, card) in limits.enumerated() {
                draw(card, left: left, right: right,
                     top: Self.headerBottom + Self.cardOffset + Double(index) * (Self.limitsHeight + Self.cardGap) + pushed)
            }
        }

        guard !sessions.isEmpty else { opacity = 1; return }

        // 세션: one card, a row per session.
        let sectionTop = Self.sessionsTop(limits: limits.count) + pushed, cardTop = sectionTop + Self.cardOffset
        text(L("세션", "Sessions"), .ui(.semibold), size: 12, x: left + 6, clip: 200, y: sectionTop + Self.titleMid, rgb: Pill.white, alpha: 0.55)
        let rows = sessions, layout = sessionLayout
        roundRect(left, cardTop, right - left, layout.height, radius: 14, fill: (Pill.white, 0.06), stroke: (Pill.white, 0.1))
        let under = rowIndex(x: Double(Int(cursor.x) - windowLeft) / scale, y: Double(Int(cursor.y) - windowTop) / scale)
        if let under {
            roundRect(left + 4, cardTop + layout.tops[under] + 4, right - left - 8, Self.rowHeight - 8, radius: 10,
                      fill: (Pill.white, 0.06), stroke: nil)
        }
        for (index, row) in rows.enumerated() {
            let top = cardTop + layout.tops[index]
            if index > 0 { roundRect(left + 14, top, right - left - 28, 1 / scale, radius: 0, fill: (Pill.white, 0.08), stroke: nil) }
            draw(row, left: left, right: right, top: top)
            drawSubagents(row.subagents, left: left, right: right, top: top + Self.rowHeight)
        }
        opacity = 1
    }

    /// The Mac's session row: the name strong, the model and the app small and grey beside it; under
    /// it what the session does, after a dot in the agent's colour while it works, in the waiting
    /// colour while it waits, dim when quiet.
    private func draw(_ row: SessionRow, left: Double, right: Double, top: Double) {
        draw(AgentIcon.of(row.agent), x: left + 22, y: top + Self.rowHeight / 2, size: 16)
        let textLeft = left + 44, nameMid = top + 18
        let nameWidth = min(Double(WinText.width(row.name, .ui(.semibold), size: 13)), (right - textLeft) * 0.5)
        text(row.name, .ui(.semibold), size: 13, x: textLeft, clip: nameWidth + 1, y: nameMid, rgb: Pill.white, alpha: 1)
        var x = textLeft + nameWidth + 6
        for note in [row.model, row.app].compactMap({ $0 }) where x < right - 14 {
            let w = Double(WinText.width(note, .ui(.medium), size: 10.5))
            text(note, .ui(.medium), size: 10.5, x: x, clip: min(w + 1, right - 14 - x), y: nameMid, rgb: Pill.white, alpha: 0.5)
            x += w + 6
        }
        var activityLeft = textLeft
        let waits = row.waiting
        if row.working, !waits {
            dot(x: textLeft + 2.5, y: top + 38, radius: 2.5, rgb: Pill.tone(row.agent), alpha: 1)
            activityLeft += 10
        }
        text(row.activity, .ui(nil), size: 11.5, x: activityLeft, clip: right - 14 - activityLeft, y: top + 38,
             rgb: waits ? Pill.waiting : Pill.white, alpha: waits ? 1 : row.working ? 0.86 : 0.58)
    }

    private static let orange = (255.0, 149.0, 0.0)

    /// The Mac's `SubagentRows`: per line the turn-down arrow, the Claude icon with an orange glow, "종류: 맡긴 일"
    /// in bold, and what it is doing at the right end.
    private func drawSubagents(_ subagents: [ClaudeSubagent], left: Double, right: Double, top: Double) {
        let lineLeft = left + 32, lineRight = right - 16
        for (index, subagent) in subagents.prefix(Self.subagentLimit).enumerated() {
            let mid = top + (Double(index) + 0.5) * Self.subagentLine
            turnDownArrow(x: lineLeft, y: mid)
            let iconMid = lineLeft + 9 + 7 + 5.5
            glow(x: iconMid, y: mid, rgb: Self.orange)
            draw(AgentIcon.of(.claude), x: iconMid, y: mid, size: 11)
            let nameLeft = iconMid + 5.5 + 7
            let name = Self.title(of: subagent)
            let nameWidth = min(Double(WinText.width(name, .ui(.semibold), size: 12)), lineRight - nameLeft)
            text(name, .ui(.semibold), size: 12, x: nameLeft, clip: nameWidth + 1, y: mid, rgb: Pill.white, alpha: 0.95)
            let detailLeft = nameLeft + nameWidth + 8
            guard lineRight - detailLeft > 20 else { continue }
            let detail = Self.activity(of: subagent)
            let detailWidth = min(Double(WinText.width(detail, .ui(nil), size: 11.5)), lineRight - detailLeft)
            text(detail, .ui(nil), size: 11.5, x: lineRight - detailWidth, clip: detailWidth + 1, y: mid, rgb: Pill.white, alpha: 0.55)
        }
        if subagents.count > Self.subagentLimit {
            let more = subagents.count - Self.subagentLimit
            text(L("+\(more)개 더", "+\(more) more"), .ui(nil), size: 11, x: left + 58, clip: 200,
                 y: top + Double(Self.subagentLimit) * Self.subagentLine + Self.moreLine / 2, rgb: Pill.white, alpha: 0.5)
        }
    }

    /// "종류: 맡긴 일", or whichever of the two it has.
    private static func title(of subagent: ClaudeSubagent) -> String {
        if subagent.description.isEmpty || subagent.agentType.isEmpty {
            return subagent.description.isEmpty ? subagent.agentType : subagent.description
        }
        return "\(subagent.agentType): \(subagent.description)"
    }

    /// The tool's name, then what it works on.
    private static func activity(of subagent: ClaudeSubagent) -> String {
        guard let tool = subagent.tool else { return L("생각 중", "Thinking") }
        return (tool.description ?? tool.argument).map { "\(tool.displayName) · \($0)" } ?? tool.displayName
    }

    /// The Mac's `arrow.turn.down.right` at 9 pt: down, then right into a head.
    private func turnDownArrow(x: Double, y: Double) {
        let s = scale, half = 0.65 * s
        let strokes = [((x + 1, y - 4), (x + 1, y + 1.5)), ((x + 1, y + 1.5), (x + 8, y + 1.5)),
                       ((x + 8, y + 1.5), (x + 5.5, y - 1)), ((x + 8, y + 1.5), (x + 5.5, y + 4))]
            .map { a, b in ((a.0 * s, a.1 * s), (b.0 * s, b.1 * s)) }
        paint(x - 1, y - 6, 11, 12, rgb: Pill.white) { px, py in
            var d = Double.infinity
            for (a, b) in strokes {
                let dx = b.0 - a.0, dy = b.1 - a.1
                let t = min(max(((px - a.0) * dx + (py - a.1) * dy) / (dx * dx + dy * dy), 0), 1)
                let ex = px - a.0 - t * dx, ey = py - a.1 - t * dy
                d = min(d, (ex * ex + ey * ey).squareRoot())
            }
            return min(max(half - d + 0.5, 0), 1) * 0.32
        }
    }

    /// The Mac's shadow of radius 3 under an icon: a soft light around its middle.
    private func glow(x: Double, y: Double, rgb: (Double, Double, Double)) {
        let s = scale, sigma = 2.5 * s, core = 3 * s, cx = x * s, cy = y * s
        paint(x - 13, y - 13, 26, 26, rgb: rgb) { px, py in
            let d = max(0, ((px - cx) * (px - cx) + (py - cy) * (py - cy)).squareRoot() - core)
            return 0.3 * exp(-d * d / (2 * sigma * sigma))
        }
    }

    private static let red = (255.0, 69.0, 58.0)

    /// The Mac's red 응답 대기 capsule: a speech bubble and "응답 대기 N", breathing.
    private func drawWaiting(left: Double, alpha: Double) {
        let label = L("응답 대기 \(waitingCount)", "\(waitingCount) waiting")
        let labelWidth = Double(WinText.width(label, .ui(.semibold), size: 13))
        let wave = 0.5 + 0.5 * cos(2 * .pi * Date().timeIntervalSinceReferenceDate / 2.4)
        opacity = alpha * (Motion.still ? 1 : 0.45 + 0.55 * wave)
        roundRect(left, Self.headerMid - 13, 10 + 15 + 6 + labelWidth + 10, 26, radius: 13, fill: (Self.red, 0.85), stroke: nil)
        speechBubble(x: left + 10, y: Self.headerMid)
        text(label, .ui(.semibold), size: 13, x: left + 10 + 15 + 6, clip: labelWidth + 2, y: Self.headerMid, rgb: Pill.white, alpha: 1)
        opacity = alpha
    }

    /// The Mac's `bubble.left.fill` at 11 pt: a rounded box with its tail at the bottom left.
    private func speechBubble(x: Double, y: Double) {
        roundRect(x + 1, y - 5.5, 13, 9.5, radius: 4.5, fill: (Pill.white, 1), stroke: nil)
        let s = scale
        paint(x, y + 2, 6, 5, rgb: Pill.white) { px, py in
            let u = px / s - x, v = py / s - (y + 2)
            return u >= 1.5 && v >= 0 && v <= 4.5 && u <= 5.5 - v * 0.6 ? 1 : 0
        }
    }

    // MARK: Shapes

    /// Every pixel of a box (DIPs) inside the body, with its centre in pixels.
    func paint(_ x: Double, _ y: Double, _ w: Double, _ h: Double, rgb: (Double, Double, Double),
                       coverage: (Double, Double) -> Double) {
        let (bodyLeft, bodyRight) = bodyEdges()
        let x0 = max(bodyLeft, Int((x * scale).rounded(.down)) - 1), x1 = min(bodyRight, Int(((x + w) * scale).rounded(.up)) + 1)
        let y0 = max(0, Int((y * scale).rounded(.down)) - 1), y1 = min(bodyBottom, Int(((y + h) * scale).rounded(.up)) + 1)
        guard x0 < x1, y0 < y1 else { return }
        for yy in y0..<y1 {
            for xx in x0..<x1 {
                let c = coverage(Double(xx) + 0.5, Double(yy) + 0.5) * opacity
                if c > 0 { lay(xx, yy, rgb: rgb, coverage: min(c, 1)) }
            }
        }
    }

    /// A rounded box, filled and/or outlined with a one-pixel line.
    func roundRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, radius: Double,
                           fill: ((Double, Double, Double), Double)?, stroke: ((Double, Double, Double), Double)?) {
        let s = scale, r = min(radius, w / 2, h / 2) * s
        let cx = (x + w / 2) * s, cy = (y + h / 2) * s, hw = w * s / 2, hh = h * s / 2
        func distance(_ px: Double, _ py: Double) -> Double {
            let qx = abs(px - cx) - (hw - r), qy = abs(py - cy) - (hh - r)
            return (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot() + min(max(qx, qy), 0) - r
        }
        if let (rgb, alpha) = fill {
            paint(x, y, w, h, rgb: rgb) { px, py in min(max(0.5 - distance(px, py), 0), 1) * alpha }
        }
        if let (rgb, alpha) = stroke {
            paint(x, y, w, h, rgb: rgb) { px, py in min(max(1 - abs(distance(px, py) + 0.5), 0), 1) * alpha }
        }
    }

    /// The power symbol: a ring open at the top and a stroke down into it.
    private func powerGlyph(x: Double, y: Double) {
        let s = scale, cx = x * s, cy = (y + 0.5) * s, r = 5.5 * s, half = 0.75 * s
        paint(x - 8, y - 8, 16, 16, rgb: Pill.white) { px, py in
            let dx = px - cx, dy = py - cy
            let angle = atan2(dx, -dy)
            let ring = abs(angle) > 0.75 ? min(max(half - abs((dx * dx + dy * dy).squareRoot() - r) + 0.5, 0), 1) : 0
            let along = min(max(-dy, 1.5 * s), r + 1.5 * s)
            let d = (dx * dx + (dy + along) * (dy + along)).squareRoot()
            let bar = min(max(half - d + 0.5, 0), 1)
            return max(ring, bar) * 0.5
        }
    }
}
