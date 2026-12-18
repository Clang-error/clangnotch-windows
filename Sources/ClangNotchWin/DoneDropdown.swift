import Foundation
import WinSDK

/// A finished session's 완료 드롭다운, the Mac's `DoneDropdownView`.
struct DoneNotice {
    let turn: CompletedTurn
    let agent: ClosedWingAgent
    let label: SessionLabel
    /// The session's window, where the button goes; nil when none was found, and the button
    /// only folds the dropdown.
    let window: HWND?
    let buttonTitle: String
    let at: Date
}

/// Drawn into the body as the open notch is, at the Mac's sizes: 520 pt wide (482 between the top
/// corners), content 35 pt in from the frame. The first row sits beside the notch (`DonePeekHeader`),
/// then the check, the session's name over Claude's last words, and the way to the session with
/// 확인 beside it (only 확인 when no window was found).
extension Pill {
    static let peekWidth = 482.0
    static let peekFrame = 520.0
    static let peekInset = 35.0
    private static let peekTop = 32.0 + 14
    private static let checkSize = 34.0
    private static let nameLine = 16.0
    private static let headlineLine = 14.0
    private static let buttonHeight = 32.0
    /// The tallest a dropdown gets (the 권한 드롭다운's, at its most).
    static let peekMaxHeight = 330.0

    /// The content's edges, in DIPs from the window's left.
    var peekLeft: Double { Double(windowWidth) / 2 / scale - Self.peekFrame / 2 + Self.peekInset }
    var peekRight: Double { Double(windowWidth) / 2 / scale + Self.peekFrame / 2 - Self.peekInset }
    private var textLeft: Double { peekLeft + Self.checkSize + 12 }

    private func headline(_ notice: DoneNotice) -> [String] {
        if let kept = peekLines, kept.id == notice.turn.id, kept.scale == scale { return kept.lines }
        let text = notice.turn.headline ?? L("작업 완료", "Finished")
        let lines = WinText.wrap(text, .ui(nil), size: 11.5, width: peekRight - textLeft, lines: 2)
        peekLines = (notice.turn.id, scale, lines)
        return lines
    }

    private func rowHeight(_ notice: DoneNotice) -> Double {
        max(Self.checkSize, Self.nameLine + 3 + Double(headline(notice).count) * Self.headlineLine)
    }

    func peekHeight(_ notice: DoneNotice) -> Double {
        Self.peekTop + rowHeight(notice) + 18 + Self.buttonHeight + 12
    }

    var closeBox: (x: Double, y: Double, w: Double, h: Double) { (peekRight - 22, 16 - 11, 22, 22) }

    private func buttonBox(_ notice: DoneNotice) -> (x: Double, y: Double, w: Double, h: Double) {
        let ok = okBox(notice)
        return (peekLeft, Self.peekTop + rowHeight(notice) + 18, (ok.map { $0.x - 8 } ?? peekRight) - peekLeft, Self.buttonHeight)
    }

    /// 확인 beside the way to the session, at least 96 wide: it folds the dropdown and opens nothing.
    private func okBox(_ notice: DoneNotice) -> (x: Double, y: Double, w: Double, h: Double)? {
        guard notice.window != nil else { return nil }
        let w = max(96, Double(WinText.width(L("확인", "OK"), .ui(.semibold), size: 11.5)) + 28)
        return (peekRight - w, Self.peekTop + rowHeight(notice) + 18, w, Self.buttonHeight)
    }

    func doneHit(_ notice: DoneNotice, x: Double, y: Double) -> DropdownHit? {
        if Self.inside(closeBox, x, y) { return .close }
        if let ok = okBox(notice), Self.inside(ok, x, y) { return .close }
        if Self.inside(buttonBox(notice), x, y) { return .open }
        return nil
    }

    static func inside(_ box: (x: Double, y: Double, w: Double, h: Double), _ x: Double, _ y: Double) -> Bool {
        x >= box.x && x <= box.x + box.w && y >= box.y && y <= box.y + box.h
    }

    /// The cursor over a box, in DIPs.
    func hovering(_ box: (x: Double, y: Double, w: Double, h: Double)) -> Bool {
        Self.inside(box, Double(Int(cursor.x) - windowLeft) / scale, Double(Int(cursor.y) - windowTop) / scale)
    }

