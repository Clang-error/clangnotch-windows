import Foundation
import WinSDK

/// GDI fonts and text for the pill, in the display's pixels. Sizes elsewhere are in DIPs, the
/// Mac's points: one DIP is `scale` pixels.
enum WinText {
    enum Face { case ui(ClosedWingMetrics.Weight?), mono }

    static let scale = Double(GetDpiForSystem()) / 96

    private static var fonts: [String: HFONT] = [:]
    private static var masks: [String: TextMask] = [:]

    static func font(_ face: Face, size: Double) -> HFONT? {
        let px = Int32((size * scale).rounded())
        let (name, weight): (String, Int32) = {
            switch face {
            case .mono: return ("Consolas", 400)
            case .ui(let w): return ("Segoe UI", w == .semibold ? 600 : w == .medium ? 500 : 400)
            }
        }()
        let key = "\(name)|\(px)|\(weight)"
        if let font = fonts[key] { return font }
        let wide = Array(name.utf16) + [0]
        let font = CreateFontW(-px, 0, 0, 0, weight, 0, 0, 0, DWORD(DEFAULT_CHARSET), 0, 0,
                               DWORD(ANTIALIASED_QUALITY), 0, wide)
        fonts[key] = font
        return font
    }

    /// Drawn once per string, face and size; the pill asks for the same few every frame.
    static func mask(_ text: String, _ face: Face, size: Double) -> TextMask {
        let key = "\(face)|\(size)|\(text)"
        if let mask = masks[key] { return mask }
        if masks.count > 200 { masks.removeAll() }
        let mask = TextMask(text, font: font(face, size: size))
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
