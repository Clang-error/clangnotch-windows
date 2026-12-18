import Foundation
import WinSDK
import TextShim


/// Coverage of a string drawn by DirectWrite (`TextShim`), so it can be laid on the pill in any
/// colour and opacity.
struct TextMask {
    var width = 0
    var height = 0
    var coverage: [UInt8] = []

    init(_ text: String, mono: Bool, weight: Int, sizePx: Double) {
        let wide = Array(text.utf16)
        var mask = CNTextMask()
        guard cn_text_mask(wide, Int32(wide.count), mono ? 1 : 0, Int32(weight), Float(sizePx), &mask) != 0 else { return }
        defer { cn_text_free(&mask) }
        width = Int(mask.width)
        height = Int(mask.height)
        coverage = Array(UnsafeBufferPointer(start: mask.coverage, count: width * height))
    }
}

/// The black pill hanging from the top edge of the primary display, drawing the shared
/// `ClosedWingLayout` as the Mac's closed notch draws its wings, with no camera between them.
/// One layered window as wide as the pill can get; the pill is drawn into it, so a width change
/// never moves a window.
final class Pill {
    /// Pixels per DIP: the scale Windows gives the display the notch is on, followed as it changes.
    var scale: Double { WinText.scale }
    private(set) var windowWidth = 1
    private(set) var height = 1
    private var dpi: UInt32 = 0
    /// The display picked in 설정 (`Displays`), set by the caller.
    var display = Displays.main
    /// That display's area on screen, in pixels.
    private(set) static var monitor = RECT()
    private var bitmap: HBITMAP?
    private(set) var hwnd: HWND?
    private var screenDC: HDC?
    private var memDC: HDC?
    private var pixels: UnsafeMutablePointer<UInt32>!
    /// Where a part that springs in is drawn before it is laid in moved (`layer`).
    private var scratch: UnsafeMutablePointer<UInt32>?

    /// DIPs, the Mac's closed notch on a display without a notch: the wings sit either side of a
    /// 185 pt notch, 8 pt in from the body's ends, and with nothing to show only the notch is left.
    static let pillHeight = 32.0
    static let inset = 8.0
    static let middle = 185.0
    static let idleWidth = Pill.middle

    // Width spring, in DIPs.
    private var width = Pill.idleWidth
    private var velocity = 0.0
    private var targetWidth = Pill.idleWidth
    /// The width the closed surface settles at.
    var settledWidth: Double { targetWidth }

    // What is drawn. A part is kept by its id, as SwiftUI keeps the Mac's: one whose id stays
    // stays drawn through a change, so a new tool's name leaves the time and spinner alone.
    private var layout: ClosedWingLayout?
    /// Parts coming in, by id, from 0 to 1.
    private var entering: [String: Double] = [:]
    /// Parts whose id went, fading where they were: `offset` from their wing's end of the body.
    private struct Leaving {
        let item: ClosedWingLayout.Item
        let onRight: Bool
        let offset: Double
        var alpha: Double
    }
    private var leaving: [Leaving] = []
    /// The label's text change: the old text fades as the new comes in (0.18 s), and a streak in
    /// the agent's colour crosses it (0.39 s), the Mac's `ClosedToolTransitionLabel`.
    private var oldLabel: (text: String, alpha: Double)?
    private var labelIn = 1.0
    private var wipe: Double?
    /// The alpha of the part being drawn.
    var opacity = 1.0

    // The body, as the Mac's quiet notch draws it (`NotchPresenceView`, no housing): hidden with
    // nothing to show; grown in from 8 pt inside its edges (spring 0.5 s, bounce 0.14) and
    // faded in over 0.6 s; drawn back to 6 pt inside and faded in 0.3 s. Hovered while quiet it
    // breathes: from 0.6 s on, 3 pt past its edges and back, 0.8 s each way.
    /// Set by the caller: the cursor is over the notch.
    var hovered = false
    /// Set by the caller for the launch's first 4.6 s (the Mac's `announceNotch`): the quiet body
    /// shows and breathes with a light outline, to say where the notch is.
    var announcing = false
    /// The light outline's alpha: in over 0.6 s, out over 0.3 s.
    private(set) var presenceAlpha = 0.0
    private(set) var bodyAlpha = 0.0
    private var outset = -8.0
    private var outsetVelocity = 0.0
    private var breathFrom: Date?
    private var bodyWanted: Bool { layout != nil || hovered || announcing || isExpanded || openness > 0.001 }
    private var breathes: Bool { layout == nil && (hovered || announcing) && !isExpanded && openness < 0.001 }
    /// How far the breath is out, 0…1, for the outline's glow to follow.
    var breath: Double { min(max(outset / 3, 0), 1) }

    // Opening: the body springs from the closed notch to the open one (the Mac's `notchOpenSpring`,
    // 0.5 s, damping 0.72) and back (0.3 s, no bounce); the wings go in the first part of it and
    // the open notch's content comes in over the last.
    private(set) var isOpen = false
    private(set) var openness = 0.0
    private var opennessVelocity = 0.0
    /// A dropdown's size as drawn: a new size (the 크기 손잡이, 전체 보기) is sprung to, as the Mac's
    /// `resizePeek` does, with the content faded until it is nearly there.
    private var drawnSize: (width: Double, height: Double)?
    private var drawnVelocity = (0.0, 0.0)
    /// 바탕: 리퀴드 글래스 (`GlassBackdrop`) open and under a dropdown, or the notch's black.
    var liquidGlass = true
    private let backdrop = GlassBackdrop()
    /// How far the open notch's list is scrolled, in DIPs; back to the top as it opens.
    var listScroll = 0.0
    /// Window rows outside this are left alone: the open notch's list stays under its header.
    var clipRows: Range<Int>?
    /// Glass is showing, on the copy taken as it came.
    private var showingGlass = false
    /// The glass body last drawn and what it was drawn for.
    private var glassBody: [UInt32] = []
    private var glassKey: [Double]?
    /// What the open notch lists, set by the caller.
    var sessions: [SessionRow] = []
    /// The 한도 section's cards, one per agent whose limits are known, set by the caller.
    var limits: [AgentLimits] = []
    /// The cursor, in screen pixels, set by the caller.
    var cursor = POINT()

    /// A dropdown: the body opens as for the open notch, to the dropdown's own size.
    enum Dropdown {
        /// 완료 드롭다운 (`DoneDropdown.swift`).
        case done(DoneNotice)
        /// 권한 드롭다운 (`PermissionDropdown.swift`).
        case permission(PermissionNotice)
        /// 질문 드롭다운 (`QuestionDropdown.swift`).
        case question(QuestionNotice)
        /// 확인 필요 드롭다운 (`ChatQuestions.swift`).
        case chat(ChatQuestion)
    }

