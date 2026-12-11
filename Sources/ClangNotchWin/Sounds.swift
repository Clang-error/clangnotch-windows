import Foundation
import WinSDK

/// The Mac's 효과음 (`NotchSounds`): 확인 필요 when a question or a permission request comes,
/// 완료 when a session finishes. The Mac's two files, which the installer puts in `Sounds` beside
/// the exe, played at the Mac's default volume.
enum Sounds {
    enum Slot: String { case done, attention }

    /// The Mac's `notchSoundsVolume` default.
    private static let volume = 0.7
    /// Each file scaled to the volume, kept for as long as the app runs: PlaySound reads it while
    /// it plays.
    private static var loaded: [Slot: UnsafeMutableRawBufferPointer] = [:]

    static func play(_ slot: Slot) {
        guard settings[.sounds] else { return }
        if settings[.muteWhenLocked], screenLocked { return }
        guard let sound = sound(slot) else { return }
        _ = PlaySoundW(sound.baseAddress?.assumingMemoryBound(to: WCHAR.self), nil,
                       DWORD(SND_MEMORY | SND_ASYNC | SND_NODEFAULT))
    }

    private static func sound(_ slot: Slot) -> UnsafeMutableRawBufferPointer? {
        if let sound = loaded[slot] { return sound }
        guard let folder = Bundle.main.executableURL?.deletingLastPathComponent(),
              var data = try? Data(contentsOf: folder.appendingPathComponent("Sounds").appendingPathComponent(slot.rawValue + ".wav"))
        else { return nil }
        scale(&data)
        let sound = UnsafeMutableRawBufferPointer.allocate(byteCount: data.count, alignment: 2)
        sound.copyBytes(from: data)
        loaded[slot] = sound
        return sound
    }

    /// 16-bit PCM samples in the `data` chunk, times the volume.
    private static func scale(_ data: inout Data) {
        var at = 12
        while at + 8 <= data.count {
            let id = String(decoding: data[at..<at + 4], as: UTF8.self)
            let size = Int(data[at + 4]) | Int(data[at + 5]) << 8 | Int(data[at + 6]) << 16 | Int(data[at + 7]) << 24
            if id == "data" {
                var i = at + 8
                while i + 1 < min(at + 8 + size, data.count) {
                    let sample = Int16(bitPattern: UInt16(data[i]) | UInt16(data[i + 1]) << 8)
                    let scaled = UInt16(bitPattern: Int16(Double(sample) * volume))
                    data[i] = UInt8(scaled & 0xFF)
                    data[i + 1] = UInt8(scaled >> 8)
                    i += 2
                }
                return
            }
            at += 8 + size + size % 2
        }
    }

    /// The lock screen is another desktop, which this app can't open.
    private static var screenLocked: Bool {
        guard let desktop = OpenInputDesktop(0, false, ACCESS_MASK(DESKTOP_SWITCHDESKTOP)) else { return true }
        CloseDesktop(desktop)
        return false
    }
}