    func drawPeek(_ notice: DoneNotice, alpha: Double, now: Date) {
        let age = now.timeIntervalSince(notice.at)
        let width = peekRight - peekLeft

        // The first row, either side of the notch: the agent and 완료, then the time and close.
        popIn(age: age, alpha: alpha, box: (peekLeft - 4, 0, width + 8, 32)) {
            draw(AgentIcon.of(notice.agent), x: peekLeft + 6.5, y: 16, size: 13)
            text(L("완료", "Done"), .ui(.semibold), size: 12, x: peekLeft + 19, clip: 100, y: 16, rgb: Pill.done, alpha: 1)
            let close = closeBox
            roundRect(close.x, close.y, close.w, close.h, radius: 11, fill: (Pill.white, 0.08), stroke: nil)
            cross(x: close.x + 11, y: 16)
            if let elapsed = notice.turn.elapsed, elapsed >= 1 {
                let s = Int(elapsed.rounded())
                let label = s < 60 ? L("\(s)초", "\(s)s") : L("\(s / 60)분 \(s % 60)초", "\(s / 60)m \(s % 60)s")
                let w = Double(WinText.width(label, .ui(.medium), size: 11))
                text(label, .ui(.medium), size: 11, x: close.x - 6 - w, clip: w + 1, y: 16, rgb: Pill.white, alpha: 0.55)
            }
        }

        // The check beside the session's name and the headline.
        let row = rowHeight(notice), lines = headline(notice)
        popIn(age: age, alpha: alpha, box: (peekLeft - 4, Self.peekTop - 6, width + 8, row + 12)) {
            check(x: peekLeft + Self.checkSize / 2, y: Self.peekTop + row / 2, age: age)
            let block = Self.nameLine + 3 + Double(lines.count) * Self.headlineLine
            var y = Self.peekTop + (row - block) / 2 + Self.nameLine / 2
            var x = textLeft
            let label = notice.label, hasTitle = !(label.title ?? "").isEmpty
            if let title = label.title, hasTitle {
                let w = min(Double(WinText.width(title, .ui(.semibold), size: 13)), peekRight - x)
                text(title, .ui(.semibold), size: 13, x: x, clip: w + 1, y: y, rgb: Pill.white, alpha: 1)
                x += w + 6
            }
            if !label.folder.isEmpty, x < peekRight {
                text(label.folder, .ui(hasTitle ? nil : .semibold), size: 13, x: x, clip: peekRight - x, y: y,
                     rgb: Pill.white, alpha: hasTitle ? 0.5 : 1)
            }
            y += Self.nameLine / 2 + 3 + Self.headlineLine / 2
            for line in lines {
                text(line, .ui(nil), size: 11.5, x: textLeft, clip: peekRight - textLeft, y: y, rgb: Pill.white, alpha: 0.8)
                y += Self.headlineLine
            }
        }

        // 확인, an outline only.
        if let ok = okBox(notice) {
            popIn(age: age, delay: 0.07, alpha: alpha, box: (ok.x - 4, ok.y - 4, ok.w + 8, ok.h + 8)) {
                ghostButton(L("확인", "OK"), in: ok)
            }
        }

        // The button, a little brighter under the cursor. The Mac's `NewHighlight` at 0.25 s:
        // it swells to 1.06 about its middle under a white outline, then settles.
        let button = buttonBox(notice)
        let area = (button.x - 6, button.y - 6, button.w + 12, button.h + 12)
        guard let pop = Self.pop(age: age, delay: 0.07, alpha: alpha, box: area) else { return }
        let lit = Self.highlight(age - 0.25)
        var swollen = pop
        let grow = 1 + 0.06 * lit
        swollen.scale = pop.scale * grow
        swollen.x = pop.scale * (button.x + button.w / 2) * (1 - grow) + pop.x
        swollen.y = pop.scale * (button.y + button.h / 2) * (1 - grow) + pop.y
        layer(box: area, swollen) {
            let over = hovering(button)
            roundRect(button.x, button.y, button.w, button.h, radius: 10, fill: (Pill.white, over ? 0.18 : 0.12), stroke: nil)
            let title = notice.buttonTitle
            let titleWidth = Double(WinText.width(title, .ui(.semibold), size: 11.5))
            let iconWidth = notice.window == nil ? 0 : 13.0
            var left = button.x + (button.w - iconWidth - (iconWidth > 0 ? 5 : 0) - titleWidth) / 2
            let mid = button.y + button.h / 2
            if iconWidth > 0 {
                terminalGlyph(x: left, y: mid)
                left += iconWidth + 5
            }
            text(title, .ui(.semibold), size: 11.5, x: left, clip: titleWidth + 2, y: mid, rgb: Pill.white, alpha: 1)
        }
        if lit > 0 {
            layer(box: area, pop) { outline(button, radius: 10, width: 1.5, alpha: 0.75 * lit) }
        }
        opacity = 1
    }

