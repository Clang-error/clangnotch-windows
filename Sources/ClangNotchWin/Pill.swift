import Foundation
import WinSDK


/// Gray coverage of a string drawn by GDI, white on black, so it can be laid on the pill in
/// any colour and opacity.
struct TextMask {
    var width = 0
    var height = 0
    var coverage: [UInt8] = []

    init() {}

    init(_ text: String, font: HFONT?) {
        let screen = GetDC(nil)
        defer { ReleaseDC(nil, screen) }
        guard let dc = CreateCompatibleDC(screen) else { return }
        defer { DeleteDC(dc) }
        let old = SelectObject(dc, font)
        var size = SIZE()
        let wide = Array(text.utf16)
        GetTextExtentPoint32W(dc, wide, Int32(wide.count), &size)
        width = Int(size.cx) + 2
        height = Int(size.cy)
        guard width > 2, height > 0, let (bitmap, bits) = Pill.dib(dc: screen, width: width, height: height) else {
            SelectObject(dc, old); return
        }
        let oldBitmap = SelectObject(dc, bitmap)
        SelectObject(dc, font)
        SetBkMode(dc, Int32(TRANSPARENT))
        SetTextColor(dc, 0x00FF_FFFF)
        TextOutW(dc, 1, 0, wide, Int32(wide.count))
        GdiFlush()
        let pixels = bits.assumingMemoryBound(to: UInt8.self)
        coverage = (0..<(width * height)).map { pixels[$0 * 4 + 1] }
        SelectObject(dc, oldBitmap)
        SelectObject(dc, old)
        DeleteObject(bitmap)
    }
}

/// The black pill hanging from the top edge of the primary display, drawing the shared
/// `ClosedWingLayout` as the Mac's closed notch draws its wings, with no camera between them.
/// One layered window as wide as the pill can get; the pill is drawn into it, so a width change
/// never moves a window.
final class Pill {
    let scale = WinText.scale
    let windowWidth: Int
    let height: Int
    private let ear: Int
    private(set) var hwnd: HWND?
    private var screenDC: HDC?
    private var memDC: HDC?
    private var pixels: UnsafeMutablePointer<UInt32>!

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

    // What is drawn, and its fade.
    private var shown: ClosedWingLayout?
    private var wanted: ClosedWingLayout?
    private var opacity = 1.0

    init() {
        height = Int((Self.pillHeight * scale).rounded())
        ear = Int((6 * scale).rounded())
        windowWidth = Int((720 * scale).rounded())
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
        className.withUnsafeBufferPointer { name in
            wc.lpszClassName = name.baseAddress
            RegisterClassExW(&wc)
            let exStyle: DWORD = 0x0008_0000 /* LAYERED */ | 0x0000_0020 /* TRANSPARENT */
                | 0x0000_0008 /* TOPMOST */ | 0x0000_0080 /* TOOLWINDOW */ | 0x0800_0000 /* NOACTIVATE */
            let x = (Int(GetSystemMetrics(SM_CXSCREEN)) - windowWidth) / 2
            hwnd = CreateWindowExW(exStyle, name.baseAddress, name.baseAddress, 0x8000_0000 /* POPUP */,
                                   Int32(x), 0, Int32(windowWidth), Int32(height), nil, nil, instance, nil)
        }
        screenDC = GetDC(nil)
        memDC = CreateCompatibleDC(screenDC)
        guard let (bitmap, bits) = Pill.dib(dc: screenDC, width: windowWidth, height: height) else { return }
        pixels = bits.assumingMemoryBound(to: UInt32.self)
        SelectObject(memDC, bitmap)
        ShowWindow(hwnd, SW_SHOWNOACTIVATE)
        render(now: Date())
    }

    // MARK: State

    /// A layout with nothing in it folds the pill back to its idle width.
    func show(_ layout: ClosedWingLayout, now: Date) {
        let next = layout.hasAnyContent ? layout : nil
        wanted = next
        if shown == nil, let next { shown = next; opacity = 0 }
        targetWidth = next.map { Self.inset * 2 + Self.middle + Double($0.wingWidth) * 2 } ?? Self.idleWidth
    }

