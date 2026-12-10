import Foundation
import WinSDK

/// The Mac's `PermissionDropdownView` and `PermissionPeekHeader`: the first row beside the notch
/// (권한, the place in the queue, a risk warning, ✕ = leave it to Claude's prompt), then the tool
/// and the folder, the risks, what it will do, and 터미널에서 / 거부 / 허용 with the time left.
/// Text that isn't shown whole can't be allowed here: the notch can't scroll it yet.
extension Pill {
    private static let claude = (230.0, 102.0, 25.0)
    static let warning = (255.0, 107.0, 92.0)
    private static let bodyTop = 32.0 + 6
    private static let toolRow = 18.0
    private static let riskRow = 22.0
    private static let detailLine = 16.0
    private static let noteLine = 15.0
    private static let rowGap = 8.0
    private static let permissionButton = 32.0

    private struct PermissionLayout {
        var lines: [String]
        var note: String?
        var riskTop = 0.0
        var boxTop = 0.0
        var boxHeight = 0.0
        var buttonsTop = 0.0
        var height = 0.0
    }

    private func blocked(_ notice: PermissionNotice) -> Bool { !notice.risks.isEmpty && !settings[.allowFlagged] }
    private func canAllow(_ notice: PermissionNotice) -> Bool { !blocked(notice) && (notice.text.isWhole || settings[.allowUnread]) }

    private func lockReason(_ notice: PermissionNotice) -> String {
        if blocked(notice) || !notice.text.isWhole { return L("터미널에서 확인", "Check in terminal") }
        return ""
    }

    private func layout(_ notice: PermissionNotice) -> PermissionLayout {
        let lines: [String]
        if let kept = permissionLines, kept.id == notice.id, kept.scale == scale {
            lines = kept.lines
        } else {
            let width = peekRight - peekLeft - 22
            if notice.text.isWhole {
                lines = notice.text.lines.flatMap { line in
                    line.isEmpty ? [" "] : WinText.wrap(line, .mono, size: 11.5, width: width, lines: 6)
                }
            } else {
                lines = notice.text.preview.map { $0.isEmpty ? " " : $0 }
            }
            permissionLines = (notice.id, scale, lines)
        }
        var layout = PermissionLayout(lines: lines)
        if !notice.text.isWhole {
            layout.note = notice.text.isTooLong
                ? L("… 노치 허용 길이 초과, 터미널에서 확인", "… Too long to allow here (security), check in the terminal")
                : L("… \(notice.text.lines.count > 1 ? "\(notice.text.lines.count)줄" : "\(notice.text.full.count)자"), 터미널에서 확인",
                    "… \(notice.text.lines.count > 1 ? "\(notice.text.lines.count) lines" : "\(notice.text.full.count) chars"), check in the terminal")
        }
        var y = Self.bodyTop + Self.toolRow + Self.rowGap
        if !notice.risks.isEmpty {
            layout.riskTop = y
            y += Double(notice.risks.count) * Self.riskRow + Double(notice.risks.count - 1) * 4 + Self.rowGap
        }
        if !notice.text.full.isEmpty {
            layout.boxTop = y
            layout.boxHeight = 16 + Double(lines.count) * Self.detailLine + (layout.note == nil ? 0 : 2 + Self.noteLine)
            y += layout.boxHeight + Self.rowGap
        }
        layout.buttonsTop = y
        layout.height = y + Self.permissionButton + 12
        return layout
    }

    func permissionHeight(_ notice: PermissionNotice) -> Double { layout(notice).height }

    /// 터미널에서, 거부 and 허용 side by side; 허용 at least 160 wide.
    private func buttonBoxes(_ notice: PermissionNotice) -> [(x: Double, y: Double, w: Double, h: Double)] {
        let top = layout(notice).buttonsTop, width = peekRight - peekLeft - 12
        let allow = max(160, width / 3), other = (width - allow) / 2
        return [(peekLeft, top, other, Self.permissionButton),
                (peekLeft + other + 6, top, other, Self.permissionButton),
                (peekLeft + other * 2 + 12, top, allow, Self.permissionButton)]
    }

    func permissionHit(_ notice: PermissionNotice, x: Double, y: Double) -> DropdownHit? {
        if Self.inside(closeBox, x, y) { return .close }
        let boxes = buttonBoxes(notice)
        if Self.inside(boxes[0], x, y) { return .terminal }
        if Self.inside(boxes[1], x, y) { return .deny }
        if Self.inside(boxes[2], x, y), canAllow(notice) { return .allow }
        return nil
    }