    enum DropdownHit: Equatable {
        case close, open, terminal, deny, allow, expand, option(Int), custom, back, next, resize
        /// The 확인 필요 드롭다운's 확인, then the two ways to close it took.
        case confirm, clearNotice, closeOnly
    }

    /// A request waits on this dropdown: it stays down until answered.
    var holdsRequest: Bool {
        switch peek {
        case .permission, .question, .chat: return true
        case .done, nil: return false
        }
    }

    /// The dropdown down, or folding.
    private(set) var peek: Dropdown?
    private(set) var peekDown = false
    /// When the dropdown's content came: a click on a button before 0.5 s was meant for the one before.
    private(set) var peekShownAt = Date.distantPast
    /// Requests waiting, for the 권한 드롭다운's "1/2".
    var permissionCount = 0
    /// Sessions waiting on an answer or an approval: the header's 응답 대기 capsule.
    var waitingCount = 0
    /// The NEEDS YOU 카드 while the notch is open.
    var needs: Needs?
    var needsCache: (key: String, lines: (question: [String], options: [String]))?
    /// The dropdown's headline in lines, kept per notice and scale: the body's size asks for it
    /// with every pixel run.
    var peekLines: (id: Foundation.UUID, scale: Double, lines: [String])?
    /// The same for the 권한 드롭다운's text.
    var permissionLines: (id: Foundation.UUID, scale: Double, expanded: Bool, lines: [PermissionLine])?
    /// 전체 보기 on the shown request: the first line in view, and whether the last has been seen.
    var permissionScroll: (id: Foundation.UUID, first: Int, seenEnd: Bool)?
    /// And the 질문 드롭다운's.
    var questionLines: (notice: QuestionNotice, scale: Double, k: Double, layouts: [QuestionLayout])?
    /// And the 확인 필요 드롭다운's.
    var chatLines: (item: ChatQuestion, scale: Double, layout: ChatLayout)?
    /// Open, or a dropdown down: what the body springs toward.
    var isExpanded: Bool { isOpen || peekDown }

    /// Set by the caller: an agent is at work, so the outline glows (`Glow.swift`).
    var glows = false
    /// The glow fading in and out.
    var glowAlpha = 0.0
    /// Whose colours the glow takes, Codex first as the Mac lays them; set by the caller.
    var glowAgents: [ClosedWingAgent] = [.claude]
    /// A dropdown waits on the user: the glow takes the waiting colour, as the Mac's does.
    var glowWaiting = false
    /// Seconds since a new tool's name sent a streak along the outline.
    var toolWipe: Double?
    /// The halos' strength by distance from the outline, in quarter pixels, for `haloScale`.
    var haloTable: [Double] = []
    var wipeHaloTable: [Double] = []
    var haloScale = 0.0

    // Work starting and ending, as the Mac's closed surface does it (`triggerClosedJellyReveal`,
    // `triggerClosedJellyDismiss`): it springs out from 55% by 78% of its size, anchored at the
    // top (response 0.62 s, damping 0.58), its content fading in from 0.14 s over 0.18 s and a
    // ripple running out of it at 0.22 s; at the end it shrinks to 4% in 0.38 s and is gone.
    private(set) var jellyX = 1.0
    private(set) var jellyY = 1.0
    private var jellyVelocity = (0.0, 0.0)
    /// Seconds since the surface sprang out; nil once it has settled.
    private(set) var revealAge: Double?
    /// Seconds since it started shrinking away.
    private var dismissAge: Double?

    /// Out of sight while a full-screen app is in front.
    var hidden = false {
        didSet {
            guard hidden != oldValue, let hwnd else { return }
            ShowWindow(hwnd, hidden ? SW_HIDE : SW_SHOWNOACTIVATE)
        }
    }