    private var changing: Bool { !Pill.sameParts(wanted, shown) }

    var isAnimating: Bool {
        abs(width - targetWidth) > 0.05 || abs(velocity) > 0.05 || changing || opacity < 1
    }

    /// The spinner turns on the wall clock, so it needs frames even while nothing else moves.
    var hasSpinner: Bool {
        shown.map { ($0.left + $0.right).contains { $0.part == .spinner } } ?? false
    }

    private static func sameParts(_ a: ClosedWingLayout?, _ b: ClosedWingLayout?) -> Bool {
        a?.left == b?.left && a?.right == b?.right
    }

    /// One frame of motion: the width springs (response 0.45 s, damping 0.72, the Mac notch's
    /// open spring), the old wings fade out before the new ones fade in.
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
        if changing {
            opacity -= dt / 0.12
            if opacity <= 0 { opacity = 0; shown = wanted }
        } else if opacity < 1 {
            opacity = min(1, opacity + dt / 0.18)
        }
        render(now: now)
    }

    // MARK: Drawing

    private func render(now: Date) {
        guard let pixels else { return }
        let w = windowWidth, h = Double(height)
        let half = width * scale / 2, cx = Double(w) / 2, radius = 14 * scale, r = Double(ear)
        for y in 0..<height {
            let py = Double(y) + 0.5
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
                pixels[y * w + x] = UInt32(a * 255) << 24
            }
        }
        if let shown, opacity > 0 { drawWings(shown, now: now) }
        present()
    }

    /// The left wing from the pill's left end, the right wing to its right end, as the Mac's
    /// `closedHeader` lays them out on each side of the camera.
    private func drawWings(_ layout: ClosedWingLayout, now: Date) {
        let left = Double(windowWidth) / 2 / scale - width / 2 + Self.inset
        let right = Double(windowWidth) / 2 / scale + width / 2 - Self.inset
        var x = left + Double(layout.leftEdgePadding)
        for item in layout.left {
            draw(item.part, at: x, width: Double(item.width), now: now)
            x += Double(item.width) + Double(ClosedWingLayout.leftSpacing)
        }
        x = right - Double(layout.rightTrailingPadding) - Double(layout.rightWidth)
        for item in layout.right {
            draw(item.part, at: x, width: Double(item.width), now: now)
            x += Double(item.width) + Double(layout.rightSpacing)
        }
    }

    private static let white = (255.0, 255.0, 255.0)
    private static let doneBlue = (64.0, 140.0, 255.0)

    private static func tone(_ agent: ClosedWingAgent) -> (Double, Double, Double) {
        switch agent {
        case .claude: return (230, 102, 26)
        case .codex: return (51, 128, 255)
        case .gemini: return (140, 120, 255)
        }
    }

    private func draw(_ part: ClosedWingPart, at x: Double, width: Double, now: Date) {
        let mid = Self.pillHeight / 2
        switch part {
        case .icons(let agent, _, _), .mark(let agent, _):
            dot(x: x + 6, y: mid, radius: 4.5, rgb: Self.tone(agent), alpha: 1)
        case .dot(let active):
            dot(x: x + width / 2, y: mid, radius: 3, rgb: Self.white, alpha: active ? 0.9 : 0.4)
        case .label(let label, let strong, _, _):
            text(label, .ui(.medium), size: 10, x: x, clip: width, y: mid, rgb: Self.white, alpha: strong ? 0.85 : 0.7)
        case .doneText:
            text("Done", .ui(.medium), size: 10, x: x, clip: width, y: mid, rgb: Self.doneBlue, alpha: 1)
        case .check:
            ring(x: x + width / 2, y: mid, radius: 6.5, rgb: Self.doneBlue)
            text("\u{2713}", .ui(.semibold), size: 9, x: x + 3.5, clip: width, y: mid, rgb: Self.doneBlue, alpha: 1)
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
            let label = part == .needsOK ? "Needs OK" : "Answer"
            text(label, .ui(.semibold), size: 9, x: x + 4, clip: width - 4, y: mid, rgb: Self.white, alpha: 0.9)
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

    private func text(_ string: String, _ face: WinText.Face, size: Double, x: Double, clip: Double, y: Double,
                      rgb: (Double, Double, Double), alpha: Double) {
        let mask = WinText.mask(string, face, size: size)
        let px = Int((x * scale).rounded()) - 1
        let py = Int((y * scale).rounded()) - mask.height / 2
        let limit = Int(((x + clip) * scale).rounded())
        let (left, right) = bodyEdges()
        for j in 0..<mask.height {
            let yy = py + j
            guard yy >= 0, yy < height else { continue }
            for i in 0..<mask.width {
                let xx = px + i
                guard xx >= left, xx < right, xx < limit else { continue }
                let c = Double(mask.coverage[j * mask.width + i]) / 255 * alpha * opacity
                if c > 0 { lay(xx, yy, rgb: rgb, coverage: c) }
            }
        }
    }

    private func dot(x: Double, y: Double, radius: Double, rgb: (Double, Double, Double), alpha: Double) {
        shape(x: x, y: y, reach: radius, rgb: rgb) { d in min(max(radius * self.scale - d + 0.5, 0), 1) * alpha }
    }

    private func ring(x: Double, y: Double, radius: Double, rgb: (Double, Double, Double)) {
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

    private func shape(x: Double, y: Double, reach: Double, rgb: (Double, Double, Double) = Pill.white,
                       coverage: (Double) -> Double) {
        let cx = x * scale, cy = y * scale, r = reach * scale + 1
        let (left, right) = bodyEdges()
        for yy in max(0, Int(cy - r))...min(height - 1, Int(cy + r)) {
            for xx in max(left, Int(cx - r))...min(right - 1, Int(cx + r)) {
                let d = ((Double(xx) + 0.5 - cx) * (Double(xx) + 0.5 - cx) + (Double(yy) + 0.5 - cy) * (Double(yy) + 0.5 - cy)).squareRoot()
                let c = coverage(d) * opacity
                if c > 0 { lay(xx, yy, rgb: rgb, coverage: c) }
            }
        }
    }

    private func bodyEdges() -> (Int, Int) {
        let half = width * scale / 2, cx = Double(windowWidth) / 2
        return (max(0, Int(cx - half)), min(windowWidth, Int(cx + half)))
    }

    /// A colour over the premultiplied pixel at (x, y).
    private func lay(_ x: Int, _ y: Int, rgb: (Double, Double, Double), coverage c: Double) {
        let p = pixels[y * windowWidth + x]
        let a = Double(p >> 24) / 255
        let b0 = Double(p & 0xFF), g0 = Double((p >> 8) & 0xFF), r0 = Double((p >> 16) & 0xFF)
        let na = c + a * (1 - c)
        let r = rgb.0 * c + r0 * (1 - c), g = rgb.1 * c + g0 * (1 - c), b = rgb.2 * c + b0 * (1 - c)
        pixels[y * windowWidth + x] = UInt32(min(na, 1) * 255) << 24 | UInt32(min(r, 255)) << 16 | UInt32(min(g, 255)) << 8 | UInt32(min(b, 255))
    }

    private func present() {
        var origin = POINT(x: LONG((Int(GetSystemMetrics(SM_CXSCREEN)) - windowWidth) / 2), y: 0)
        var size = SIZE(cx: LONG(windowWidth), cy: LONG(height))
        var source = POINT(x: 0, y: 0)
        var blend = BLENDFUNCTION(BlendOp: BYTE(AC_SRC_OVER), BlendFlags: 0, SourceConstantAlpha: 255, AlphaFormat: BYTE(AC_SRC_ALPHA))
        UpdateLayeredWindow(hwnd, screenDC, &origin, &size, memDC, &source, 0, &blend, DWORD(ULW_ALPHA))
    }
}
