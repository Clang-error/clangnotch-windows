import Foundation

/// The Mac's 한도 card in its bar mode with both windows (`OverviewLimitsCard.barRows`): the
/// agent's name, then a cell per window: its name, ⏱ the time to its reset and the percent, the
/// bar with 사용량 추정's projection hatched on, and the pace word with where it lands.
extension Pill {
    private static let green = (48.0, 209.0, 88.0)
    private static let yellow = (255.0, 214.0, 10.0)
    private static let red = (255.0, 69.0, 58.0)
    private static let orange = (255.0, 159.0, 10.0)
    private static let staleDim = 0.45

    private static func color(_ tier: UsagePaceRules.Tier?) -> (Double, Double, Double) {
        switch tier {
        case .easy, nil: return green
        case .brisk: return yellow
        case .fast: return red
        }
    }

    func draw(_ limits: AgentLimits, left: Double, right: Double, top: Double) {
        roundRect(left, top, right - left, 95, radius: 14, fill: (Pill.white, 0.06), stroke: (Pill.white, 0.1))
        let inner = left + 12, nameMid = top + 13 + 8
        draw(AgentIcon.of(limits.agent), x: inner + 7.5, y: nameMid, size: 15)
        let name = limits.agent == .claude ? "Claude" : limits.agent == .codex ? "Codex" : "Gemini"
        let nameWidth = Double(WinText.width(name, .ui(.semibold), size: 13))
        text(name, .ui(.semibold), size: 13, x: inner + 21, clip: nameWidth + 2, y: nameMid, rgb: Pill.white, alpha: 1)
        if limits.stale { stalePill(x: inner + 21 + nameWidth + 8, y: nameMid) }

        let cellTop = top + 37, gap = 18.0
        let width = (right - 12 - inner - gap) / 2
        let base = opacity
        opacity = base * (limits.stale ? Self.staleDim : 1)
        if let five = limits.five { draw(five, x: inner, width: width, top: cellTop, now: Date()) }
        if let week = limits.week { draw(week, x: inner + width + gap, width: width, top: cellTop, now: Date()) }
        opacity = base
    }

    private func draw(_ cell: LimitCell, x: Double, width: Double, top: Double, now: Date) {
        let tier = cell.blocked ? nil : cell.forecast?.tier
        let alarm = cell.blocked || cell.percent >= 100 || tier == .fast
        let barColor = cell.blocked || cell.percent >= 100 ? Self.red : Self.color(tier)
        let lineMid = top + 8

        // 5시간 ⏱ 2시간 4분 ……… 42%
        let periodWidth = Double(WinText.width(cell.period, .ui(.medium), size: 11.5))
        text(cell.period, .ui(.medium), size: 11.5, x: x, clip: periodWidth + 2, y: lineMid, rgb: Pill.white, alpha: 0.74)
        let number = "\(Int(cell.percent.rounded()))"
        let numberWidth = Double(WinText.width(number, .ui(.semibold), size: 14))
        let signWidth = Double(WinText.width("%", .ui(.semibold), size: 11))
        let percentLeft = x + width - numberWidth - signWidth
        let ink = alarm ? Self.red : Pill.white
        text(number, .ui(.semibold), size: 14, x: percentLeft, clip: numberWidth + 2, y: lineMid, rgb: ink, alpha: 1)
        text("%", .ui(.semibold), size: 11, x: percentLeft + numberWidth, clip: signWidth + 2, y: lineMid + 0.5, rgb: ink, alpha: 0.7)
        if let reset = cell.resetsAt {
            let clockX = x + periodWidth + 6 + 4.5
            clockGlyph(x: clockX, y: lineMid, alpha: cell.blocked ? 0.95 : 0.46)
            let left = UsagePaceRules.duration(max(0, reset.timeIntervalSince(now)))
            text(left, .ui(cell.blocked ? .semibold : nil), size: 10.5, x: clockX + 4.5 + 2, clip: percentLeft - 6 - (clockX + 6.5),
                 y: lineMid, rgb: Pill.white, alpha: cell.blocked ? 0.95 : 0.45)
        }

        bar(x: x, y: top + 22, width: width, fraction: cell.percent / 100, color: barColor,
            projected: cell.blocked ? nil : cell.projected)

        // 여유, 리셋 시 약 61%
        let paceMid = top + 39
        if cell.blocked {
            text(L("한도 도달", "Limit reached"), .ui(.semibold), size: 10.5, x: x, clip: width, y: paceMid, rgb: Self.red, alpha: 0.9)
        } else if let forecast = cell.forecast, let tier {
            let word = tier.label
            let wordWidth = Double(WinText.width(word, .ui(.semibold), size: 10.5))
            text(word, .ui(.semibold), size: 10.5, x: x, clip: min(width, wordWidth + 2), y: paceMid, rgb: Self.color(tier), alpha: 1)
            let warns: Bool
            if case .limitIn = forecast { warns = true } else { warns = false }
            text(", " + forecast.detail, .ui(nil), size: 10.5, x: x + wordWidth, clip: max(0, width - wordWidth), y: paceMid,
                 rgb: warns ? Self.red : Pill.white, alpha: warns ? 0.8 : 0.62)
        }
    }

