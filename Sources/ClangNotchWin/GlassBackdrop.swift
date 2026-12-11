import Foundation
import WinSDK

/// What lies under the pill, blurred, for 리퀴드 글래스 (`notchLiquidGlass`): the Mac's
/// `NotchGlassSurface` is a frosted `.regular` glass, which Windows has no way to put under a
/// window shaped like the pill (its acrylic is a plain rectangle, and only for an active window).
/// So the screen under the window is copied, made small, box-blurred twice and read back with
/// bilinear sampling. The window is left out of screen capture while it shows glass, or the copy
/// would hold the pill itself; that also leaves it out of screenshots and screen sharing then.
final class GlassBackdrop {
    /// Window pixels per sample.
    private var step = 4
    private(set) var columns = 0
    private(set) var rows = 0
    /// The blurred samples, RGB.
    private var samples: [Float] = []
    private var scratch: [Float] = []
    /// The window rows the copy covers.
    private(set) var coveredRows = 0
    /// When the screen was last copied, and when the blur last changed: an unchanged screen keeps
    /// the blur and what was drawn from it.
    private(set) var checkedAt = Date.distantPast
    private(set) var takenAt = Date.distantPast
    /// The block means before blurring, to tell an unchanged screen.
    private var means: [Float] = []
    private var copyDC: HDC?
    private var copyBitmap: HBITMAP?
    private var copyBits: UnsafeMutablePointer<UInt32>?
    private var copySize = (0, 0)

    /// Copies `height` rows of the screen under the window, `width` pixels from `left`, and blurs
    /// them over `blur` pixels.
    func take(from screenDC: HDC?, left: Int, width: Int, height: Int, blur: Double, now: Date) {
        guard width > 0, height > 0 else { return }
        if copySize != (width, height) {
            if let copyBitmap { DeleteObject(copyBitmap) }
            if copyDC == nil { copyDC = CreateCompatibleDC(screenDC) }
            guard let (bitmap, bits) = Pill.dib(dc: screenDC, width: width, height: height) else { return }
            SelectObject(copyDC, bitmap)
            copyBitmap = bitmap
            copyBits = bits.assumingMemoryBound(to: UInt32.self)
            copySize = (width, height)
        }
        guard let copyBits else { return }
        BitBlt(copyDC, 0, 0, Int32(width), Int32(height), screenDC, Int32(left), 0, DWORD(SRCCOPY))
        checkedAt = now
        step = max(2, Int((blur / 5).rounded()))
        columns = (width + step - 1) / step
        rows = (height + step - 1) / step
        if samples.count != columns * rows * 3 {
            samples = [Float](repeating: 0, count: columns * rows * 3)
            scratch = samples
            means = []
        }
        // Each sample is the mean of its block, worked out aside: the blur in use stays if they match the last.
        for row in 0..<rows {
            for column in 0..<columns {
                var r: UInt32 = 0, g: UInt32 = 0, b: UInt32 = 0, n: UInt32 = 0
                for y in (row * step)..<min(height, (row + 1) * step) {
                    let line = copyBits + y * width
                    for x in (column * step)..<min(width, (column + 1) * step) {
                        let p = line[x]
                        r += p >> 16 & 0xFF; g += p >> 8 & 0xFF; b += p & 0xFF; n += 1
                    }
                }
                let i = (row * columns + column) * 3
                scratch[i] = Float(r) / Float(n); scratch[i + 1] = Float(g) / Float(n); scratch[i + 2] = Float(b) / Float(n)
            }
        }
        if coveredRows == height, scratch == means { return }
        means = scratch
        samples = scratch
        boxBlur(radius: 2)
        boxBlur(radius: 2)
        coveredRows = height
        takenAt = now
    }

    /// One box blur across and down, `radius` samples each way, the edges held.
    private func boxBlur(radius: Int) {
        let span = Float(2 * radius + 1)
        for row in 0..<rows {
            for channel in 0..<3 {
                func at(_ column: Int) -> Float { samples[(row * columns + min(max(column, 0), columns - 1)) * 3 + channel] }
                var sum: Float = 0
                for column in -radius...radius { sum += at(column) }
                for column in 0..<columns {
                    scratch[(row * columns + column) * 3 + channel] = sum / span
                    sum += at(column + radius + 1) - at(column - radius)
                }
            }
        }
        for column in 0..<columns {
            for channel in 0..<3 {
                func at(_ row: Int) -> Float { scratch[(min(max(row, 0), rows - 1) * columns + column) * 3 + channel] }
                var sum: Float = 0
                for row in -radius...radius { sum += at(row) }
                for row in 0..<rows {
                    samples[(row * columns + column) * 3 + channel] = sum / span
                    sum += at(row + radius + 1) - at(row - radius)
                }
            }
        }
    }

    /// The blurred colour at a window pixel's centre.
    func color(x: Double, y: Double) -> (Float, Float, Float) {
        guard columns > 0 else { return (0, 0, 0) }
        let fx = min(max(x / Double(step) - 0.5, 0), Double(columns - 1)), fy = min(max(y / Double(step) - 0.5, 0), Double(rows - 1))
        let x0 = Int(fx), y0 = Int(fy), x1 = min(x0 + 1, columns - 1), y1 = min(y0 + 1, rows - 1)
        let tx = Float(fx - Double(x0)), ty = Float(fy - Double(y0))
        func mix(_ channel: Int) -> Float {
            let a = samples[(y0 * columns + x0) * 3 + channel], b = samples[(y0 * columns + x1) * 3 + channel]
            let c = samples[(y1 * columns + x0) * 3 + channel], d = samples[(y1 * columns + x1) * 3 + channel]
            return (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * ty
        }
        return (mix(0), mix(1), mix(2))
    }
}
