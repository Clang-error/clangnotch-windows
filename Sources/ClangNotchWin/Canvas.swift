import Foundation
import WinSDK

/// An opaque picture for an ordinary window (the settings window), drawn in software as the pill
/// is: positions and sizes in DIPs, `scale` pixels each. Colours are 0–255 RGB.
final class Canvas {
    typealias RGB = (Double, Double, Double)

    private(set) var width = 0
    private(set) var height = 0
    private(set) var scale = 1.0
    private(set) var bitmap: HBITMAP?
    private var pixels: UnsafeMutablePointer<UInt32>?
    private var masks: [String: TextMask] = [:]

    /// A new size or scale makes a new bitmap; text is drawn again at a new scale.
    func resize(width: Int, height: Int, scale: Double, dc: HDC?) {
        if scale != self.scale { masks.removeAll() }
        self.scale = scale
        guard width != self.width || height != self.height || bitmap == nil else { return }
        if let bitmap { DeleteObject(bitmap) }
        self.width = width
        self.height = height
        guard let (bitmap, bits) = Pill.dib(dc: dc, width: width, height: height) else { return }
        self.bitmap = bitmap
        pixels = bits.assumingMemoryBound(to: UInt32.self)
    }

    func clear(_ rgb: RGB) {
        guard let pixels else { return }
        let value = Self.pack(rgb)
        for i in 0..<(width * height) { pixels[i] = value }
    }