    /// The notch back over another app's window on its body, as the Mac's sits above every app: one
    /// kept on top that came forward after it, or one put over it once it was pushed out of the
    /// always-on-top windows. Menus, tool windows, owned popups and this app's own windows are left
    /// alone.
    func keepOnTop() {
        guard let hwnd, !hidden else { return }
        var covered = GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & LONG_PTR(WS_EX_TOPMOST) == 0
        var body = hitBox
        let me = GetCurrentProcessId()
        var above = GetWindow(hwnd, UINT(GW_HWNDPREV))
        var looked = 0
        while !covered, let window = above, looked < 512 {
            looked += 1
            above = GetWindow(window, UINT(GW_HWNDPREV))
            var pid: DWORD = 0
            GetWindowThreadProcessId(window, &pid)
            let style = GetWindowLongPtrW(window, GWL_EXSTYLE)
            var cloaked: DWORD = 0
            DwmGetWindowAttribute(window, DWORD(14) /* DWMWA_CLOAKED */, &cloaked, DWORD(MemoryLayout<DWORD>.size))
            guard pid != me, IsWindowVisible(window), cloaked == 0, GetWindow(window, UINT(GW_OWNER)) == nil,
                  style & LONG_PTR(WS_EX_TOOLWINDOW) == 0 else { continue }
            var rect = RECT(), overlap = RECT()
            if GetWindowRect(window, &rect), IntersectRect(&overlap, &rect, &body) { covered = true }
        }
        if covered {
            SetWindowPos(hwnd, HWND(bitPattern: -1) /* TOPMOST */, 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE))
        }
    }

    func open() { isOpen = true; peekDown = false; peek = nil; listScroll = 0 }
    func close() { isOpen = false }
    func drop(_ dropdown: Dropdown, now: Date) {
        peek = dropdown
        peekDown = true
        peekShownAt = now
    }
    func fold() { peekDown = false }

    /// Sizes the window and its bitmap for the display's scale; true when it changed. Asked
    /// again and again, since the scale changes under a running app (Settings, or a session moving
    /// between Remote Desktop and the console).
    @discardableResult
    func followDpi() -> Bool {
        guard let hwnd else { return false }
        let area = Displays.area(for: display), was = Self.monitor
        let moved = (area.left, area.top, area.right, area.bottom) != (was.left, was.top, was.right, was.bottom)
        if moved {
            Self.monitor = area
            // On the display first, so the scale read next is that display's.
            SetWindowPos(hwnd, nil, Int32(windowLeft), area.top, 0, 0, UINT(SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE))
        }
        let now = GetDpiForWindow(hwnd)
        guard now != 0, now != dpi || moved else { return false }
        if now != dpi { WinText.rescale(Double(now) / 96) }
        dpi = now
        // Room for the open notch or a dropdown, the larger question's too, and its spring's overshoot.
        let enlarged = Self.enlargedQuestionSize
        windowWidth = Int((max(720, enlarged.width + 158) * scale).rounded())
        height = Int(((max(Self.openHeight, Self.peekMaxHeight, enlarged.height) * 1.08
            + Self.glowReach) * scale).rounded())
        guard let (made, bits) = Pill.dib(dc: screenDC, width: windowWidth, height: height) else { return true }
        SelectObject(memDC, made)
        if let bitmap { DeleteObject(bitmap) }
        bitmap = made
        pixels = bits.assumingMemoryBound(to: UInt32.self)
        scratch?.deallocate()
        scratch = .allocate(capacity: windowWidth * height)
        return true
    }

    static func dib(dc: HDC?, width: Int, height: Int) -> (HBITMAP, UnsafeMutableRawPointer)? {
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = LONG(width)
        info.bmiHeader.biHeight = -LONG(height)
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)
        var bits: UnsafeMutableRawPointer?
        guard let bitmap = CreateDIBSection(dc, &info, UINT(DIB_RGB_COLORS), &bits, nil, 0), let bits else { return nil }
        return (bitmap, bits)
    }

    func create(windowProc: WNDPROC) {
        let instance = GetModuleHandleW(nil)
        let className = Array("ClangNotchPill".utf16) + [0]
        var wc = WNDCLASSEXW()
        wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        wc.lpfnWndProc = windowProc
        wc.hInstance = instance
        // The arrow (IDC_ARROW); without a class cursor the last one shown stays, the launch's spinner.
        wc.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))
        className.withUnsafeBufferPointer { name in
            wc.lpszClassName = name.baseAddress
            RegisterClassExW(&wc)
            let exStyle: DWORD = 0x0008_0000 /* LAYERED */ | 0x0000_0020 /* TRANSPARENT */
                | 0x0000_0008 /* TOPMOST */ | 0x0000_0080 /* TOOLWINDOW */ | 0x0800_0000 /* NOACTIVATE */
            // Placed and sized by each frame (`present`).
            hwnd = CreateWindowExW(exStyle, name.baseAddress, name.baseAddress, 0x8000_0000 /* POPUP */,
                                   0, 0, 1, 1, nil, nil, instance, nil)
        }
        screenDC = GetDC(nil)
        memDC = CreateCompatibleDC(screenDC)
        followDpi()
        ShowWindow(hwnd, SW_SHOWNOACTIVATE)
        render(now: Date())
    }

    // MARK: State

    /// A layout with nothing in it folds the pill back to its idle width.
    func show(_ next: ClosedWingLayout, now: Date) {
        let next = next.hasAnyContent ? next : nil
        let old = layout
        let oldItems = old.map { Self.placed($0) } ?? []
        let newIDs = Set(next.map { Self.placed($0).map(\.item.id) } ?? [])
        for placed in oldItems where !newIDs.contains(placed.item.id) {
            leaving.removeAll { $0.item.id == placed.item.id }
            leaving.append(Leaving(item: placed.item, onRight: placed.onRight, offset: placed.offset,
                                   alpha: entering[placed.item.id] ?? 1))
            entering[placed.item.id] = nil
        }
        let oldIDs = Set(oldItems.map(\.item.id))
        for placed in next.map({ Self.placed($0) }) ?? [] where !oldIDs.contains(placed.item.id) {
            let back = leaving.firstIndex { $0.item.id == placed.item.id }
            entering[placed.item.id] = back.map { leaving[$0].alpha } ?? 0
            if let back { leaving.remove(at: back) }
        }
        if let before = Self.label(in: old), let after = Self.label(in: next), before != after {
            oldLabel = (before, labelIn)
            labelIn = 0
            wipe = 0
            if !isExpanded { toolWipe = 0 }
        }
        let wasShowing = layout != nil
        layout = next
        if next == nil, wasShowing, !isExpanded, openness < 0.001 {
            // The surface keeps its width while it shrinks; it goes back to the notch's after.
            dismissAge = 0
            return
        }
        targetWidth = next.map { Self.inset * 2 + Self.middle + Double($0.wingWidth) * 2 } ?? Self.idleWidth
        if next != nil, !wasShowing || dismissAge != nil, !isExpanded, openness < 0.001 {
            dismissAge = nil
            revealAge = 0
            (jellyX, jellyY, jellyVelocity) = (0.55, 0.78, (0, 0))
            width = targetWidth
            velocity = 0
            bodyAlpha = 1
            (outset, outsetVelocity, breathFrom) = (0, 0, nil)
        }
    }

    private static func label(in layout: ClosedWingLayout?) -> String? {
        for item in layout?.left ?? [] where item.id == "work.label" || item.id == "wait.label" {
            if case .label(let text, _, _, _) = item.part { return text }
        }
        return nil
    }

    /// Each part with its wing and its offset from that wing's end of the body: the left wing
    /// runs from the left end, the right wing ends at the right end.
    private static func placed(_ layout: ClosedWingLayout) -> [(item: ClosedWingLayout.Item, onRight: Bool, offset: Double)] {
        var result: [(item: ClosedWingLayout.Item, onRight: Bool, offset: Double)] = []
        var x = Double(layout.leftEdgePadding)
        for item in layout.left {
            result.append((item, false, x))
            x += Double(item.width) + Double(ClosedWingLayout.leftSpacing)
        }
        x = -Double(layout.rightTrailingPadding) - Double(layout.rightWidth)
        for item in layout.right {
            result.append((item, true, x))
            x += Double(item.width) + Double(layout.rightSpacing)
        }
        return result
    }

    var isAnimating: Bool {
        abs(width - targetWidth) > 0.05 || abs(velocity) > 0.05 || !entering.isEmpty || !leaving.isEmpty
            || oldLabel != nil || wipe != nil || breathes || presenceAlpha > 0
            || (bodyWanted ? bodyAlpha < 1 || abs(outset) > 0.01 || abs(outsetVelocity) > 0.01 : bodyAlpha > 0)
            || abs(openness - (isExpanded ? 1 : 0)) > 0.001 || abs(opennessVelocity) > 0.001 || peekDown
            || glowAlpha != (glows ? 1 : 0) || !Motion.still && glowAlpha > 0
            || toolWipe != nil || revealAge != nil || dismissAge != nil
            || isOpen && waitingCount > 0 && !Motion.still
    }

    /// The body's box on screen, in pixels: where the cursor counts as over the notch. While
    /// hidden it is the notch's own width.
    var hitBox: RECT {
        let cx = Double(windowLeft) + Double(windowWidth) / 2
        if isExpanded {
            let size = expandedSize
            let half = size.width * scale / 2
            return RECT(left: LONG(cx - half), top: LONG(windowTop), right: LONG(cx + half), bottom: LONG(windowTop) + LONG(size.height * scale))
        }
        let half = (bodyAlpha > 0 ? width + 2 * max(outset, 0) : Self.middle) * scale / 2
        return RECT(left: LONG(cx - half), top: LONG(windowTop), right: LONG(cx + half), bottom: LONG(windowTop) + LONG(Self.pillHeight * scale))
    }

    var windowLeft: Int { Int(Self.monitor.left) + (Int(Self.monitor.right - Self.monitor.left) - windowWidth) / 2 }
    var windowTop: Int { Int(Self.monitor.top) }

    /// The body now, in DIPs: its width and height and its corners (bottom, and the top's
    /// concave ones), from the closed notch's to the open one's as it opens.
    var shape: (width: Double, height: Double, bottom: Double, top: Double) {
        let p = openness, held = min(max(openness, 0), 1)
        let w = (width + 2 * outset) * jellyX, h = (Self.pillHeight + outset) * jellyY
        let squeeze = min(jellyX, jellyY, 1)
        let to = drawnSize ?? expandedSize
        return (w + (to.width - w) * p, h + (to.height - h) * p, (14 + 10 * held) * squeeze, (6 + 13 * held) * squeeze)
    }

    /// The body's size open, or with the dropdown down (kept while it folds).
    private func height(of dropdown: Dropdown) -> Double {
        switch dropdown {
        case .done(let notice): return peekHeight(notice)
        case .permission(let notice): return permissionHeight(notice)
        case .question(let notice): return questionHeight(notice)
        case .chat(let item): return chatHeight(item)
        }
    }

    /// What a click at a screen point lands on in the dropdown down.
    func dropdownHit(at point: POINT) -> DropdownHit? {
        guard peekDown, let peek else { return nil }
        let x = Double(Int(point.x) - windowLeft) / scale, y = Double(Int(point.y) - windowTop) / scale
        switch peek {
        case .done(let notice): return doneHit(notice, x: x, y: y)
        case .permission(let notice): return permissionHit(notice, x: x, y: y)
        case .question(let notice): return questionHit(notice, x: x, y: y)
        case .chat(let item): return chatHit(item, x: x, y: y)
        }
    }

    private var expandedSize: (width: Double, height: Double) {
        if !isOpen, let peek {
            if case .question(let notice) = peek { return (questionWidth(notice), height(of: peek)) }
            return (Self.peekWidth, height(of: peek))
        }
        return (Self.openWidth, Self.openHeight)
    }

    /// One frame of motion: the width springs (response 0.45 s, damping 0.72, the Mac notch's
    /// open spring), parts that came fade in and parts that went fade out where they were.
    func step(_ dt: Double, now: Date) {
        let k = pow(2 * Double.pi / 0.45, 2)
        let c = 2 * 0.72 * k.squareRoot()
        var remaining = dt
        while remaining > 0 {
            let h = min(remaining, 1.0 / 240)
            velocity += (-k * (width - targetWidth) - c * velocity) * h
            width += velocity * h
            remaining -= h
        }
        for (id, alpha) in entering {
            entering[id] = alpha + dt / 0.25 >= 1 ? nil : alpha + dt / 0.25
        }
        for i in leaving.indices { leaving[i].alpha -= dt / 0.2 }
        leaving.removeAll { $0.alpha <= 0 }
        if let old = oldLabel {
            oldLabel = old.alpha - dt / 0.18 <= 0 ? nil : (old.text, old.alpha - dt / 0.18)
        }
        labelIn = min(1, labelIn + dt / 0.18)
        if let progress = wipe { wipe = progress + dt / 0.39 >= 1 ? nil : progress + dt / 0.39 }
        glowAlpha = glows ? min(1, glowAlpha + dt / 0.3) : max(0, glowAlpha - dt / 0.3)
        if let t = toolWipe { toolWipe = t + dt >= Self.wipeEnd ? nil : t + dt }
        let (response, damping) = isExpanded ? Motion.still ? (0.38, 0.8) : (0.5, 0.72) : (0.3, 1.0)
        let stiffness = pow(2 * Double.pi / response, 2), friction = 2 * damping * stiffness.squareRoot()
        var left = dt
        while left > 0 {
            let h = min(left, 1.0 / 240)
            opennessVelocity += (-stiffness * (openness - (isExpanded ? 1 : 0)) - friction * opennessVelocity) * h
            openness += opennessVelocity * h
            left -= h
        }
        if !isExpanded, openness < 0.001 { openness = 0; opennessVelocity = 0; peek = nil }
        let to = expandedSize
        if var drawn = drawnSize, peekDown, !isOpen, openness > 0.9 {
            var left = dt
            while left > 0 {
                let h = min(left, 1.0 / 240)
                drawnVelocity.0 += (-stiffness * (drawn.width - to.width) - friction * drawnVelocity.0) * h
                drawnVelocity.1 += (-stiffness * (drawn.height - to.height) - friction * drawnVelocity.1) * h
                drawn.width += drawnVelocity.0 * h
                drawn.height += drawnVelocity.1 * h
                left -= h
            }
            drawnSize = drawn
        } else {
            drawnSize = to
            drawnVelocity = (0, 0)
        }
        stepJelly(dt)
        stepBody(dt, now: now)
        followBackdrop(now: now)
        render(now: now)
    }

    private func stepJelly(_ dt: Double) {
        if let age = dismissAge {
            let shrink = Self.bezier(0.42, 0, 1, 1, min(1, age / 0.38))
            jellyX = 1 - 0.96 * shrink
            jellyY = jellyX
            if age + dt < 0.38 {
                dismissAge = age + dt
            } else {
                dismissAge = nil
                (jellyX, jellyY, jellyVelocity) = (1, 1, (0, 0))
                bodyAlpha = 0
                (outset, outsetVelocity) = (-8, 0)
                width = Self.idleWidth
                targetWidth = Self.idleWidth
                velocity = 0
                leaving.removeAll()
            }
            return
        }
        guard let age = revealAge else { return }
        let k = pow(2 * Double.pi / 0.62, 2), c = 2 * 0.58 * k.squareRoot()
        var remaining = dt
        while remaining > 0 {
            let h = min(remaining, 1.0 / 240)
            jellyVelocity.0 += (-k * (jellyX - 1) - c * jellyVelocity.0) * h
            jellyVelocity.1 += (-k * (jellyY - 1) - c * jellyVelocity.1) * h
            jellyX += jellyVelocity.0 * h
            jellyY += jellyVelocity.1 * h
            remaining -= h
        }
        revealAge = age + dt
        let settled = abs(jellyX - 1) < 0.001 && abs(jellyY - 1) < 0.001
            && abs(jellyVelocity.0) < 0.01 && abs(jellyVelocity.1) < 0.01
        if settled, age + dt > Self.rippleStart + Self.rippleLength {
            revealAge = nil
            (jellyX, jellyY, jellyVelocity) = (1, 1, (0, 0))
        }
    }

    /// The wings' content while the surface springs out: in from 0.14 s over 0.18 s, eased out.
    private var jellyContent: Double {
        guard let age = revealAge else { return 1 }
        return Self.bezier(0, 0, 0.58, 1, min(max((age - 0.14) / 0.18, 0), 1))
    }

    /// A CSS-style timing curve through (x1, y1) and (x2, y2), at time t.
    static func bezier(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ t: Double) -> Double {
        func at(_ s: Double, _ a: Double, _ b: Double) -> Double { 3 * a * s * (1 - s) * (1 - s) + 3 * b * s * s * (1 - s) + s * s * s }
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if at(mid, x1, x2) < t { low = mid } else { high = mid }
        }
        return at((low + high) / 2, y1, y2)
    }

    private func stepBody(_ dt: Double, now: Date) {
        if announcing, layout == nil, !isExpanded, openness < 0.001 {
            presenceAlpha = min(1, presenceAlpha + dt / 0.6)
        } else {
            presenceAlpha = max(0, presenceAlpha - dt / 0.3)
        }
        if dismissAge != nil { return }
        guard bodyWanted else {
            breathFrom = nil
            guard bodyAlpha > 0 else { outset = -8; outsetVelocity = 0; return }
            // Ease in: slow from where it is, quick at the end.
            let t = max(0, 1 - bodyAlpha)
            bodyAlpha = max(0, bodyAlpha - dt / 0.3 * (0.4 + 1.6 * t))
            outset += (-6 - outset) * min(1, dt / 0.3 * 3)
            return
        }
        if bodyAlpha == 0 { outset = -8; outsetVelocity = 0 }
        bodyAlpha = min(1, bodyAlpha + dt / 0.6 * (2 - bodyAlpha))
        if breathes {
            if breathFrom == nil { breathFrom = now.addingTimeInterval(0.6) }
        } else {
            breathFrom = nil
        }
        var target = 0.0
        if let from = breathFrom, now > from {
            let t = now.timeIntervalSince(from) / 0.8
            target = 3 * (1 - cos(Double.pi * t)) / 2
            outset = target
            outsetVelocity = 0
            return
        }
        // perceptualDuration 0.5, bounce 0.14: stiffness (2π/0.5)², damping ratio 0.86.
        let k = pow(2 * Double.pi / 0.5, 2), c = 2 * 0.86 * k.squareRoot()
        var remaining = dt
        while remaining > 0 {
            let h = min(remaining, 1.0 / 240)
            outsetVelocity += (-k * (outset - target) - c * outsetVelocity) * h
            outset += outsetVelocity * h
            remaining -= h
        }
    }

    /// How much of the body is glass: none closed, all of it once open.
    var glassAmount: Double { showingGlass ? min(max(openness, 0), 1) : 0 }

    /// The screen under the window, copied once as the glass comes, the window's whole height:
    /// the window is emptied for a frame first so the copy doesn't hold the pill. Left out of
    /// screen capture instead, the open notch would be missing from screen sharing and recordings.
    private func followBackdrop(now: Date) {
        let wanted = liquidGlass && !hidden && bodyAlpha > 0 && (isExpanded || openness > 0.001)
        if wanted, !showingGlass {
            present(rows: height, opacity: 0)
            DwmFlush()
            backdrop.take(from: screenDC, left: windowLeft, top: windowTop, width: windowWidth, height: height, blur: 30 * scale, now: now)
        }
        showingGlass = wanted
    }

    /// The Mac's `NotchGlassSurface` at its defaults (투명도 in the middle, 위쪽 띠 on), at a
    /// fraction `t` of the body's height: black laid over the glass solid to 12%, thinning along a
    /// smoothstep to 55% at 45%, then to 30% at the bottom; and the rim's light, 5% at the top to
    /// 30% at the bottom.
    private func glassRow(_ t: Double) -> (shade: Double, rim: Double) {
        let shade: Double
        if t <= 0.12 {
            shade = 1
        } else if t <= 0.45 {
            let x = (t - 0.12) / 0.33
            shade = 1 - 0.45 * x * x * (3 - 2 * x)
        } else {
            shade = 0.55 - 0.25 * min(1, (t - 0.45) / 0.55)
        }
        return (shade, 0.05 + 0.25 * min(max(t, 0), 1))
    }

    // MARK: Drawing

    private func render(now: Date) {
        guard let pixels else { return }
        let body = shape
        let w = windowWidth, h = body.height * scale
        let half = body.width * scale / 2, cx = Double(w) / 2, radius = body.bottom * scale, r = body.top * scale
        guard bodyAlpha > 0 else {
            pixels.update(repeating: 0, count: w * height)
            present(rows: Int(Self.pillHeight * scale) + 1)
            return
        }
        let rows = usedRows
        let lit = glowRows
        let glass = glassAmount
        // The glass body changes only with a new copy of the screen or a new size: kept between.
        let key = [backdrop.takenAt.timeIntervalSinceReferenceDate, (body.width * 8).rounded(), (body.height * 8).rounded(),
                   (body.bottom * 8).rounded(), (body.top * 8).rounded(), (glass * 255).rounded(), (bodyAlpha * 255).rounded(),
                   Double(rows)]
        if glass > 0, key == glassKey {
            glassBody.withUnsafeBufferPointer { pixels.update(from: $0.baseAddress!, count: rows * w) }
        } else {
            for y in 0..<rows {
                let py = Double(y) + 0.5
                let row = glass > 0 ? glassRow(py / h) : nil
                for x in 0..<w {
                    let px = Double(x) + 0.5
                    // The body: flat top, round bottom corners.
                    let qx = abs(px - cx) - (half - radius)
                    let qy = py - (h - radius)
                    let outside = (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot()
                    let sd = outside + min(max(qx, qy), 0) - radius
                    var a = min(max(0.5 - sd, 0), 1)
                    // The ears: concave corners where the body meets the top edge.
                    let ex = abs(px - cx) - half
                    if a < 1, ex >= 0, ex < r, py < r {
                        let d = ((ex - r) * (ex - r) + (py - r) * (py - r)).squareRoot()
                        a = max(a, min(max(d - r + 0.5, 0), 1))
                    }
                    let alpha = a * bodyAlpha
                    guard let row, alpha > 0 else {
                        pixels[y * w + x] = UInt32(alpha * 255) << 24
                        continue
                    }
                    // The blur through glass tinted 35% black, under black at the row's shade, with
                    // the rim along the edge inside.
                    let under = backdrop.color(x: px, y: py)
                    let keep = 0.65 * (1 - row.shade)
                    let rim = sd < 0.5 ? min(max(sd + 1.5 * scale + 0.5, 0), 1) * row.rim : 0
                    let light = 255 * rim, through = keep * (1 - rim), k = glass * alpha
                    let red = (Double(under.0) * through + light) * k, green = (Double(under.1) * through + light) * k
                    let blue = (Double(under.2) * through + light) * k
                    pixels[y * w + x] = UInt32(alpha * 255) << 24 | UInt32(min(red, 255)) << 16 | UInt32(min(green, 255)) << 8
                        | UInt32(min(blue, 255))
                }
            }
            if glass > 0 {
                glassBody = Array(UnsafeBufferPointer(start: pixels, count: rows * w))
                glassKey = key
            } else {
                glassKey = nil
                glassBody = []
            }
        }
        let aura = presenceRows, lighted = max(lit, aura)
        if lighted > rows { (pixels + rows * w).update(repeating: 0, count: (lighted - rows) * w) }
        if lit > rows { drawGlow(now: now, rows: lit) }
        if aura > 0 { drawPresence(rows: aura) }
        drawWings(now: now)
        if openness > 0.35 {
            let target = expandedSize, drawn = drawnSize ?? target
            let resizing = max(abs(drawn.width - target.width), abs(drawn.height - target.height))
            let alpha = min(1, (openness - 0.35) / 0.65) * bodyAlpha * max(0, 1 - resizing / 24)
            switch isOpen ? nil : peek {
            case .done(let notice): drawPeek(notice, alpha: alpha, now: now)
            case .permission(let notice): drawPermission(notice, alpha: alpha, now: now)
            case .question(let notice): drawQuestion(notice, alpha: alpha, now: now)
            case .chat(let item): drawChat(item, alpha: alpha, now: now)
            case nil: drawOpen(alpha: alpha)
            }
        }
        present(rows: max(rows, lighted))
    }

    /// The left wing from the pill's left end, the right wing to its right end, as the Mac's
    /// `closedHeader` lays them out on each side of the camera.
    private func drawWings(now: Date) {
        let left = Double(windowWidth) / 2 / scale - width / 2 + Self.inset
        let right = Double(windowWidth) / 2 / scale + width / 2 - Self.inset
        let wings = bodyAlpha * max(0, 1 - openness * 2.5) * jellyContent
        guard wings > 0 else { return }
        for gone in leaving {
            opacity = gone.alpha * wings
            draw(gone.item.part, at: (gone.onRight ? right : left) + gone.offset, width: Double(gone.item.width), now: now)
        }
        guard let layout else { return }
        for placed in Self.placed(layout) {
            opacity = (entering[placed.item.id] ?? 1) * wings
            draw(placed.item.part, at: (placed.onRight ? right : left) + placed.offset, width: Double(placed.item.width), now: now)
        }
        opacity = 1
    }

    static let white = (255.0, 255.0, 255.0)
    /// The Mac's `NotchPalette`: colour in the notch means a state, never an agent.
    static let waiting = (255.0, 188.7, 61.2)
    static let danger = (255.0, 84.15, 76.5)
    static let done = (81.6, 214.2, 127.5)

    /// A working agent's colour, its glow's (`glowColors`).
    static func tone(_ agent: ClosedWingAgent) -> (Double, Double, Double) { glowColors(agent).glow }

    private func draw(_ part: ClosedWingPart, at x: Double, width: Double, now: Date) {
        let mid = Self.pillHeight / 2
        switch part {
        case .icons(let agent, _, _), .mark(let agent, _):
            // The Mac's 12 pt logo.
            draw(AgentIcon.of(agent), x: x + 6, y: mid, size: 12)
        case .dot(let active):
            dot(x: x + width / 2, y: mid, radius: 3, rgb: Self.white, alpha: active ? 0.9 : 0.4)
        case .label(let label, let strong, let tone, _):
            // Text 6 in from each end, as the Mac's label pads it.
            let ink = strong ? 0.85 : 0.7
            let shown = opacity
            if let old = oldLabel {
                opacity = shown * old.alpha
                text(old.text, .ui(.medium), size: 10, x: x + 6, clip: width - 6, y: mid, rgb: Self.white, alpha: ink)
            }
            opacity = shown * labelIn
            text(label, .ui(.medium), size: 10, x: x + 6, clip: width - 6, y: mid, rgb: Self.white, alpha: ink)
            opacity = shown
            if let wipe { streak(over: x, width: width, y: mid, progress: wipe, rgb: Self.tone(tone)) }
        case .doneText:
            text("Done", .ui(.medium), size: 10, x: x, clip: width, y: mid, rgb: Self.done, alpha: 1)
        case .check:
            ring(x: x + width / 2, y: mid, radius: 6.5, rgb: Self.done)
            text("\u{2713}", .ui(.semibold), size: 9, x: x + 3.5, clip: width, y: mid, rgb: Self.done, alpha: 1)
        case .time(let start, _, _):
            if let start {
                let label = Self.elapsed(now.timeIntervalSince(start))
                let w = Double(WinText.width(label, .mono, size: 9))
                text(label, .mono, size: 9, x: x + width - w, clip: w + 1, y: mid, rgb: Self.white, alpha: 0.6)
            }
        case .duration(let label):
            text(label, .mono, size: 9, x: x, clip: width + 1, y: mid, rgb: Self.white, alpha: 0.6)
        case .spinner:
            spinner(x: x + width / 2, y: mid, now: now)
        case .answer, .needsOK:
            text(part == .needsOK ? "Needs OK" : "Answer", .ui(.semibold), size: 10, x: x, clip: width + 1, y: mid,
                 rgb: Self.waiting, alpha: 1)
        case .geminiMark:
            // The small Gemini icon at the outer end of Claude's wing when all three work.
            draw(AgentIcon.of(.gemini), x: x + width / 2, y: mid, size: width)
        case .locked:
            text("Locked", .ui(.semibold), size: 10, x: x + 18, clip: width - 18, y: mid, rgb: Self.white, alpha: 0.85)
        default:
            break
        }
    }

    /// The Mac's `ClosedElapsedLabel`: "4s", then "1m 05s".
    static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return s < 60 ? "\(s)s" : "\(s / 60)m \(String(format: "%02d", s % 60))s"
    }

    // MARK: Pixels (DIP coordinates in, pixels out)

    func text(_ string: String, _ face: WinText.Face, size: Double, x: Double, clip: Double, y: Double,
                      rgb: (Double, Double, Double), alpha: Double) {
        let mask = WinText.mask(string, face, size: size)
        let px = Int((x * scale).rounded()) - 1
        let py = Int((y * scale).rounded()) - mask.height / 2
        let limit = Int(((x + clip) * scale).rounded())
        let (left, right) = bodyEdges()
        for j in 0..<mask.height {
            let yy = py + j
            guard yy >= 0, yy < bodyBottom else { continue }
            for i in 0..<mask.width {
                let xx = px + i
                guard xx >= left, xx < right, xx < limit else { continue }
                let c = Double(mask.coverage[j * mask.width + i]) / 255 * alpha * opacity
                if c > 0 { lay(xx, yy, rgb: rgb, coverage: c) }
            }
        }
    }

    /// A 22 pt band, clear at its ends and the agent's colour at 0.9 in its middle, screened over
    /// the label's capsule from before its left end to past its right one, eased in and out.
    private func streak(over x: Double, width: Double, y: Double, progress: Double, rgb: (Double, Double, Double)) {
        let eased = progress < 0.5 ? 2 * progress * progress : 1 - pow(-2 * progress + 2, 2) / 2
        let centre = (x - 22 + eased * (width + 44) + 11) * scale
        let half = 8.5 * scale, top = y * scale - half, bottom = y * scale + half
        let x0 = x * scale, x1 = (x + width) * scale
        let (left, right) = bodyEdges()
        // The body springing out or shrinking away can leave the label outside it.
        let from = max(left, Int(x0)), to = min(right, Int(x1))
        guard from < to else { return }
        for yy in max(0, Int(top))...min(height - 1, Int(bottom)) {
            for xx in from..<to {
                let px = Double(xx) + 0.5, py = Double(yy) + 0.5
                // The capsule's round ends.
                let ex = max(x0 + half - px, px - (x1 - half), 0)
                guard ex * ex + (py - y * scale) * (py - y * scale) <= half * half else { continue }
                let c = max(0, 1 - abs(px - centre) / (11 * scale)) * 0.9 * opacity
                if c > 0 { screen(xx, yy, rgb: rgb, coverage: c) }
            }
        }
    }

    func dot(x: Double, y: Double, radius: Double, rgb: (Double, Double, Double), alpha: Double) {
        shape(x: x, y: y, reach: radius, rgb: rgb) { d in min(max(radius * self.scale - d + 0.5, 0), 1) * alpha }
    }

    func ring(x: Double, y: Double, radius: Double, rgb: (Double, Double, Double)) {
        shape(x: x, y: y, reach: radius + 1, rgb: rgb) { d in
            min(max(0.75 * self.scale - abs(d - radius * self.scale) + 0.5, 0), 1)
        }
    }

    /// Eight dots round a circle, brighter toward the head, a turn a second on the wall clock.
    private func spinner(x: Double, y: Double, now: Date) {
        let phase = now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
        for i in 0..<8 {
            let angle = Double(i) / 8 * 2 * .pi
            let age = (phase - Double(i) / 8 + 1).truncatingRemainder(dividingBy: 1)
            dot(x: x + 3.2 * cos(angle), y: y + 3.2 * sin(angle), radius: 0.9, rgb: Self.white, alpha: 0.25 + 0.6 * (1 - age))
        }
    }

    func shape(x: Double, y: Double, reach: Double, rgb: (Double, Double, Double) = Pill.white,
                       coverage: (Double) -> Double) {
        let cx = x * scale, cy = y * scale, r = reach * scale + 1
        let (left, right) = bodyEdges()
        let top = max(0, Int(cy - r)), last = min(bodyBottom - 1, Int(cy + r))
        let from = max(left, Int(cx - r)), to = min(right, Int(cx + r) + 1)
        guard top <= last, from < to else { return }
        for yy in top...last {
            for xx in from..<to {
                let d = ((Double(xx) + 0.5 - cx) * (Double(xx) + 0.5 - cx) + (Double(yy) + 0.5 - cy) * (Double(yy) + 0.5 - cy)).squareRoot()
                let c = coverage(d) * opacity
                if c > 0 { lay(xx, yy, rgb: rgb, coverage: c) }
            }
        }
    }

    func bodyEdges() -> (Int, Int) {
        let half = shape.width * scale / 2, cx = Double(windowWidth) / 2
        return (max(0, Int(cx - half)), min(windowWidth, Int(cx + half)))
    }

    /// The first row under the body: nothing is drawn past it.
    var bodyBottom: Int { min(height, Int(shape.height * scale)) }

    /// The rows the body covers now, its breath and the open spring's overshoot included.
    var usedRows: Int { min(height, Int(shape.height * scale) + 2) }

    /// The mean colour drawn over `rows` rows from `top`, between window pixels `left` and `right`.
    func shown(left: Int, right: Int, top: Int, rows: Int) -> (UInt8, UInt8, UInt8) {
        var sum = (0, 0, 0), count = 0
        for y in max(0, top)..<min(height, top + rows) {
            for x in max(0, left)..<min(windowWidth, right) {
                let p = pixels[y * windowWidth + x]
                sum = (sum.0 + Int(p >> 16 & 0xFF), sum.1 + Int(p >> 8 & 0xFF), sum.2 + Int(p & 0xFF))
                count += 1
            }
        }
        guard count > 0 else { return (0, 0, 0) }
        return (UInt8(sum.0 / count), UInt8(sum.1 / count), UInt8(sum.2 / count))
    }

    /// A colour over the premultiplied pixel at (x, y).
    func lay(_ x: Int, _ y: Int, rgb: (Double, Double, Double), coverage c: Double) {
        if let clipRows, !clipRows.contains(y) { return }
        let p = pixels[y * windowWidth + x]
        let a = Double(p >> 24) / 255
        let b0 = Double(p & 0xFF), g0 = Double((p >> 8) & 0xFF), r0 = Double((p >> 16) & 0xFF)
        let na = c + a * (1 - c)
        let r = rgb.0 * c + r0 * (1 - c), g = rgb.1 * c + g0 * (1 - c), b = rgb.2 * c + b0 * (1 - c)
        pixels[y * windowWidth + x] = UInt32(min(na, 1) * 255) << 24 | UInt32(min(r, 255)) << 16 | UInt32(min(g, 255)) << 8 | UInt32(min(b, 255))
    }

    /// A premultiplied colour over the premultiplied pixel at (x, y).
    func blend(_ x: Int, _ y: Int, r: Double, g: Double, b: Double, a: Double) {
        if let clipRows, !clipRows.contains(y) { return }
        let p = pixels[y * windowWidth + x]
        let keep = 1 - a
        let na = a * 255 + Double(p >> 24) * keep
        let nr = r + Double((p >> 16) & 0xFF) * keep, ng = g + Double((p >> 8) & 0xFF) * keep, nb = b + Double(p & 0xFF) * keep
        pixels[y * windowWidth + x] = UInt32(min(na, 255)) << 24 | UInt32(min(nr, 255)) << 16 | UInt32(min(ng, 255)) << 8 | UInt32(min(nb, 255))
    }

    /// The Mac's screen blend: brightens, never darkens, white stays white.
    func screen(_ x: Int, _ y: Int, rgb: (Double, Double, Double), coverage c: Double) {
        if let clipRows, !clipRows.contains(y) { return }
        let p = pixels[y * windowWidth + x]
        let b0 = Double(p & 0xFF), g0 = Double((p >> 8) & 0xFF), r0 = Double((p >> 16) & 0xFF)
        func mix(_ base: Double, _ add: Double) -> UInt32 { UInt32(min(255, base + add * c * (1 - base / 255))) }
        pixels[y * windowWidth + x] = (p & 0xFF00_0000) | mix(r0, rgb.0) << 16 | mix(g0, rgb.1) << 8 | mix(b0, rgb.2)
    }

    // MARK: Parts that spring in

    enum PopStyle { case scale, rise }

    /// SwiftUI's `spring(response:dampingFraction:)` from 0 to 1, `t` seconds in.
    static func spring(_ t: Double, response: Double, damping: Double) -> Double {
        guard t > 0 else { return 0 }
        let w0 = 2 * Double.pi / response, decay = damping * w0
        let wd = w0 * (1 - damping * damping).squareRoot()
        return 1 - exp(-decay * t) * (cos(wd * t) + decay / wd * sin(wd * t))
    }

    /// Where a part is on its way in: its alpha, and the scale and move that put it there
    /// (`X = scale·x + x`, `Y = scale·y + y`, DIPs); nil before it starts, settled after 1 s.
    struct Pop {
        var alpha: Double
        var scale = 1.0
        var x = 0.0, y = 0.0
        var settled: Bool { scale == 1 && x == 0 && y == 0 }
    }

    /// The Mac's `PopIn`: a part springs in `delay` after its dropdown came (response 0.3 s,
    /// damping 0.6), from 85% of its size about its top's middle, or (`rise`) from 6 pt lower,
    /// fading in as it goes; with Motion still, a 0.12 s fade.
    static func pop(_ style: PopStyle = .scale, age: Double, delay: Double = 0, alpha: Double,
                    box: (x: Double, y: Double, w: Double, h: Double)) -> Pop? {
        if Motion.still {
            let u = min(1, max(0, age) / 0.12)
            return Pop(alpha: alpha * (1 - (1 - u) * (1 - u)))
        }
        let t = age - delay
        guard t > 0 else { return nil }
        guard t < 1 else { return Pop(alpha: alpha) }
        let p = spring(t, response: 0.3, damping: 0.6)
        switch style {
        case .scale:
            let k = 0.85 + 0.15 * p, ax = box.x + box.w / 2, ay = box.y
            return Pop(alpha: alpha * min(1, p), scale: k, x: ax * (1 - k), y: ay * (1 - k))
        case .rise:
            return Pop(alpha: alpha * min(1, p), y: 6 * (1 - p))
        }
    }

    /// Draws a part as `pop` has it; `box` holds what `draw` paints.
    func popIn(_ style: PopStyle = .scale, age: Double, delay: Double = 0, alpha: Double,
               box: (x: Double, y: Double, w: Double, h: Double), draw: () -> Void) {
        guard let pop = Self.pop(style, age: age, delay: delay, alpha: alpha, box: box) else { return }
        layer(box: box, pop, draw: draw)
    }

    /// Paints `draw` aside, then lays it in moved as `pop` says, each pixel sampled back from
    /// the part between its four nearest. A settled part is painted in place.
    func layer(box: (x: Double, y: Double, w: Double, h: Double), _ pop: Pop, draw: () -> Void) {
        guard !pop.settled else { opacity = pop.alpha; draw(); return }
        let k = pop.scale, alpha = pop.alpha
        guard alpha > 0, k > 0, let scratch else { return }
        let s = scale, w = windowWidth, shown = opacity
        let x0 = max(0, Int((box.x * s).rounded(.down)) - 2), x1 = min(w, Int(((box.x + box.w) * s).rounded(.up)) + 2)
        let y0 = max(0, Int((box.y * s).rounded(.down)) - 2), y1 = min(height, Int(((box.y + box.h) * s).rounded(.up)) + 2)
        guard x0 < x1, y0 < y1 else { return }
        for y in y0..<y1 { (scratch + y * w + x0).update(repeating: 0, count: x1 - x0) }
        let main = pixels
        pixels = scratch
        opacity = 1
        draw()
        pixels = main
        opacity = shown

        let tx = pop.x * s, ty = pop.y * s
        let (left, right) = bodyEdges()
        let from = max(left, Int(Double(x0) * k + tx)), to = min(right, Int((Double(x1) * k + tx).rounded(.up)))
        let top = max(0, Int(Double(y0) * k + ty)), bottom = min(bodyBottom, Int((Double(y1) * k + ty).rounded(.up)))
        guard from < to, top < bottom else { return }
        func texel(_ x: Int, _ y: Int) -> UInt32 {
            x >= x0 && x < x1 && y >= y0 && y < y1 ? scratch[y * w + x] : 0
        }
        for yy in top..<bottom {
            let sy = (Double(yy) + 0.5 - ty) / k - 0.5
            let fy = sy.rounded(.down), vy = sy - fy, iy = Int(fy)
            for xx in from..<to {
                let sx = (Double(xx) + 0.5 - tx) / k - 0.5
                let fx = sx.rounded(.down), vx = sx - fx, ix = Int(fx)
                var r = 0.0, g = 0.0, b = 0.0, a = 0.0
                func add(_ t: UInt32, _ weight: Double) {
                    guard t != 0, weight > 0 else { return }
                    a += Double(t >> 24) * weight
                    r += Double((t >> 16) & 0xFF) * weight
                    g += Double((t >> 8) & 0xFF) * weight
                    b += Double(t & 0xFF) * weight
                }
                add(texel(ix, iy), (1 - vx) * (1 - vy))
                add(texel(ix + 1, iy), vx * (1 - vy))
                add(texel(ix, iy + 1), (1 - vx) * vy)
                add(texel(ix + 1, iy + 1), vx * vy)
                guard a > 0 else { continue }
                blend(xx, yy, r: r * alpha, g: g * alpha, b: b * alpha, a: a / 255 * alpha)
            }
        }
    }

    /// Only the rows in use go to the screen: the window is as tall as the body.
    private func present(rows: Int, opacity: BYTE = 255) {
        var origin = POINT(x: LONG(windowLeft), y: LONG(windowTop))
        var size = SIZE(cx: LONG(windowWidth), cy: LONG(max(1, rows)))
        var source = POINT(x: 0, y: 0)
        var blend = BLENDFUNCTION(BlendOp: BYTE(AC_SRC_OVER), BlendFlags: 0, SourceConstantAlpha: opacity, AlphaFormat: BYTE(AC_SRC_ALPHA))
        UpdateLayeredWindow(hwnd, screenDC, &origin, &size, memDC, &source, 0, &blend, DWORD(ULW_ALPHA))
    }
}
