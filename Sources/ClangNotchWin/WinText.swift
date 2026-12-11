import Foundation
import WinSDK
import TextShim

/// Text for the pill, in the display's pixels. Sizes elsewhere are in DIPs, the Mac's points:
/// one DIP is `scale` pixels.
enum WinText {
    enum Face { case ui(ClosedWingMetrics.Weight?), mono }

    /// Pixels per DIP, set by the pill from its display.
    private(set) static var scale = 1.0

    private static var masks: [String: TextMask] = [:]
    private static var widths: [String: CGFloat] = [:]

    /// A new scale draws every string again at its size.
    static func rescale(_ scale: Double) {
        self.scale = scale
        masks.removeAll()
        widths.removeAll()
    }

    private static func style(_ face: Face) -> (mono: Bool, weight: Int) {
        switch face {
        case .mono: return (true, 400)
        case .ui(let weight): return (false, weight == .semibold ? 600 : weight == .medium ? 500 : 400)
        }
    }

    /// Drawn once per string, face and size; the pill asks for the same few every frame.
    static func mask(_ text: String, _ face: Face, size: Double) -> TextMask {
        let key = "\(face)|\(size)|\(text)"
        if let mask = masks[key] { return mask }
        if masks.count > 300 { masks.removeAll() }
        let style = style(face)
        let mask = TextMask(text, mono: style.mono, weight: style.weight, sizePx: size * scale)
        masks[key] = mask
        return mask
    }

    /// Width in DIPs, laid out but not drawn. One that can't be measured is taken as too wide for
    /// anything, so text is never thought to fit when it might not.
    static func width(_ text: String, _ face: Face, size: Double) -> CGFloat {
        let key = "\(face)|\(size)|\(text)"
        if let width = widths[key] { return width }
        if widths.count > 2000 { widths.removeAll() }
        let wide = Array(text.utf16), style = style(face)
        let pixels = cn_text_width(wide, Int32(wide.count), style.mono ? 1 : 0, Int32(style.weight), Float(size * scale))
        let width = pixels < 0 ? CGFloat.greatestFiniteMagnitude : CGFloat(ceil(ceil(Double(pixels)) / scale))
        widths[key] = width
        return width
    }
}

/// The Windows sizes for the shared wing layout, the Mac's where the part is drawn the same way.
extension ClosedWingMetrics {
    static func text(_ text: String, _ size: CGFloat, _ weight: Weight) -> CGFloat {
        WinText.width(text, .ui(weight), size: Double(size))
    }

    static func monoText(_ text: String, _ size: CGFloat) -> CGFloat {
        WinText.width(text, .mono, size: Double(size))
    }

    static var agentIcon: CGFloat { 12 }
    static func icons(_ count: Int) -> CGFloat { 12 + 9 * CGFloat((min(max(count, 1), 9)) / 2) }
    static var check: CGFloat { 14 }
    static var elapsed: CGFloat { monoText("00m 00s", 9) }
    static func shells(_ count: Int, small: Bool) -> CGFloat { small ? 10 : 14 }
    // Not shown on Windows yet: the battery, media and tethering wings.
    static var batteryIcon: CGFloat { 20 }
    static var bars: CGFloat { 0 }
    static var miniBars: CGFloat { 0 }
    static func batteryBadge(showsIcon: Bool) -> CGFloat { 0 }
}
