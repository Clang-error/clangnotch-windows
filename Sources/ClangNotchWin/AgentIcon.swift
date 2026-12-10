import Foundation

/// An agent's logo from the Mac app's assets (`AgentIcons.swift`), premultiplied RGBA, drawn at
/// the display's pixel size by averaging the source pixels each target pixel covers.
final class AgentIcon {
    let size: Int
    private let rgba: [UInt8]
    private var scaled: [Int: [UInt8]] = [:]

    static func of(_ agent: ClosedWingAgent) -> AgentIcon {
        switch agent {
        case .claude: return claude
        case .codex: return codex
        case .gemini: return gemini
        }
    }

    init(size: Int, rgba: String) {
        self.size = size
        self.rgba = Array(Data(base64Encoded: rgba) ?? Data())
    }

    /// Premultiplied RGBA, `n` by `n` pixels.
    func pixels(_ n: Int) -> [UInt8] {
        if let done = scaled[n] { return done }
        let step = Double(size) / Double(n)
        var out = [UInt8](repeating: 0, count: n * n * 4)
        for ty in 0..<n {
            let y0 = Double(ty) * step, y1 = y0 + step
            for tx in 0..<n {
                let x0 = Double(tx) * step, x1 = x0 + step
                var sum = (0.0, 0.0, 0.0, 0.0), area = 0.0
                for sy in Int(y0)..<min(size, Int(y1.rounded(.up))) {
                    let wy = min(y1, Double(sy + 1)) - max(y0, Double(sy))
                    for sx in Int(x0)..<min(size, Int(x1.rounded(.up))) {
                        let w = wy * (min(x1, Double(sx + 1)) - max(x0, Double(sx)))
                        let i = (sy * size + sx) * 4
                        sum.0 += Double(rgba[i]) * w; sum.1 += Double(rgba[i + 1]) * w
                        sum.2 += Double(rgba[i + 2]) * w; sum.3 += Double(rgba[i + 3]) * w
                        area += w
                    }
                }
                let o = (ty * n + tx) * 4
                if area > 0 {
                    out[o] = UInt8(min(255, (sum.0 / area).rounded())); out[o + 1] = UInt8(min(255, (sum.1 / area).rounded()))
                    out[o + 2] = UInt8(min(255, (sum.2 / area).rounded())); out[o + 3] = UInt8(min(255, (sum.3 / area).rounded()))
                }
            }
        }
        scaled[n] = out
        return out
    }
}

extension Pill {
    /// An icon centred on (x, y), `size` DIPs square, at the part's opacity.
    func draw(_ icon: AgentIcon, x: Double, y: Double, size: Double) {
        let n = max(1, Int((size * scale).rounded()))
        let image = icon.pixels(n)
        let left = Int((x * scale).rounded()) - n / 2, top = Int((y * scale).rounded()) - n / 2
        let (bodyLeft, bodyRight) = bodyEdges()
        for j in 0..<n {
            let yy = top + j
            guard yy >= 0, yy < bodyBottom else { continue }
            for i in 0..<n {
                let xx = left + i
                guard xx >= bodyLeft, xx < bodyRight else { continue }
                let o = (j * n + i) * 4
                let a = Double(image[o + 3]) / 255 * opacity
                guard a > 0 else { continue }
                let r = Double(image[o]) * opacity, g = Double(image[o + 1]) * opacity, b = Double(image[o + 2]) * opacity
                blend(xx, yy, r: r, g: g, b: b, a: a)
            }
        }
    }
}
