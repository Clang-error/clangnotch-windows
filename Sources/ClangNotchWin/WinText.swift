import Foundation
import WinSDK

/// Text for the pill, in the display's pixels. Sizes elsewhere are in DIPs, the Mac's points:
/// one DIP is `scale` pixels.
enum WinText {
    /// `bold` is only for the 질문 드롭다운's question, the wing layout's weights going no further than semibold.
    enum Face { case ui(ClosedWingMetrics.Weight?), bold, mono }

    /// Pixels per DIP, set by the pill from its display.
    private(set) static var scale = 1.0

    private static var masks: [String: TextMask] = [:]

    /// A new scale draws every string again at its size.
    static func rescale(_ scale: Double) {
        self.scale = scale
        masks.removeAll()
    }

    /// Drawn once per string, face and size; the pill asks for the same few every frame.
    static func mask(_ text: String, _ face: Face, size: Double) -> TextMask {
        let key = "\(face)|\(size)|\(text)"
        if let mask = masks[key] { return mask }
        if masks.count > 300 { masks.removeAll() }
        let mask: TextMask
        switch face {
        case .mono: mask = TextMask(text, mono: true, weight: 400, sizePx: size * scale)
        case .bold: mask = TextMask(text, mono: false, weight: 700, sizePx: size * scale)
        case .ui(let weight):
            mask = TextMask(text, mono: false, weight: weight == .semibold ? 600 : weight == .medium ? 500 : 400,
                            sizePx: size * scale)
        }
        masks[key] = mask
        return mask
    }

    /// Width in DIPs.
    static func width(_ text: String, _ face: Face, size: Double) -> CGFloat {
        CGFloat(ceil(Double(max(mask(text, face, size: size).width - 2, 0)) / scale))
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
