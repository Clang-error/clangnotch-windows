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

    /// The height of everything the open notch lists, its header included.
    static func contentHeight(rows: Int, limits: Int) -> Double {
        guard rows > 0 else { return limits > 0 ? headerBottom + cardOffset + limitsSpan(limits) + pad : headerBottom }
        return sessionsTop(limits: limits) + cardOffset + Double(rows) * rowHeight + pad
    }

    /// How far the list under the header can scroll.
    private var maxListScroll: Double {
        max(0, Self.contentHeight(rows: sessions.count, limits: limits.count) - Self.openHeight)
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
    private func rowIndex(x: Double, y: Double) -> Int? {
        let left = openLeft + Self.pad, right = openLeft + Self.openWidth - Self.pad
        let cardTop = Self.sessionsTop(limits: limits.count) + Self.cardOffset
        guard x >= left, x <= right, y >= Self.headerBottom, y < Self.openHeight else { return nil }
        let listed = y + listScroll
        guard listed >= cardTop else { return nil }
        let index = Int((listed - cardTop) / Self.rowHeight)
        return index < sessions.count ? index : nil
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
        if !limits.isEmpty {
            text(L("한도", "Limits"), .ui(.semibold), size: 12, x: left + 6, clip: 200, y: Self.headerBottom + Self.titleMid - shift,
                 rgb: Pill.white, alpha: 0.55)
            for (index, card) in limits.enumerated() {
                draw(card, left: left, right: right,
                     top: Self.headerBottom + Self.cardOffset + Double(index) * (Self.limitsHeight + Self.cardGap) - shift)
            }
        }

        guard !sessions.isEmpty else { opacity = 1; return }

        // 세션: one card, a row per session.
        let sectionTop = Self.sessionsTop(limits: limits.count) - shift, cardTop = sectionTop + Self.cardOffset
        text(L("세션", "Sessions"), .ui(.semibold), size: 12, x: left + 6, clip: 200, y: sectionTop + Self.titleMid, rgb: Pill.white, alpha: 0.55)
        let rows = sessions
        let cardHeight = Double(rows.count) * Self.rowHeight
        roundRect(left, cardTop, right - left, cardHeight, radius: 14, fill: (Pill.white, 0.06), stroke: (Pill.white, 0.1))
        let under = rowIndex(x: Double(Int(cursor.x) - windowLeft) / scale, y: Double(Int(cursor.y) - windowTop) / scale)
        if let under {
            roundRect(left + 4, cardTop + Double(under) * Self.rowHeight + 4, right - left - 8, Self.rowHeight - 8, radius: 10,
                      fill: (Pill.white, 0.06), stroke: nil)
        }
        for (index, row) in rows.enumerated() {
            let top = cardTop + Double(index) * Self.rowHeight
            if index > 0 { roundRect(left + 14, top, right - left - 28, 1 / scale, radius: 0, fill: (Pill.white, 0.08), stroke: nil) }
            draw(row, left: left, right: right, top: top)
        }
        opacity = 1
    }

    private func draw(_ row: SessionRow, left: Double, right: Double, top: Double) {
        draw(AgentIcon.of(row.agent), x: left + 22, y: top + Self.rowHeight / 2, size: 16)
        let ink = row.agent == .claude ? Self.clay : Pill.tone(row.agent)
        let textLeft = left + 44, nameMid = top + 18
        let nameWidth = min(Double(WinText.width(row.name, .ui(.semibold), size: 13)), (right - textLeft) * 0.5)
        text(row.name, .ui(.semibold), size: 13, x: textLeft, clip: nameWidth + 1, y: nameMid, rgb: Pill.white, alpha: 0.95)
        var x = textLeft + nameWidth + 8
        if let model = row.model {
            x += chip(model, x: x, y: nameMid, rgb: ink, filled: true) + 6
        }
        if let app = row.app {
            _ = chip(app, x: x, y: nameMid, rgb: Pill.white, filled: false)
        }
        text(row.activity, .ui(nil), size: 12, x: textLeft, clip: right - 14 - textLeft, y: top + 38,
             rgb: row.working ? ink : Pill.white, alpha: row.working ? 0.95 : 0.55)
    }

    /// A small capsule with a word in it; returns its width.
    private func chip(_ label: String, x: Double, y: Double, rgb: (Double, Double, Double), filled: Bool) -> Double {
        let w = Double(WinText.width(label, .ui(.medium), size: 11)) + 14
        roundRect(x, y - 9, w, 18, radius: 5, fill: filled ? (rgb, 0.16) : nil, stroke: filled ? nil : (Pill.white, 0.25))
        text(label, .ui(.medium), size: 11, x: x + 7, clip: w - 7, y: y, rgb: rgb, alpha: filled ? 1 : 0.75)
        return w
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
