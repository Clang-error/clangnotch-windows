import Foundation

/// The Mac's activity glow (`NotchGlowLayers`): a 2.5 pt line along the body's outline, its top
/// edge left out, over three soft halos (Core Animation shadows of 8, 16 and 24 pt, each of
/// everything inside it). Closed, a band 45% of the body wide crosses it every 3 s; open, a lit
/// stretch runs along the outline every 5 s. A new tool's name sends a 48 pt streak along it
/// once (`ClosedNotchToolTransitionWipe`), and a surface springing out sends a ripple of the
/// outline out of it (`ClosedNotchJellyRipple`).
extension Pill {
    /// An agent's glow and bright colours, the Mac's `GlowTone.work`.
    static func glowColors(_ agent: ClosedWingAgent) -> (glow: (Double, Double, Double), bright: (Double, Double, Double)) {
        switch agent {
        case .claude: return ((229.5, 102, 25.5), (255, 140.25, 51))
        case .codex: return ((51, 127.5, 255), (127.5, 191.25, 255))
        case .gemini: return ((155.55, 114.75, 204), (198.9, 170.85, 234.6))
        }
    }
    /// How far past the outline the halos reach, in DIPs.
    static let glowReach = 48.0
    /// The streak waits 0.36 s for the wings' resize, then crosses in 0.65 s.
    static let wipeDelay = 0.36
    static let wipeEnd = 0.36 + 0.65
    /// The ripple starts 0.22 s into the spring-out and lasts 0.65 s.
    static let rippleStart = 0.22
    static let rippleLength = 0.65

    /// How far the ripple has gone, 0…1, while it runs.
    private var rippleProgress: Double? {
        guard let age = revealAge, age > Self.rippleStart, age < Self.rippleStart + Self.rippleLength else { return nil }
        return min(1, (age - Self.rippleStart) / 0.62)
    }

    /// The rows the glow lights, the body's included; 0 when it is off.
    var glowRows: Int {
        guard glowAlpha > 0 || toolWipe != nil || rippleProgress != nil, bodyAlpha > 0 else { return 0 }
        return min(height, Int((shape.height + Self.glowReach) * scale) + 1)
    }

    /// Each shadow blurs a 2.5 pt line and the shadows inside it, Gaussian with sigma = its
    /// radius: spreads worked out for a long straight line, peaks matched to the Mac's measured
    /// halo under the band (alpha 0.11, 0.08, 0.05, 0.03 at 1.5, 6, 12, 18 pt).
    private func makeHaloTables() {
        func table(_ halos: [(peak: Double, sigma: Double)]) -> [Double] {
            (0..<Int(Self.glowReach * scale * 4) + 2).map { index in
                let d = Double(index) / 4 / scale
                return 1 - halos.reduce(1.0) { $0 * (1 - $1.peak * exp(-d * d / (2 * $1.sigma * $1.sigma))) }
            }
        }
        haloTable = table([(0.065, 8), (0.031, 16.8), (0.0135, 26)])
        // SwiftUI's shadow(radius: 8) at 0.8.
        wipeHaloTable = table([(0.2, 4)])
        haloScale = scale
    }

    /// The nearest point of an outline (half width H, height Y, bottom corners R, top ears r, in
    /// pixels) to a point `ax` from the middle and `py` down: its distance, and how far along the
    /// outline it is from the top left end, on the left half (the right half mirrors it).
    private static func nearest(_ ax: Double, _ py: Double, H: Double, Y: Double, R: Double, r: Double)
        -> (distance: Double, along: Double) {
        let earLength = Double.pi * r / 2, sideLength = max(0, Y - R - r), cornerLength = Double.pi * R / 2
        let yc = min(max(py, r), Y - R)
        var d = ((ax - H) * (ax - H) + (py - yc) * (py - yc)).squareRoot()
        var along = earLength + yc - r
        let xc = min(max(ax, 0), H - R)
        let db = ((ax - xc) * (ax - xc) + (py - Y) * (py - Y)).squareRoot()
        if db < d { d = db; along = earLength + sideLength + cornerLength + (H - R - xc) }
        if ax > H - R, py > Y - R {
            let vx = ax - (H - R), vy = py - (Y - R)
            let dc = abs((vx * vx + vy * vy).squareRoot() - R)
            if dc < d { d = dc; along = earLength + sideLength + R * atan2(vy, vx) }
        }
        if py < r {
            if ax < H + r {
                let vx = ax - (H + r), vy = py - r
                let de = abs((vx * vx + vy * vy).squareRoot() - r)
                if de < d { d = de; along = r * (-Double.pi / 2 - atan2(vy, vx)) }
            } else {
                let de = ((ax - H - r) * (ax - H - r) + py * py).squareRoot()
                if de < d { d = de; along = 0 }
            }
        }
        return (d, along)
    }

