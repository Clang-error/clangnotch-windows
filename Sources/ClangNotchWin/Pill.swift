import Foundation
import WinSDK

/// What the pill shows: nothing, or a label with the time the turn has run.
struct AgentActivity: Equatable {
    var label: String
    var since: Date
}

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

/// The black pill hanging from the top edge of the primary display. One layered window as
/// wide as the pill can get; the pill is drawn into it, so a width change never moves a window.
final class Pill {
    let scale: Double
    let windowWidth: Int
    let height: Int
    let ear: Int
    private(set) var hwnd: HWND?
    private var screenDC: HDC?
    private var memDC: HDC?
    private var bitmap: HBITMAP?
    private var pixels: UnsafeMutablePointer<UInt32>!
    private var font: HFONT?
    private var smallFont: HFONT?

    // Width spring, in pixels.
    private(set) var width: Double
    private var velocity = 0.0
    var targetWidth: Double

    // What is drawn, and its fade.
    private var shown: AgentActivity?
    private var label = TextMask()
    private var elapsedText = ""
    private var elapsed = TextMask()
    private var opacity = 1.0
    private var wanted: AgentActivity?

    var idleWidth: Double { 120 * scale }

    init() {
        scale = Double(GetDpiForSystem()) / 96
        height = Int((32 * scale).rounded())
        ear = Int((7 * scale).rounded())
        windowWidth = Int((640 * scale).rounded())
        width = 120 * scale
        targetWidth = width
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
        self.bitmap = bitmap
        pixels = bits.assumingMemoryBound(to: UInt32.self)
        SelectObject(memDC, bitmap)
        let face = Array("Segoe UI".utf16) + [0]
        font = CreateFontW(-Int32((13 * scale).rounded()), 0, 0, 0, 600, 0, 0, 0, DWORD(DEFAULT_CHARSET), 0, 0,
                           DWORD(ANTIALIASED_QUALITY), 0, face)
        smallFont = CreateFontW(-Int32((12 * scale).rounded()), 0, 0, 0, 400, 0, 0, 0, DWORD(DEFAULT_CHARSET), 0, 0,
                                DWORD(ANTIALIASED_QUALITY), 0, face)
        ShowWindow(hwnd, SW_SHOWNOACTIVATE)
        render()
    }

    // MARK: State

    func show(_ activity: AgentActivity?, now: Date) {
        wanted = activity
        if activity?.label != shown?.label { opacity = shown == nil ? 0 : opacity }
        if shown == nil, let activity { swap(to: activity) }
        updateElapsed(now: now)
        targetWidth = desiredWidth(for: wanted)
    }

    private func swap(to activity: AgentActivity?) {
        shown = activity
        label = activity.map { TextMask($0.label, font: font) } ?? TextMask()
        elapsedText = ""
    }

    private func updateElapsed(now: Date) {
        guard let since = shown?.since else { return }
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        let text = seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(String(format: "%02d", seconds % 60))s"
        if text != elapsedText {
            elapsedText = text
            elapsed = TextMask(text, font: smallFont)
        }
    }

    private var pad: Double { 14 * scale }
    private var dot: Double { 8 * scale }

    private func desiredWidth(for activity: AgentActivity?) -> Double {
        guard let activity else { return idleWidth }
        let text = TextMask(activity.label, font: font)
        let time = TextMask("0m 00s", font: smallFont)
        return max(200 * scale, pad + dot + 8 * scale + Double(text.width) + 14 * scale + Double(time.width) + pad)
    }

    var isAnimating: Bool {
        abs(width - targetWidth) > 0.3 || abs(velocity) > 0.3 || wanted?.label != shown?.label || opacity < 1
    }

    /// One frame of motion: the width springs (response 0.45 s, damping 0.72, the Mac notch's
    /// open spring), the old content fades out before the new one fades in.
    func step(_ dt: Double) {
        let k = pow(2 * Double.pi / 0.45, 2)
        let c = 2 * 0.72 * k.squareRoot()
        var remaining = dt
        while remaining > 0 {
            let h = min(remaining, 1.0 / 240)
            velocity += (-k * (width - targetWidth) - c * velocity) * h
            width += velocity * h
            remaining -= h
        }
        if wanted?.label != shown?.label {
            opacity -= dt / 0.12
            if opacity <= 0 { opacity = 0; swap(to: wanted) }
        } else if opacity < 1 {
            opacity = min(1, opacity + dt / 0.18)
        }
        render()
    }