    func drawPermission(_ notice: PermissionNotice, alpha: Double, now: Date) {
        let age = now.timeIntervalSince(peekShownAt)
        let layout = layout(notice)
        let width = peekRight - peekLeft

        // The first row: Claude, 권한 and the place in the queue; the warning and ✕ on the right.
        popIn(age: age, alpha: alpha, box: (peekLeft - 4, 0, width + 8, 32)) { drawPermissionHeader(notice) }

        // The tool and its folder.
        popIn(age: age, alpha: alpha, box: (peekLeft - 2, Self.bodyTop - 2, width + 4, Self.toolRow + 4)) {
            let toolMid = Self.bodyTop + Self.toolRow / 2
            let toolWidth = min(Double(WinText.width(notice.toolName, .ui(.semibold), size: 13.5)), width)
            text(notice.toolName, .ui(.semibold), size: 13.5, x: peekLeft, clip: toolWidth + 1, y: toolMid, rgb: Pill.white, alpha: 1)
            let folderX = peekLeft + toolWidth + 6
            if folderX < peekRight {
                text(notice.folder, .ui(nil), size: 12, x: folderX, clip: peekRight - folderX, y: toolMid, rgb: Pill.white, alpha: 0.5)
            }
        }

        // The risks, a capsule each: they come with the dropdown, as the Mac's banner does.
        opacity = alpha
        var y = layout.riskTop
        for risk in notice.risks {
            let w = min(Double(WinText.width(risk.reason, .ui(.semibold), size: 11.5)) + 18 + 14, width)
            roundRect(peekLeft, y, w, Self.riskRow, radius: Self.riskRow / 2, fill: (Self.warning, 0.16), stroke: nil)
            warningGlyph(x: peekLeft + 9, y: y + Self.riskRow / 2)
            text(risk.reason, .ui(.semibold), size: 11.5, x: peekLeft + 9 + 14, clip: w - 23, y: y + Self.riskRow / 2,
                 rgb: Self.warning, alpha: 1)
            y += Self.riskRow + 4
        }

        // What it will do.
        if layout.boxHeight > 0 {
            popIn(age: age, delay: 0.035, alpha: alpha, box: (peekLeft - 2, layout.boxTop - 2, width + 4, layout.boxHeight + 4)) {
                roundRect(peekLeft, layout.boxTop, width, layout.boxHeight, radius: 10, fill: (Pill.white, 0.07), stroke: nil)
                var line = layout.boxTop + 8 + Self.detailLine / 2
                for text in layout.lines {
                    self.text(text, .mono, size: 11.5, x: peekLeft + 11, clip: width - 22, y: line, rgb: Pill.white, alpha: 0.9)
                    line += Self.detailLine
                }
                if let note = layout.note {
                    text(note, .ui(.semibold), size: 10, x: peekLeft + 11, clip: width - 22, y: line - Self.detailLine / 2 + 2 + Self.noteLine / 2,
                         rgb: Pill.white, alpha: 0.5)
                }
            }
        }

        // 터미널에서, 거부, 허용.
        let boxes = buttonBoxes(notice)
        let row = (boxes[0].x - 4, boxes[0].y - 4, boxes[2].x + boxes[2].w - boxes[0].x + 8, boxes[0].h + 8)
        popIn(age: age, delay: 0.07, alpha: alpha, box: row) { drawPermissionButtons(notice, boxes: boxes, now: now) }
        opacity = 1
    }

    private func drawPermissionHeader(_ notice: PermissionNotice) {
        draw(AgentIcon.claude, x: peekLeft + 6.5, y: 16, size: 13)
        let title = L("권한", "Permission")
        let titleWidth = Double(WinText.width(title, .ui(.semibold), size: 12))
        text(title, .ui(.semibold), size: 12, x: peekLeft + 19, clip: titleWidth + 2, y: 16, rgb: Self.claude, alpha: 1)
        if permissionCount > 1 {
            text("1/\(permissionCount)", .ui(.medium), size: 11, x: peekLeft + 19 + titleWidth + 6, clip: 40, y: 16,
                 rgb: Pill.white, alpha: 0.5)
        }
        let close = closeBox
        roundRect(close.x, close.y, close.w, close.h, radius: 11, fill: (Pill.white, hovering(close) ? 0.14 : 0.08), stroke: nil)
        cross(x: close.x + 11, y: 16)
        if !notice.risks.isEmpty {
            let label = L("위험한 명령", "Risky")
            let w = Double(WinText.width(label, .ui(.semibold), size: 12))
            let x = close.x - 6 - w
            text(label, .ui(.semibold), size: 12, x: x, clip: w + 2, y: 16, rgb: Self.warning, alpha: 1)
            warningGlyph(x: x - 4 - 11, y: 16)
        }
    }