    /// The launch outline's rows, the body's included; 0 when it is off.
    var presenceRows: Int {
        guard presenceAlpha > 0, bodyAlpha > 0 else { return 0 }
        return min(height, Int((shape.height + 22) * scale) + 1)
    }

    /// The Mac's `NotchPresenceLayer` line: 1.2 pt of pale blue along the body's outline, its top
    /// edge left out, over two blue halos (shadows of 7 and 3 pt at 0.6 and 0.95), the halos'
    /// glow going from 0.3 to full as the body breathes out.
    func drawPresence(rows: Int) {
        let s = scale, body = shape
        let H = body.width * s / 2, Y = body.height * s, R = body.bottom * s, r = body.top * s
        let cx = Double(windowWidth) / 2, reach = 22 * s, lineHalf = 0.6 * s
        let lineTone = (191.25, 229.5, 255.0), haloTone = (51.0, 140.25, 255.0)
        let fade = presenceAlpha * bodyAlpha, glow = 0.3 + 0.7 * breath
        // A 1.2 pt line blurred by sigma: its peak, as `drawGlow`'s halos are matched.
        let far = 0.6 * 1.2 / (7 * 2.5066), near = 0.95 * 1.2 / (3 * 2.5066)
        let outer = Int(max(0, cx - H - r - reach))
        for y in 0..<rows {
            let py = Double(y) + 0.5
            for x in outer..<(windowWidth - outer) {
                let ax = abs(Double(x) + 0.5 - cx)
                let d = Self.nearest(ax, py, H: H, Y: Y, R: R, r: r).distance
                guard d < reach else { continue }
                let dp = d / s
                let halo = glow * (1 - (1 - far * exp(-dp * dp / 98)) * (1 - near * exp(-dp * dp / 18)))
                let line = min(max(lineHalf - d + 0.5, 0), 1)
                let a = (line + halo * (1 - line)) * fade
                guard a > 0.002 else { continue }
                let lr = line * fade, hr = halo * (1 - line) * fade
                blend(x, y, r: lineTone.0 * lr + haloTone.0 * hr, g: lineTone.1 * lr + haloTone.1 * hr,
                      b: lineTone.2 * lr + haloTone.2 * hr, a: a)
            }
        }
    }