    /// A 5 pt capsule: the track, the projection hatched from its start to where usage lands,
    /// and the used part over it (none while the label reads 0%).
    private func bar(x: Double, y: Double, width: Double, fraction: Double, color: (Double, Double, Double), projected: Double?) {
        let height = 5.0
        roundRect(x, y, width, height, radius: height / 2, fill: (Pill.white, 0.1), stroke: nil)
        let used = width * min(max(fraction, 0), 1)
        if let projected {
            let ahead = width * min(max(projected, 0), 1)
            if ahead > used + 2 { hatch(x: x, y: y, width: ahead, height: height, color: color) }
        }
        if fraction * 100 >= 0.5 {
            roundRect(x, y, max(height, used), height, radius: height / 2, fill: (color, 1), stroke: nil)
        }
    }

    /// Lines up to the right every 3.5 pt, 1.2 pt thick, at 0.75, inside a capsule.
    private func hatch(x: Double, y: Double, width: Double, height: Double, color: (Double, Double, Double)) {
        let s = scale, r = height / 2 * s
        let cx = (x + width / 2) * s, cy = (y + height / 2) * s, hw = width / 2 * s
        paint(x, y, width, height, rgb: color) { px, py in
            let qx = abs(px - cx) - (hw - r), qy = abs(py - cy)
            let edge = (max(qx, 0) * max(qx, 0) + qy * qy).squareRoot() - r
            let inside = min(max(0.5 - edge, 0), 1)
            let along = ((px + py) / s).truncatingRemainder(dividingBy: 3.5)
            let d = min(along, 3.5 - along) / 2.0.squareRoot()
            return inside * min(max((0.6 - d) * s + 0.5, 0), 1) * 0.75
        }
    }

    /// SF Symbols' "clock", 9 pt: a ring with the hands at twelve and three.
    private func clockGlyph(x: Double, y: Double, alpha: Double) {
        let s = scale, cx = x * s, cy = y * s, r = 3.9 * s, half = 0.5 * s
        paint(x - 5, y - 5, 10, 10, rgb: Pill.white) { px, py in
            let ring = min(max(half - abs(((px - cx) * (px - cx) + (py - cy) * (py - cy)).squareRoot() - r) + 0.5, 0), 1)
            let up = Pill.segment(px, py, (cx, cy), (cx, cy - 2.4 * s), upTo: 1)
            let side = Pill.segment(px, py, (cx, cy), (cx + 1.8 * s, cy), upTo: 1)
            let hands = min(max(half - min(up, side) + 0.5, 0), 1)
            return max(ring, hands) * alpha
        }
    }

    /// 갱신 실패: an orange warning and the words on a faint orange capsule.
    private func stalePill(x: Double, y: Double) {
        let label = L("갱신 실패", "Update failed")
        let w = 7 + 11 + 3 + Double(WinText.width(label, .ui(.semibold), size: 10)) + 7
        roundRect(x, y - 8, w, 16, radius: 8, fill: (Self.orange, 0.16), stroke: nil)
        warningGlyph(x: x + 7, y: y, rgb: Self.orange)
        text(label, .ui(.semibold), size: 10, x: x + 7 + 11 + 3, clip: w, y: y, rgb: Self.orange, alpha: 1)
    }
}