    /// The Mac's `PeekBarButton(style: .ghost)`: an outline, a faint fill under the cursor, the title at 75%.
    func ghostButton(_ title: String, in box: (x: Double, y: Double, w: Double, h: Double)) {
        roundRect(box.x, box.y, box.w, box.h, radius: 10, fill: hovering(box) ? (Pill.white, 0.06) : nil, stroke: (Pill.white, 0.22))
        let w = Double(WinText.width(title, .ui(.semibold), size: 11.5))
        text(title, .ui(.semibold), size: 11.5, x: box.x + (box.w - w) / 2, clip: w + 2, y: box.y + box.h / 2, rgb: Pill.white, alpha: 0.75)
    }

    /// `NewHighlight`'s swell, `t` seconds after it starts: a spring up (0.25 s, damping 0.55),
    /// and from 0.45 s an ease out back to nothing over 0.3 s.
    static func highlight(_ t: Double) -> Double {
        guard t > 0, !Motion.still else { return 0 }
        let up = spring(min(t, 0.45), response: 0.25, damping: 0.55)
        guard t > 0.45 else { return up }
        let u = min(1, (t - 0.45) / 0.3)
        return up * (1 - u) * (1 - u)
    }

    /// A line `width` DIPs thick just inside a rounded box.
    func outline(_ box: (x: Double, y: Double, w: Double, h: Double), radius: Double, width: Double, alpha: Double) {
        let s = scale, r = radius * s, half = width * s / 2
        let cx = (box.x + box.w / 2) * s, cy = (box.y + box.h / 2) * s, hw = box.w * s / 2, hh = box.h * s / 2
        paint(box.x, box.y, box.w, box.h, rgb: Pill.white) { px, py in
            let qx = abs(px - cx) - (hw - r), qy = abs(py - cy) - (hh - r)
            let d = (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot() + min(max(qx, qy), 0) - r
            return min(max(half - abs(d + half) + 0.5, 0), 1) * alpha
        }
    }

    /// The Mac's `DoneCheckmarkView` at 34 pt: the ring draws round in 0.5 s, the tick follows at
    /// 0.45 s over 0.28 s, then the whole check swells to 1.18 and settles.
    private func check(x: Double, y: Double, age: Double) {
        let age = Motion.still ? 2 : age
        let unit = Self.checkSize / 14
        let ring = Self.easeInOut(min(1, age / 0.5))
        let tick = Self.easeOut(min(1, max(0, (age - 0.45) / 0.28)))
        let swell = age < 0.73 ? 1 : age < 0.87 ? 1 + 0.18 * Self.easeOut((age - 0.73) / 0.14)
            : 1 + 0.18 * max(0, 1 - Self.easeOut(min(1, (age - 0.87) / 0.3)))
        let s = scale, cx = x * s, cy = y * s
        let radius = Self.checkSize / 2 * swell * s, ringHalf = 1.6 * unit * swell * s / 2
        let tickHalf = 1.8 * unit * swell * s / 2
        let side = (Self.checkSize - 7 * unit) * swell * s, box = (cx - side / 2, cy - side / 2)
        let points = [(box.0, box.1 + side * 0.55), (box.0 + side * 0.38, box.1 + side * 0.88), (box.0 + side, box.1 + side * 0.15)]
        let first = hypot(points[1].0 - points[0].0, points[1].1 - points[0].1)
        let second = hypot(points[2].0 - points[1].0, points[2].1 - points[1].1)
        let drawn = tick * (first + second)
        let reach = Self.checkSize / 2 * 1.2 + 2
        paint(x - reach, y - reach, reach * 2, reach * 2, rgb: Pill.done) { px, py in
            let dx = px - cx, dy = py - cy
            var c = 0.0
            if ring > 0 {
                var angle = atan2(dx, -dy)
                if angle < 0 { angle += 2 * .pi }
                let along = abs((dx * dx + dy * dy).squareRoot() - radius)
                if angle <= ring * 2 * .pi { c = max(c, ringHalf - along + 0.5) }
                // Round ends.
                let end = ring * 2 * .pi
                for a in [0, end] {
                    let ex = cx + radius * sin(a), ey = cy - radius * cos(a)
                    c = max(c, ringHalf - hypot(px - ex, py - ey) + 0.5)
                }
            }
            if drawn > 0 {
                let d1 = Self.segment(px, py, points[0], points[1], upTo: min(drawn, first) / first)
                c = max(c, tickHalf - d1 + 0.5)
                if drawn > first {
                    let d2 = Self.segment(px, py, points[1], points[2], upTo: (drawn - first) / second)
                    c = max(c, tickHalf - d2 + 0.5)
                }
            }
            return min(max(c, 0), 1)
        }
    }

    /// Distance from a point to the first `upTo` part of a segment.
    static func segment(_ px: Double, _ py: Double, _ a: (Double, Double), _ b: (Double, Double), upTo: Double) -> Double {
        let ex = a.0 + (b.0 - a.0) * upTo, ey = a.1 + (b.1 - a.1) * upTo
        let vx = ex - a.0, vy = ey - a.1, length = vx * vx + vy * vy
        let t = length > 0 ? min(1, max(0, ((px - a.0) * vx + (py - a.1) * vy) / length)) : 0
        return hypot(px - (a.0 + vx * t), py - (a.1 + vy * t))
    }

    private static func easeInOut(_ t: Double) -> Double { bezier(0.42, 0, 0.58, 1, t) }
    private static func easeOut(_ t: Double) -> Double { bezier(0, 0, 0.58, 1, t) }

    /// The close button's ✕, 7 pt across.
    func cross(x: Double, y: Double) {
        let s = scale, cx = x * s, cy = y * s, arm = 3.5 * s, half = 0.8 * s
        paint(x - 5, y - 5, 10, 10, rgb: Pill.white) { px, py in
            let d = min(Self.segment(px, py, (cx - arm, cy - arm), (cx + arm, cy + arm), upTo: 1),
                        Self.segment(px, py, (cx - arm, cy + arm), (cx + arm, cy - arm), upTo: 1))
            return min(max(half - d + 0.5, 0), 1) * 0.7
        }
    }

    /// SF Symbols' "terminal": a rounded window with a prompt in it, 13 by 11 pt.
    func terminalGlyph(x: Double, y: Double) {
        roundRect(x + 0.5, y - 5, 12, 10, radius: 2.5, fill: nil, stroke: (Pill.white, 1))
        let s = scale, half = 0.65 * s
        let a = ((x + 3.5) * s, (y - 2.2) * s), b = ((x + 5.8) * s, y * s), c = ((x + 3.5) * s, (y + 2.2) * s)
        let d = ((x + 7) * s, (y + 2.4) * s), e = ((x + 9.5) * s, (y + 2.4) * s)
        paint(x, y - 5, 13, 10, rgb: Pill.white) { px, py in
            let dist = min(Self.segment(px, py, a, b, upTo: 1), Self.segment(px, py, b, c, upTo: 1),
                           Self.segment(px, py, d, e, upTo: 1))
            return min(max(half - dist + 0.5, 0), 1)
        }
    }
}

extension WinText {
    /// `text` in lines no wider than `width`, broken at spaces where it can and anywhere where it
    /// can't (Korean runs on without them); the last line ends in "…" when text is left over. No
    /// glyph is narrower than a fifth of the size, so longer pieces than that allows aren't measured,
    /// and each line's length is tried first at the last one's, which a long run of text keeps.
    static func wrap(_ text: String, _ face: Face, size: Double, width: Double, lines: Int) -> [String] {
        let chars = Array(Substring(text.split(separator: "\n").first ?? "").trimmingCharacters(in: .whitespaces))
        var result: [String] = []
        let most = Int(width / (size * 0.2)) + 1
        var start = 0, guess = 0
        while start < chars.count, result.count < lines {
            let last = result.count == lines - 1
            let left = chars.count - start
            if left <= most, Double(self.width(String(chars[start...]), face, size: size)) <= width {
                result.append(String(chars[start...]))
                break
            }
            let room = last ? width - Double(self.width("…", face, size: size)) : width
            func fits(_ count: Int) -> Bool {
                Double(self.width(String(chars[start..<(start + count)]), face, size: size)) <= room
            }
            let limit = min(left, most)
            var low = 1
            if guess > 0, guess < limit, fits(guess), !fits(guess + 1) {
                low = guess
            } else {
                var high = limit
                while low < high {
                    let mid = (low + high + 1) / 2
                    if fits(mid) { low = mid } else { high = mid - 1 }
                }
            }
            guess = low
            var cut = low
            if !last, let space = chars[start..<(start + cut)].lastIndex(of: " "), space > start { cut = space - start }
            let line = String(chars[start..<(start + cut)]).trimmingCharacters(in: .whitespaces)
            result.append(last ? line + "…" : line)
            start += cut
            while start < chars.count, chars[start] == " " { start += 1 }
        }
        return result
    }
}