    func drawGlow(now: Date, rows: Int) {
        if haloScale != scale { makeHaloTables() }
        let s = scale, body = shape
        let H = body.width * s / 2, Y = body.height * s, R = body.bottom * s, r = body.top * s
        let cx = Double(windowWidth) / 2, reach = Self.glowReach * s, lineHalf = 1.25 * s
        let length = 2 * (Double.pi * r / 2 + max(0, Y - R - r) + Double.pi * R / 2 + max(0, H - R))
        let fade = glowAlpha * bodyAlpha

        // Held at the middle of its sweep when Motion is still.
        let clock = Motion.still ? 7.5 : now.timeIntervalSinceReferenceDate
        let tracing = isOpen
        let phase = clock.truncatingRemainder(dividingBy: tracing ? 5 : 3) / (tracing ? 5 : 3)
        // Two agents at work: the first's colour, then the second's, each held over 30% of a sweep.
        let tones = glowWaiting ? [(glow: Self.waiting, bright: Self.waiting)]
            : (glowAgents.isEmpty ? [.claude] : glowAgents).map(Self.glowColors)
        let toward = tones.count > 1 ? min(1, max(0, (phase - 0.3) / 0.4)) : 0
        let glowTone = Self.mix(tones[0].glow, tones[tones.count - 1].glow, toward)
        let glowBright = Self.mix(tones[0].bright, tones[tones.count - 1].bright, toward)
        // Closed: the band's left end, from fully left of the body to fully right of it.
        let bandWidth = 0.45 * 2 * H, bandLeft = cx - H + (phase * 1.45 - 0.45) * 2 * H
        // Open: the lit stretch's centre, as a fraction of the outline.
        let centre = phase * 1.34 - 0.17
        // The streak's left end, eased in and out over its crossing.
        var wipeLeft: Double?
        let wipeWidth = 48 * s
        if let t = toolWipe, t > Self.wipeDelay {
            let p = (t - Self.wipeDelay) / (Self.wipeEnd - Self.wipeDelay)
            let eased = p < 0.5 ? 2 * p * p : 1 - pow(-2 * p + 2, 2) / 2
            wipeLeft = cx - H - wipeWidth + eased * (2 * H + wipeWidth)
        }
        // The ripple: the outline of the settled surface, stretched from 62% by 72% to 108% by
        // 138% from the top while it fades from 0.8 and blurs to 4 pt, eased out.
        var ripple: (H: Double, Y: Double, R: Double, r: Double, alpha: Double, sigma: Double)?
        if let p = rippleProgress {
            let e = Self.bezier(0, 0, 0.58, 1, p)
            let sx = 0.62 + 0.46 * e, sy = 0.72 + 0.66 * e
            ripple = (settledWidth * s / 2 * sx, Self.pillHeight * s * sy, 14 * s * min(sx, sy), 6 * s * min(sx, sy),
                      0.75 * 0.8 * (1 - e), (0.45 + 2 * e) * s)
        }
        guard fade > 0.001 || wipeLeft != nil || ripple != nil else { return }
        let outerHalf = max(H + r, ripple.map { $0.H + $0.r } ?? 0) + reach

        for y in 0..<rows {
            let py = Double(y) + 0.5
            // Above the bottom corners only the sides are near enough to light.
            let ranges: [(Int, Int)]
            let outer = Int(max(0, cx - outerHalf))
            if py < Y - R - reach, ripple == nil {
                let inner = Int(min(cx, cx - H + reach + 1))
                ranges = [(outer, inner), (windowWidth - inner, windowWidth - outer)]
            } else {
                ranges = [(outer, windowWidth - outer)]
            }
            for (from, to) in ranges where from < to {
                for x in from..<to {
                    let px = Double(x) + 0.5, ax = abs(px - cx)
                    let (d, along) = Self.nearest(ax, py, H: H, Y: Y, R: R, r: r)
                    var a = 0.0, red = 0.0, green = 0.0, blue = 0.0
                    if let ripple {
                        let dr = Self.nearest(ax, py, H: ripple.H, Y: ripple.Y, R: ripple.R, r: ripple.r).distance
                        // A 1.5 pt line, spread by the blur with its strength kept across.
                        let width = 1.5 * s, spread = max(ripple.sigma, width / 2)
                        let line = min(1, width / (spread * 2.5066)) * exp(-dr * dr / (2 * spread * spread))
                        let w = ripple.alpha * line
                        if w > 0.002 {
                            (a, red, green, blue) = (w, glowBright.0 * w, glowBright.1 * w, glowBright.2 * w)
                        }
                    }
                    guard d < reach else {
                        if a > 0.002 { blend(x, y, r: red, g: green, b: blue, a: a) }
                        continue
                    }
                    let index = Int(d * 4)
                    let line = min(max(lineHalf - d + 0.5, 0), 1)

                    // What the line carries here: its alpha, and its colour from glow to bright.
                    var lit = 0.0, brightness = 0.0
                    if fade > 0.001 {
                        if tracing {
                            let u = px < cx ? along / length : 1 - along / length
                            let gap = abs(u - centre)
                            let spread = 1 - pow(0.9, min(max((0.34 - 2 * gap) / 0.01, 0), 32))
                            let core = 1 - pow(0.89, min(max((0.16 - 2 * gap) / 0.009, 0), 16))
                            lit = core + spread * (1 - core)
                            brightness = lit > 0 ? core / lit : 0
                        } else {
                            let u = (px - bandLeft) / bandWidth
                            (lit, brightness) = Self.band(u)
                        }
                        lit *= fade
                    }
                    if lit > 0.001 {
                        let halo = lit * haloTable[index]
                        let stroke = lit * line
                        let tone = Self.mix(glowTone, glowBright, brightness)
                        let g = stroke + halo * (1 - stroke)
                        red = tone.0 * stroke + glowTone.0 * halo * (1 - stroke) + red * (1 - g)
                        green = tone.1 * stroke + glowTone.1 * halo * (1 - stroke) + green * (1 - g)
                        blue = tone.2 * stroke + glowTone.2 * halo * (1 - stroke) + blue * (1 - g)
                        a = g + a * (1 - g)
                    }
                    if let wipeLeft {
                        let u = (px - wipeLeft) / wipeWidth
                        let mask = u <= 0 || u >= 1 ? 0 : min(1, min(u, 1 - u) * 3) * bodyAlpha
                        if mask > 0 {
                            let stroke = 0.95 * line * mask, halo = wipeHaloTable[index] * mask
                            let w = stroke + halo * (1 - stroke)
                            red = glowBright.0 * w + red * (1 - w)
                            green = glowBright.1 * w + green * (1 - w)
                            blue = glowBright.2 * w + blue * (1 - w)
                            a = w + a * (1 - w)
                        }
                    }
                    guard a > 0.002 else { continue }
                    blend(x, y, r: red, g: green, b: blue, a: a)
                }
            }
        }
    }

    /// The closed band's alpha and brightness across it: clear, 0.3, glow, bright at the
    /// middle, glow, 0.3, clear at 0, 0.2, 0.4, 0.5, 0.6, 0.8 and 1.
    private static func band(_ u: Double) -> (Double, Double) {
        guard u > 0, u < 1 else { return (0, 0) }
        let e = min(u, 1 - u)
        if e < 0.2 { return (e / 0.2 * 0.3, 0) }
        if e < 0.4 { return (0.3 + (e - 0.2) / 0.2 * 0.7, 0) }
        return (1, (e - 0.4) / 0.1)
    }

    private static func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double)
        -> (Double, Double, Double) {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }
}