    /// A rounded rectangle, filled and/or outlined (a 1 px line inside its edge).
    func roundRect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, radius: Double,
                   fill: (RGB, Double)? = nil, stroke: (RGB, Double)? = nil) {
        let s = scale, r = min(radius, w / 2, h / 2) * s
        let cx = (x + w / 2) * s, cy = (y + h / 2) * s, hw = w * s / 2, hh = h * s / 2
        func distance(_ px: Double, _ py: Double) -> Double {
            let qx = abs(px - cx) - (hw - r), qy = abs(py - cy) - (hh - r)
            return (max(qx, 0) * max(qx, 0) + max(qy, 0) * max(qy, 0)).squareRoot() + min(max(qx, qy), 0) - r
        }
        if let fill {
            area(x, y, w, h, fill.0) { px, py in min(max(0.5 - distance(px, py), 0), 1) * fill.1 }
        }
        if let stroke {
            area(x, y, w, h, stroke.0) { px, py in
                let d = distance(px, py)
                return min(min(max(0.5 - d, 0), 1), min(max(d + 1.5, 0), 1)) * stroke.1
            }
        }
    }

    func circle(x: Double, y: Double, radius: Double, rgb: RGB, alpha: Double = 1) {
        let cx = x * scale, cy = y * scale, r = radius * scale
        area(x - radius, y - radius, radius * 2, radius * 2, rgb) { px, py in
            min(max(r - ((px - cx) * (px - cx) + (py - cy) * (py - cy)).squareRoot() + 0.5, 0), 1) * alpha
        }
    }

    /// A straight stroke `width` DIPs wide with square ends cut flush, for the caption glyphs.
    func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, width: Double, rgb: RGB, alpha: Double = 1) {
        let s = scale, ax = x0 * s, ay = y0 * s, bx = x1 * s, by = y1 * s, half = width * s / 2
        let dx = bx - ax, dy = by - ay, length2 = max(dx * dx + dy * dy, 1e-9)
        area(min(x0, x1) - width, min(y0, y1) - width, abs(x1 - x0) + 2 * width, abs(y1 - y0) + 2 * width, rgb) { px, py in
            let t = min(max(((px - ax) * dx + (py - ay) * dy) / length2, 0), 1)
            let ex = px - (ax + t * dx), ey = py - (ay + t * dy)
            return min(max(half - (ex * ex + ey * ey).squareRoot() + 0.5, 0), 1) * alpha
        }
    }

    /// Each pixel of the box laid with `rgb` at the coverage `cover` gives it.
    private func area(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ rgb: RGB, _ cover: (Double, Double) -> Double) {
        let x0 = max(0, Int(floor(x * scale)) - 1), x1 = min(width, Int(ceil((x + w) * scale)) + 1)
        let y0 = max(0, Int(floor(y * scale)) - 1), y1 = min(height, Int(ceil((y + h) * scale)) + 1)
        guard x0 < x1, y0 < y1 else { return }
        for yy in y0..<y1 {
            for xx in x0..<x1 {
                let c = cover(Double(xx) + 0.5, Double(yy) + 0.5)
                if c > 0 { lay(xx, yy, rgb, c) }
            }
        }
    }

    // MARK: Text

    private func mask(_ text: String, size: Double, weight: Int) -> TextMask {
        let key = "\(weight)|\(size)|\(text)"
        if let mask = masks[key] { return mask }
        if masks.count > 400 { masks.removeAll() }
        let mask = TextMask(text, mono: false, weight: weight, sizePx: size * scale)
        masks[key] = mask
        return mask
    }

    func textWidth(_ text: String, size: Double, weight: Int = 400) -> Double {
        Double(max(mask(text, size: size, weight: weight).width - 2, 0)) / scale
    }

    /// One line, its middle on `y`, cut at `clip` DIPs.
    func text(_ text: String, size: Double, weight: Int = 400, x: Double, y: Double, rgb: RGB, alpha: Double = 1,
              clip: Double = .infinity) {
        let mask = mask(text, size: size, weight: weight)
        let px = Int((x * scale).rounded()) - 1, py = Int((y * scale).rounded()) - mask.height / 2
        let limit = clip.isFinite ? Int(((x + clip) * scale).rounded()) : width
        for j in 0..<mask.height {
            let yy = py + j
            guard yy >= 0, yy < height else { continue }
            for i in 0..<mask.width {
                let xx = px + i
                guard xx >= 0, xx < min(width, limit) else { continue }
                let c = Double(mask.coverage[j * mask.width + i]) / 255 * alpha
                if c > 0 { lay(xx, yy, rgb, c) }
            }
        }
    }

    /// The lines `text` takes within `width` DIPs, broken at spaces (anywhere in a word too long
    /// for a line).
    func wrap(_ text: String, size: Double, weight: Int = 400, width: Double) -> [String] {
        var lines: [String] = []
        var current = ""
        for word in text.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
            let candidate = current.isEmpty ? word : current + " " + word
            if textWidth(candidate, size: size, weight: weight) <= width {
                current = candidate
                continue
            }
            if !current.isEmpty { lines.append(current) }
            current = ""
            for character in word {
                let longer = current + String(character)
                if !current.isEmpty, textWidth(longer, size: size, weight: weight) > width {
                    lines.append(current)
                    current = String(character)
                } else {
                    current = longer
                }
            }
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    // MARK: Images

    /// `size` DIPs square, its top left at (x, y). `tint` draws only its shape, in that colour.
    func icon(_ icon: AgentIcon, x: Double, y: Double, size: Double, tint: RGB? = nil, alpha: Double = 1) {
        let n = max(1, Int((size * scale).rounded()))
        let image = icon.pixels(n)
        let left = Int((x * scale).rounded()), top = Int((y * scale).rounded())
        for j in 0..<n where top + j >= 0 && top + j < height {
            for i in 0..<n where left + i >= 0 && left + i < width {
                let o = (j * n + i) * 4
                let a = Double(image[o + 3]) / 255
                guard a > 0 else { continue }
                if let tint {
                    lay(left + i, top + j, tint, a * alpha)
                } else {
                    // Premultiplied: back to the colour, then laid at its coverage.
                    lay(left + i, top + j, (Double(image[o]) / a, Double(image[o + 1]) / a, Double(image[o + 2]) / a), a * alpha)
                }
            }
        }
    }

    // MARK: Pixels

    private func lay(_ x: Int, _ y: Int, _ rgb: RGB, _ c: Double) {
        guard let pixels else { return }
        let p = pixels[y * width + x]
        let r0 = Double((p >> 16) & 0xFF), g0 = Double((p >> 8) & 0xFF), b0 = Double(p & 0xFF)
        let c = min(c, 1)
        pixels[y * width + x] = Self.pack((rgb.0 * c + r0 * (1 - c), rgb.1 * c + g0 * (1 - c), rgb.2 * c + b0 * (1 - c)))
    }

    private static func pack(_ rgb: RGB) -> UInt32 {
        func byte(_ v: Double) -> UInt32 { UInt32(min(max(v.rounded(), 0), 255)) }
        return 0xFF00_0000 | byte(rgb.0) << 16 | byte(rgb.1) << 8 | byte(rgb.2)
    }
}
