import Foundation
import WinSDK

/// The notification-area icon, the Mac's menu bar item cut to a menu: the sessions and limits at
/// a glance, 로그인 시 실행, and quit. Its hidden window takes the icon's clicks and owns the menu.
final class Tray {
    static let message = UINT(WM_APP + 1)
    /// Explorer's start: an icon added before it went with the old taskbar.
    static let taskbarCreated = RegisterWindowMessageW(Array("TaskbarCreated".utf16) + [0])
    private static let id: UINT = 1

    enum Command: Int { case settings = 1, login, quit, update }

    private var window: HWND?
    private var icon: HICON?

    func create(windowProc: WNDPROC) {
        let instance = GetModuleHandleW(nil)
        let className = Array("ClangNotchTray".utf16) + [0]
        var wc = WNDCLASSEXW()
        wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        wc.lpfnWndProc = windowProc
        wc.hInstance = instance
        className.withUnsafeBufferPointer { name in
            wc.lpszClassName = name.baseAddress
            RegisterClassExW(&wc)
            window = CreateWindowExW(0x0000_0080 /* TOOLWINDOW */, name.baseAddress, name.baseAddress, 0x8000_0000 /* POPUP */,
                                     0, 0, 0, 0, nil, nil, instance, nil)
        }
        icon = Self.makeIcon()
        add()
    }

    func add() {
        var data = notifyData()
        data.uFlags = UINT(NIF_ICON | NIF_MESSAGE | NIF_TIP)
        data.uCallbackMessage = Self.message
        data.hIcon = icon
        withUnsafeMutableBytes(of: &data.szTip) { tip in
            let text = Array("ClangNotch".utf16) + [0]
            text.withUnsafeBytes { tip.copyMemory(from: UnsafeRawBufferPointer(rebasing: $0.prefix(tip.count))) }
        }
        Shell_NotifyIconW(DWORD(NIM_ADD), &data)
    }

    func remove() {
        var data = notifyData()
        Shell_NotifyIconW(DWORD(NIM_DELETE), &data)
    }

    /// The menu at the cursor; `lines` sit greyed above the choices, and `update`, a downloaded
    /// version, adds 재시작해서 업데이트. A pick comes to the window
    /// as `WM_COMMAND` with the `Command` in its low word (Swift's `WindowsBool` drops the id
    /// `TPM_RETURNCMD` would return).
    func menu(lines: [String], update: String?, loginOn: Bool) {
        guard let window, let menu = CreatePopupMenu() else { return }
        defer { DestroyMenu(menu) }
        func append(_ flags: Int32, _ id: Int, _ title: String) {
            let text = Array(title.utf16) + [0]
            AppendMenuW(menu, UINT(flags), UINT_PTR(id), text)
        }
        for line in lines { append(MF_STRING | MF_GRAYED, 0, line) }
        if !lines.isEmpty { AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil) }
        if let update {
            append(MF_STRING, Command.update.rawValue, L("재시작해서 업데이트 (\(update))", "Restart to Update (\(update))"))
            AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil)
        }
        append(MF_STRING, Command.settings.rawValue, L("설정…", "Settings…"))
        append(MF_STRING | (loginOn ? MF_CHECKED : MF_UNCHECKED), Command.login.rawValue, L("로그인 시 실행", "Launch at login"))
        append(MF_STRING, Command.quit.rawValue, L("종료", "Quit"))
        var cursor = POINT()
        GetCursorPos(&cursor)
        // The menu closes on a click elsewhere only when its window is in front.
        SetForegroundWindow(window)
        TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), cursor.x, cursor.y, 0, window, nil)
        PostMessageW(window, UINT(WM_NULL), 0, 0)
    }

    private func notifyData() -> NOTIFYICONDATAW {
        var data = NOTIFYICONDATAW()
        data.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        data.hWnd = window
        data.uID = Self.id
        return data
    }

    /// The Claude logo at the taskbar's small-icon size; icon bitmaps take straight alpha.
    private static func makeIcon() -> HICON? {
        let n = Int(GetSystemMetricsForDpi(SM_CXSMICON, GetDpiForSystem()))
        let source = AgentIcon.claude.pixels(n)
        var info = BITMAPINFO()
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = LONG(n)
        info.bmiHeader.biHeight = -LONG(n)
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        info.bmiHeader.biCompression = DWORD(BI_RGB)
        var bits: UnsafeMutableRawPointer?
        guard let color = CreateDIBSection(nil, &info, UINT(DIB_RGB_COLORS), &bits, nil, 0), let bits else { return nil }
        defer { DeleteObject(color) }
        let out = bits.assumingMemoryBound(to: UInt8.self)
        for i in 0..<(n * n) {
            let a = Double(source[i * 4 + 3])
            func straight(_ c: UInt8) -> UInt8 { a > 0 ? UInt8(min(255, (Double(c) * 255 / a).rounded())) : 0 }
            out[i * 4] = straight(source[i * 4 + 2])
            out[i * 4 + 1] = straight(source[i * 4 + 1])
            out[i * 4 + 2] = straight(source[i * 4])
            out[i * 4 + 3] = source[i * 4 + 3]
        }
        guard let mask = CreateBitmap(Int32(n), Int32(n), 1, 1, nil) else { return nil }
        defer { DeleteObject(mask) }
        var iconInfo = ICONINFO(fIcon: true, xHotspot: 0, yHotspot: 0, hbmMask: mask, hbmColor: color)
        return CreateIconIndirect(&iconInfo)
    }
}

/// 로그인 시 실행: the app's path under the user's Run key.
enum LoginItem {
    private static let key = Array("Software\\Microsoft\\Windows\\CurrentVersion\\Run".utf16) + [0]
    private static let name = Array("ClangNotch".utf16) + [0]
    /// `HKEY_CURRENT_USER`, a cast macro Swift doesn't bring in.
    private static let currentUser = HKEY(bitPattern: Int(Int32(bitPattern: 0x8000_0001)))

    static var isOn: Bool {
        RegGetValueW(currentUser, key, name, DWORD(RRF_RT_REG_SZ), nil, nil, nil) == ERROR_SUCCESS
    }

    static func set(_ on: Bool) {
        guard on else {
            RegDeleteKeyValueW(currentUser, key, name)
            return
        }
        var path = [WCHAR](repeating: 0, count: 32768)
        let length = Int(GetModuleFileNameW(nil, &path, DWORD(path.count)))
        guard length > 0 else { return }
        let command = Array("\"".utf16) + path[..<length] + Array("\"".utf16) + [0]
        command.withUnsafeBytes { bytes in
            _ = RegSetKeyValueW(currentUser, key, name, DWORD(REG_SZ), bytes.baseAddress, DWORD(bytes.count))
        }
    }
}
