import Foundation
import WinSDK

/// 직접 입력's text box: a Windows edit control in a small window over the row, since the pill is
/// painted whole each frame and takes no keyboard. The edit control does the IME's composing, so
/// Hangul shows as it is typed. The window that had the keyboard gets it back when the box goes.
final class AnswerField {
    enum Event { case commit, cancel, leave }

    static let shared = AnswerField()

    private var host: HWND?
    private var edit: HWND?
    private var font: HFONT?
    private var fontSize = 0
    private var brush: HBRUSH?
    private var background: COLORREF = 0
    private var previous: HWND?
    private var placed: RECT?
    private(set) var isShown = false
    /// Enter, Esc or the keyboard going elsewhere, for the loop to act on.
    private var event: Event?
    private static var editProc: WNDPROC?

    func takeEvent() -> Event? {
        defer { event = nil }
        return event
    }

    var text: String {
        guard let edit else { return "" }
        let length = Int(GetWindowTextLengthW(edit))
        var buffer = [WCHAR](repeating: 0, count: length + 1)
        GetWindowTextW(edit, &buffer, Int32(buffer.count))
        return String(decoding: buffer.prefix(length), as: UTF16.self)
    }

    /// Over `frame` (screen pixels), the text in white on `rgb`, at `sizePx` pixels.
    func show(owner: HWND, frame: RECT, text: String, sizePx: Int, rgb: (UInt8, UInt8, UInt8)) {
        create(owner: owner)
        guard let host, let edit else { return }
        style(sizePx: sizePx, rgb: rgb)
        // Out of screen capture when the pill is, or the glass's copy of the screen would hold it.
        var affinity: DWORD = 0
        GetWindowDisplayAffinity(owner, &affinity)
        SetWindowDisplayAffinity(host, affinity)
        if !isShown {
            previous = GetForegroundWindow()
            SetWindowTextW(edit, Array(text.utf16) + [0])
        }
        placed = nil
        place(frame)
        isShown = true
        SetForegroundWindow(host)
        SetFocus(edit)
        let end = WPARAM(text.utf16.count)
        SendMessageW(edit, UINT(EM_SETSEL), end, LPARAM(end))
    }

    /// Moves with the row; the dropdown can settle after the box came up.
    func place(_ frame: RECT) {
        guard let host, let edit else { return }
        if let placed, placed.left == frame.left, placed.top == frame.top, placed.right == frame.right,
           placed.bottom == frame.bottom { return }
        placed = frame
        let w = frame.right - frame.left, h = frame.bottom - frame.top
        SetWindowPos(host, HWND(bitPattern: -1) /* TOPMOST */, frame.left, frame.top, w, h,
                     UINT(SWP_NOACTIVATE | SWP_SHOWWINDOW))
        let line = Int32(Double(fontSize) * 1.45)
        MoveWindow(edit, 0, max(0, (h - line) / 2), w, min(line, h), true)
    }

    func hide() {
        guard isShown, let host else { return }
        isShown = false
        ShowWindow(host, SW_HIDE)
        if let previous, IsWindow(previous) { SetForegroundWindow(previous) }
        previous = nil
        event = nil
    }

    private func create(owner: HWND) {
        guard host == nil else { return }
        let instance = GetModuleHandleW(nil)
        let className = Array("ClangNotchAnswer".utf16) + [0]
        var wc = WNDCLASSEXW()
        wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        wc.lpfnWndProc = { hwnd, message, wParam, lParam in
            // The edit control asks its parent for its colours.
            if message == UINT(WM_CTLCOLOREDIT), let brush = AnswerField.shared.brush {
                let dc = HDC(bitPattern: UInt(wParam))
                SetTextColor(dc, 0x00FF_FFFF)
                SetBkColor(dc, AnswerField.shared.background)
                return LRESULT(Int(bitPattern: UnsafeRawPointer(brush)))
            }
            return DefWindowProcW(hwnd, message, wParam, lParam)
        }
        wc.hInstance = instance
        className.withUnsafeBufferPointer { name in
            wc.lpszClassName = name.baseAddress
            RegisterClassExW(&wc)
            host = CreateWindowExW(0x0000_0008 /* TOPMOST */ | 0x0000_0080 /* TOOLWINDOW */, name.baseAddress, nil,
                                   0x8000_0000 /* POPUP */, 0, 0, 1, 1, owner, nil, instance, nil)
        }
        let editClass = Array("EDIT".utf16) + [0]
        edit = CreateWindowExW(0, editClass, nil, DWORD(WS_CHILD | WS_VISIBLE) | DWORD(ES_AUTOHSCROLL),
                               0, 0, 1, 1, host, nil, instance, nil)
        guard let edit else { return }
        SendMessageW(edit, UINT(EM_SETMARGINS), WPARAM(EC_LEFTMARGIN | EC_RIGHTMARGIN), 0)
        let hook: WNDPROC = { hwnd, message, wParam, lParam in
            let field = AnswerField.shared
            switch message {
            case UINT(WM_KEYDOWN) where wParam == WPARAM(VK_RETURN):
                field.event = .commit
                return 0
            case UINT(WM_KEYDOWN) where wParam == WPARAM(VK_ESCAPE):
                field.event = .cancel
                return 0
            // No beep for the Enter and Esc already taken.
            case UINT(WM_CHAR) where wParam == 13 || wParam == 27:
                return 0
            case UINT(WM_KILLFOCUS):
                if field.isShown, field.event == nil { field.event = .leave }
            default:
                break
            }
            return CallWindowProcW(AnswerField.editProc, hwnd, message, wParam, lParam)
        }
        let old = SetWindowLongPtrW(edit, GWLP_WNDPROC, unsafeBitCast(hook, to: LONG_PTR.self))
        Self.editProc = unsafeBitCast(old, to: WNDPROC.self)
    }

    private func style(sizePx: Int, rgb: (UInt8, UInt8, UInt8)) {
        let color = COLORREF(rgb.0) | COLORREF(rgb.1) << 8 | COLORREF(rgb.2) << 16
        if color != background || brush == nil {
            if let brush { DeleteObject(brush) }
            brush = CreateSolidBrush(color)
            background = color
        }
        guard sizePx != fontSize || font == nil, let edit else { return }
        if let font { DeleteObject(font) }
        font = CreateFontW(-Int32(sizePx), 0, 0, 0, 500, 0, 0, 0, DWORD(DEFAULT_CHARSET), DWORD(OUT_DEFAULT_PRECIS),
                           DWORD(CLIP_DEFAULT_PRECIS), DWORD(CLEARTYPE_QUALITY), DWORD(DEFAULT_PITCH),
                           Array("Segoe UI".utf16) + [0])
        fontSize = sizePx
        SendMessageW(edit, UINT(WM_SETFONT), WPARAM(UInt(bitPattern: Int(bitPattern: UnsafeRawPointer(font)))), 1)
    }
}
