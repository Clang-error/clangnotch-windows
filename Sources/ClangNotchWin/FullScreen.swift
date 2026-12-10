import Foundation
import WinSDK

/// The Mac's `FullScreenDetector`: the app in front covers the whole display the pill is on (a
/// game, a video, F11), so the pill steps aside. The desktop doesn't count, nor a maximized
/// window, which a hidden taskbar lets reach the edges too.
enum FullScreen {
    static func covers(_ pill: HWND?) -> Bool {
        guard let pill, let front = GetForegroundWindow(), front != pill, !IsZoomed(front) else { return false }
        var name = [WCHAR](repeating: 0, count: 64)
        let length = Int(GetClassNameW(front, &name, Int32(name.count)))
        if ["Progman", "WorkerW", "Shell_TrayWnd"].contains(String(decoding: name[..<length], as: UTF16.self)) { return false }
        let monitor = MonitorFromWindow(pill, DWORD(MONITOR_DEFAULTTOPRIMARY))
        guard MonitorFromWindow(front, DWORD(MONITOR_DEFAULTTONULL)) == monitor else { return false }
        var info = MONITORINFO()
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        var rect = RECT()
        guard GetMonitorInfoW(monitor, &info), GetWindowRect(front, &rect) else { return false }
        let screen = info.rcMonitor
        return rect.left <= screen.left && rect.top <= screen.top && rect.right >= screen.right && rect.bottom >= screen.bottom
    }
}

/// Windows' "Animation effects" off: the Mac's Reduce Motion. Parts fade in instead of springing,
/// the opening springs without its bounce, and the glow and the check hold still.
enum Motion {
    private(set) static var still = false

    static func read() {
        var on: WindowsBool = true
        if SystemParametersInfoW(UINT(SPI_GETCLIENTAREAANIMATION), 0, &on, 0) { still = !on.boolValue }
    }
}