    // MARK: Drawing

    private func render() {
        guard let pixels else { return }
        let w = windowWidth, h = Double(height)
        let half = width / 2, cx = Double(w) / 2, radius = 12 * scale, r = Double(ear)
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
        if shown != nil, opacity > 0 {
            let left = Int(cx - half + pad)
            let mid = height / 2
            blend(circleAt: (Double(left) + dot / 2, Double(mid)), radius: dot / 2, rgb: (230, 102, 26), alpha: opacity)
            blend(label, x: left + Int(dot + 8 * scale), y: mid - label.height / 2, gray: 1, alpha: opacity)
            blend(elapsed, x: Int(cx + half - pad) - elapsed.width, y: mid - elapsed.height / 2, gray: 0.6, alpha: opacity)
        }
        present()
    }

    private func blend(_ mask: TextMask, x: Int, y: Int, gray: Double, alpha: Double) {
        let left = Int(Double(windowWidth) / 2 - width / 2), right = Int(Double(windowWidth) / 2 + width / 2)
        for j in 0..<mask.height {
            let yy = y + j
            guard yy >= 0, yy < height else { continue }
            for i in 0..<mask.width {
                let xx = x + i
                guard xx >= left, xx < right else { continue }
                let c = Double(mask.coverage[j * mask.width + i]) / 255 * alpha
                guard c > 0 else { continue }
                lay(xx, yy, rgb: (gray * 255, gray * 255, gray * 255), coverage: c)
            }
        }
    }

    private func blend(circleAt center: (Double, Double), radius: Double, rgb: (Double, Double, Double), alpha: Double) {
        let x0 = Int(center.0 - radius - 1), x1 = Int(center.0 + radius + 1)
        let y0 = Int(center.1 - radius - 1), y1 = Int(center.1 + radius + 1)
        for y in max(0, y0)...min(height - 1, y1) {
            for x in max(0, x0)...min(windowWidth - 1, x1) {
                let d = ((Double(x) + 0.5 - center.0) * (Double(x) + 0.5 - center.0)
                    + (Double(y) + 0.5 - center.1) * (Double(y) + 0.5 - center.1)).squareRoot()
                let c = min(max(radius - d + 0.5, 0), 1) * alpha
                if c > 0 { lay(x, y, rgb: rgb, coverage: c) }
            }
        }
    }

    /// A colour over the premultiplied pixel at (x, y).
    private func lay(_ x: Int, _ y: Int, rgb: (Double, Double, Double), coverage c: Double) {
        let p = pixels[y * windowWidth + x]
        let a = Double(p >> 24) / 255
        let b0 = Double(p & 0xFF), g0 = Double((p >> 8) & 0xFF), r0 = Double((p >> 16) & 0xFF)
        let na = c + a * (1 - c)
        let r = rgb.0 * c + r0 * (1 - c), g = rgb.1 * c + g0 * (1 - c), b = rgb.2 * c + b0 * (1 - c)
        pixels[y * windowWidth + x] = UInt32(na * 255) << 24 | UInt32(r) << 16 | UInt32(g) << 8 | UInt32(b)
    }

    private func present() {
        var origin = POINT(x: LONG((Int(GetSystemMetrics(SM_CXSCREEN)) - windowWidth) / 2), y: 0)
        var size = SIZE(cx: LONG(windowWidth), cy: LONG(height))
        var source = POINT(x: 0, y: 0)
        var blend = BLENDFUNCTION(BlendOp: BYTE(AC_SRC_OVER), BlendFlags: 0, SourceConstantAlpha: 255, AlphaFormat: BYTE(AC_SRC_ALPHA))
        UpdateLayeredWindow(hwnd, screenDC, &origin, &size, memDC, &source, 0, &blend, DWORD(ULW_ALPHA))
    }
}