    private func drawPermissionButtons(_ notice: PermissionNotice, boxes: [(x: Double, y: Double, w: Double, h: Double)], now: Date) {
        let terminal = boxes[0], deny = boxes[1], allow = boxes[2]
        roundRect(terminal.x, terminal.y, terminal.w, terminal.h, radius: 10,
                  fill: hovering(terminal) ? (Pill.white, 0.06) : nil, stroke: (Pill.white, 0.22))
        label(L("터미널에서", "In terminal"), in: terminal, alpha: 0.75, glyph: true)
        roundRect(deny.x, deny.y, deny.w, deny.h, radius: 10, fill: (Pill.white, hovering(deny) ? 0.18 : 0.12), stroke: nil)
        label(L("거부", "Deny"), in: deny, alpha: 1, glyph: false)
        if canAllow(notice) {
            let left = max(0, Self.waitLimitLeft(notice, now: now))
            roundRect(allow.x, allow.y, allow.w, allow.h, radius: 10, fill: (Self.accent, 0.35), stroke: nil)
            // The time left as a bar that runs out from the right.
            let shown = opacity
            paint(allow.x, allow.y, allow.w, allow.h, rgb: Self.accent) { [scale] px, py in
                let edge = (allow.x + allow.w * left / PermissionQueue.waitLimit) * scale
                guard px <= edge else { return 0 }
                let s = scale, r = 10 * s, cx = (allow.x + allow.w / 2) * s, cy = (allow.y + allow.h / 2) * s
                let qx = abs(px - cx) - (allow.w * s / 2 - r), qy = abs(py - cy) - (allow.h * s / 2 - r)
                let d = (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot() + min(max(qx, qy), 0) - r
                return min(max(0.5 - d, 0), 1) * min(1, edge - px + 0.5)
            }
            opacity = shown
            let seconds = Int(left.rounded(.up))
            label(L("허용 (\(seconds)초)", "Allow (\(seconds)s)"), in: allow, alpha: 1, glyph: false)
        } else {
            roundRect(allow.x, allow.y, allow.w, allow.h, radius: 10, fill: (Pill.white, 0.07), stroke: nil)
            label(lockReason(notice), in: allow, alpha: 0.4, glyph: false)
        }
    }

    private static func waitLimitLeft(_ notice: PermissionNotice, now: Date) -> Double {
        PermissionQueue.waitLimit - now.timeIntervalSince(notice.receivedAt)
    }

    /// A button's words, centred, with the terminal glyph before them when asked.
    private func label(_ title: String, in box: (x: Double, y: Double, w: Double, h: Double), alpha: Double, glyph: Bool) {
        let width = Double(WinText.width(title, .ui(.semibold), size: 12.5))
        let total = width + (glyph ? 13 + 5 : 0)
        var x = box.x + (box.w - total) / 2
        let mid = box.y + box.h / 2
        if glyph {
            let shown = opacity
            opacity = shown * alpha
            terminalGlyph(x: x, y: mid)
            opacity = shown
            x += 13 + 5
        }
        text(title, .ui(.semibold), size: 12.5, x: x, clip: width + 2, y: mid, rgb: Pill.white, alpha: alpha)
    }

    /// SF Symbols' "exclamationmark.triangle.fill", 11 pt: a warm triangle with the mark cut out.
    func warningGlyph(x: Double, y: Double, rgb: (Double, Double, Double) = Pill.warning) {
        let s = scale
        let top = ((x + 5.5) * s, (y - 5) * s), left = (x * s, (y + 4.5) * s), right = ((x + 11) * s, (y + 4.5) * s)
        paint(x - 1, y - 6, 13, 12, rgb: rgb) { px, py in
            func side(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
                let ex = b.0 - a.0, ey = b.1 - a.1, length = (ex * ex + ey * ey).squareRoot()
                return ((px - a.0) * ey - (py - a.1) * ex) / length
            }
            let inside = min(-side(top, right), -side(right, left), -side(left, top))
            var c = min(max(inside + 0.5, 0), 1)
            // The mark: a short bar and a dot.
            let mx = (x + 5.5) * s
            let bar = Pill.segment(px, py, (mx, (y - 1.8) * s), (mx, (y + 1) * s), upTo: 1)
            let dot = ((px - mx) * (px - mx) + (py - (y + 2.8) * s) * (py - (y + 2.8) * s)).squareRoot()
            let mark = max(min(max(0.75 * s - bar + 0.5, 0), 1), min(max(0.8 * s - dot + 0.5, 0), 1))
            c *= 1 - mark
            return c
        }
    }
}
