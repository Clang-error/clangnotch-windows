import Foundation
import WinSDK

/// The Mac's settings window (System Settings style: a sidebar of pages, grouped rounded sections
/// of switches) for what the Windows app has. Drawn on a `Canvas`; the title bar is ours too, with
/// Windows' caption buttons in its top right, and the window follows Windows' light or dark mode.
final class SettingsWindow {
    static let shared = SettingsWindow()

    enum Page: CaseIterable {
        case general, notch, claude, codex, gemini, security, about

        var title: String {
            switch self {
            case .general: return L("일반", "General")
            case .notch: return L("노치", "Notch")
            case .claude: return "Claude Code"
            case .codex: return "Codex"
            case .gemini: return "Gemini"
            case .security: return L("개인정보와 보안", "Privacy and Security")
            case .about: return L("정보", "About")
            }
        }

        var agent: ClosedWingAgent? {
            switch self {
            case .claude: return .claude
            case .codex: return .codex
            case .gemini: return .gemini
            default: return nil
            }
        }
    }

    private enum Kind {
        case toggle(Setting)
        case login
        /// A choice (표시 언어, 바탕): the chosen one, which opens a menu of them all.
        case choice(Choice)
        /// The agent's name, what it has now, and its switch.
        case identity(ClosedWingAgent, Setting)
        /// 정보's top: the icon, the name, the version and the developer.
        case app
        /// Where the update stands, and its button.
        case update
    }

    private struct Row {
        let title: String
        var caption = ""
        let kind: Kind
        /// Greyed and not clickable while this is off.
        var needs: Setting?
    }

    private struct Section {
        var header: String?
        let rows: [Row]
        var footer: String?
    }

    private enum Action: Equatable {
        case page(Page)
        case toggle(Setting)
        case login
        case choice(Choice)
        case update
        case minimize, close
    }

    /// A setting picked from a menu, as the Mac's pickers.
    enum Choice: Equatable {
        /// 표시 언어: the Mac's `settingsLanguage` values.
        case language
        /// 바탕: 리퀴드 글래스 or 틴트 (`notchLiquidGlass`).
        case surface
        /// 노치를 표시할 디스플레이 (`notchDisplay`).
        case display
        /// 쉬는 세션이 목록에 남는 시간 (`sessionKeepMinutes`).
        case sessionKeep
        /// 답변 대기 시 다시 알림 (`attentionReminderMinutes`).
        case reminder

        var names: [String] {
            switch self {
            case .language: return [L("시스템 언어를 따름", "Follow system"), "한국어", "English"]
            case .surface: return [L("리퀴드 글래스", "Liquid Glass"), L("틴트", "Tint")]
            case .display: return Self.displays.map(\.name)
            case .sessionKeep: return Self.keepMinutes.map { L("\($0)분", "\($0) min") }
            case .reminder: return [L("안 함", "Never"), L("3분마다", "Every 3 min"), L("5분마다", "Every 5 min"),
                                    L("10분마다", "Every 10 min")]
            }
        }

        /// The Mac takes any minute from 1 to 240; a menu offers these, and one set otherwise stays in it.
        private static var keepMinutes: [Int] {
            Array(Set([1, 5, 10, 15, 30, 60, 120, 240, settings.sessionKeepMinutes])).sorted()
        }

        /// As the Mac lists them: the main display, the others by name (the main one too once
        /// picked by name), and a picked one that isn't connected.
        private static var displays: [(id: String, name: String)] {
            let connected = Displays.all(), picked = settings.notchDisplay
            var list = [(id: Displays.main, name: L("주 디스플레이", "Main display"))]
            list += connected.filter { !$0.primary || $0.id == picked }.map { ($0.id, $0.name) }
            if picked != Displays.main, !connected.contains(where: { $0.id == picked }) {
                list.append((picked, L("연결이 끊긴 디스플레이", "Disconnected display")))
            }
            return list
        }

        private static let languages = ["system", "ko", "en"]
        private static let reminderMinutes = [0, 3, 5, 10]

        var picked: Int {
            get {
                switch self {
                case .language: return Self.languages.firstIndex(of: settings.language) ?? 0
                case .surface: return settings[.notchLiquidGlass] ? 0 : 1
                case .display: return Self.displays.firstIndex { $0.id == settings.notchDisplay } ?? 0
                case .sessionKeep: return Self.keepMinutes.firstIndex(of: settings.sessionKeepMinutes) ?? 0
                case .reminder: return Self.reminderMinutes.firstIndex(of: settings.attentionReminderMinutes) ?? 2
                }
            }
            nonmutating set {
                switch self {
                case .language: settings.language = Self.languages[newValue]
                case .surface: settings[.notchLiquidGlass] = newValue == 0
                case .display:
                    let list = Self.displays
                    if list.indices.contains(newValue) { settings.notchDisplay = list[newValue].id }
                case .sessionKeep:
                    let list = Self.keepMinutes
                    if list.indices.contains(newValue) { settings.sessionKeepMinutes = list[newValue] }
                case .reminder:
                    if Self.reminderMinutes.indices.contains(newValue) { settings.attentionReminderMinutes = Self.reminderMinutes[newValue] }
                }
            }
        }
    }

    /// The line under an agent's name ("세션 3개, 계정 감지됨"), from the app's watchers.
    var status: (ClosedWingAgent) -> String = { _ in "" }
    /// A switch was flipped, for what it starts or stops beyond the stored value.
    var changed: (Setting) -> Void = { _ in }
    /// The update row's line and button (nil while there's nothing to press), and the press.
    var update: () -> (line: String, button: String?) = { ("", nil) }
    var updatePressed: () -> Void = {}

    private(set) var hwnd: HWND?
    private var page = Page.general
    private let canvas = Canvas()
    private var hits: [(x: Double, y: Double, w: Double, h: Double, action: Action)] = []
    private var hover: (Double, Double)?
    private var dark = false

    private static let width = 720.0, height = 500.0
    private static let sidebarWidth = 215.0
    private static let captionHeight = 32.0, captionButton = 46.0
    private static let detailLeft = sidebarWidth + 1 + 22
    private static let detailWidth = width - detailLeft - 22

    // MARK: Window

    private static var title: String { L("ClangNotch 설정", "ClangNotch Settings") }

    func show() {
        if let hwnd {
            if IsIconic(hwnd) { ShowWindow(hwnd, SW_RESTORE) }
            bringForward()
            return
        }
        let instance = GetModuleHandleW(nil)
        let className = Array("ClangNotchSettings".utf16) + [0]
        var wc = WNDCLASSEXW()
        wc.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        wc.lpfnWndProc = { hwnd, message, wParam, lParam in
            SettingsWindow.shared.handle(hwnd, message, wParam, lParam)
        }
        wc.hInstance = instance
        wc.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))
        let title = Array(Self.title.utf16) + [0]
        className.withUnsafeBufferPointer { name in
            wc.lpszClassName = name.baseAddress
            RegisterClassExW(&wc)
            let style = DWORD(WS_OVERLAPPED) | DWORD(WS_CAPTION) | DWORD(WS_SYSMENU) | DWORD(WS_MINIMIZEBOX)
            hwnd = CreateWindowExW(0, name.baseAddress, title, style, Int32(bitPattern: 0x8000_0000), 0, 1, 1,
                                   nil, nil, instance, nil)
        }
        guard let hwnd else { return }
        // Rounded corners and the shadow, with no title bar of Windows' own.
        var round: Int32 = 2
        DwmSetWindowAttribute(hwnd, 33 /* DWMWA_WINDOW_CORNER_PREFERENCE */, &round, DWORD(MemoryLayout<Int32>.size))
        var margins = MARGINS(cxLeftWidth: 0, cxRightWidth: 0, cyTopHeight: 1, cyBottomHeight: 0)
        DwmExtendFrameIntoClientArea(hwnd, &margins)
        place(scale: Double(GetDpiForWindow(hwnd)) / 96, centred: true)
        ShowWindow(hwnd, SW_SHOWNORMAL)
        bringForward()
    }

    /// Opened from the notch, which never takes focus, Windows keeps the app in front where it is;
    /// joined to that app's input for the moment, the window may come forward as the click asked.
    private func bringForward() {
        let front = GetWindowThreadProcessId(GetForegroundWindow(), nil), me = GetCurrentThreadId()
        let joined = front != 0 && front != me && AttachThreadInput(me, front, true)
        SetForegroundWindow(hwnd)
        BringWindowToTop(hwnd)
        if joined { AttachThreadInput(me, front, false) }
    }

    /// Redrawn while open, for the session counts.
    func refresh() {
        guard let hwnd, IsWindowVisible(hwnd) else { return }
        InvalidateRect(hwnd, nil, false)
    }

    private func place(scale: Double, centred: Bool, suggested: RECT? = nil) {
        guard let hwnd else { return }
        let w = Int32((Self.width * scale).rounded()), h = Int32((Self.height * scale).rounded())
        var x: Int32, y: Int32
        if let suggested {
            (x, y) = (suggested.left, suggested.top)
        } else {
            var work = RECT()
            SystemParametersInfoW(UINT(SPI_GETWORKAREA), 0, &work, 0)
            x = work.left + (work.right - work.left - w) / 2
            y = work.top + (work.bottom - work.top - h) / 2
        }
        SetWindowPos(hwnd, nil, x, y, w, h, UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED))
        let dc = GetDC(hwnd)
        canvas.resize(width: Int(w), height: Int(h), scale: scale, dc: dc)
        ReleaseDC(hwnd, dc)
        InvalidateRect(hwnd, nil, false)
    }

    private func handle(_ hwnd: HWND?, _ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
        switch message {
        case UINT(WM_NCCALCSIZE) where wParam != 0:
            // The whole window is ours to draw.
            return 0
        case UINT(WM_NCHITTEST):
            let point = local(lParam, screen: true)
            if point.1 < Self.captionHeight, action(at: point) == nil { return LRESULT(HTCAPTION) }
            return LRESULT(HTCLIENT)
        case UINT(WM_PAINT):
            var paint = PAINTSTRUCT()
            let dc = BeginPaint(hwnd, &paint)
            render()
            if let bitmap = canvas.bitmap, let memory = CreateCompatibleDC(dc) {
                let old = SelectObject(memory, bitmap)
                BitBlt(dc, 0, 0, Int32(canvas.width), Int32(canvas.height), memory, 0, 0, DWORD(SRCCOPY))
                SelectObject(memory, old)
                DeleteDC(memory)
            }
            EndPaint(hwnd, &paint)
            return 0
        case UINT(WM_ERASEBKGND):
            return 1
        case UINT(WM_MOUSEMOVE):
            let point = local(lParam, screen: false)
            if hover == nil {
                var track = TRACKMOUSEEVENT(cbSize: DWORD(MemoryLayout<TRACKMOUSEEVENT>.size), dwFlags: DWORD(TME_LEAVE),
                                            hwndTrack: hwnd, dwHoverTime: 0)
                TrackMouseEvent(&track)
            }
            let before = hover.flatMap { action(at: $0) }
            hover = point
            if action(at: point) != before { InvalidateRect(hwnd, nil, false) }
            return 0
        case UINT(WM_MOUSELEAVE):
            hover = nil
            InvalidateRect(hwnd, nil, false)
            return 0
        case UINT(WM_LBUTTONUP):
            if let action = action(at: local(lParam, screen: false)) { perform(action) }
            return 0
        case UINT(WM_COMMAND):
            picked(Int(wParam & 0xFFFF))
            return 0
        case UINT(WM_KEYDOWN) where wParam == WPARAM(VK_ESCAPE):
            perform(.close)
            return 0
        case UINT(WM_DPICHANGED):
            let suggested = UnsafePointer<RECT>(bitPattern: Int(lParam))?.pointee
            place(scale: Double(wParam & 0xFFFF) / 96, centred: false, suggested: suggested)
            return 0
        case UINT(WM_SETTINGCHANGE):
            InvalidateRect(hwnd, nil, false)
            return 0
        case UINT(WM_DESTROY):
            self.hwnd = nil
            hover = nil
            return 0
        default:
            return DefWindowProcW(hwnd, message, wParam, lParam)
        }
    }

    /// The point in DIPs from the window's top left; `screen` for messages that give screen pixels.
    private func local(_ lParam: LPARAM, screen: Bool) -> (Double, Double) {
        var point = POINT(x: LONG(Int16(truncatingIfNeeded: lParam & 0xFFFF)),
                          y: LONG(Int16(truncatingIfNeeded: (lParam >> 16) & 0xFFFF)))
        if screen { ScreenToClient(hwnd, &point) }
        return (Double(point.x) / canvas.scale, Double(point.y) / canvas.scale)
    }

    private func action(at point: (Double, Double)) -> Action? {
        hits.last { point.0 >= $0.x && point.0 < $0.x + $0.w && point.1 >= $0.y && point.1 < $0.y + $0.h }?.action
    }

    private func perform(_ action: Action) {
        switch action {
        case .page(let next): page = next
        case .toggle(let setting):
            settings[setting].toggle()
            changed(setting)
        case .login: LoginItem.set(!LoginItem.isOn)
        case .choice(let choice): pick(choice)
        case .update: updatePressed()
        case .minimize: ShowWindow(hwnd, SW_MINIMIZE)
        case .close: DestroyWindow(hwnd)
        }
        InvalidateRect(hwnd, nil, false)
    }

    /// The menu Windows draws for a choice, under the chosen value and lined up with its right edge.
    private func pick(_ choice: Choice) {
        guard let box = choiceBoxes.last(where: { $0.choice == choice })?.box, let menu = CreatePopupMenu() else { return }
        defer { DestroyMenu(menu) }
        opened = choice
        for (index, name) in choice.names.enumerated() {
            let checked = index == choice.picked ? MF_CHECKED : MF_UNCHECKED
            AppendMenuW(menu, UINT(MF_STRING | checked), UINT_PTR(index + 1), Array(name.utf16) + [0])
        }
        var point = POINT(x: LONG(((box.x + box.w) * canvas.scale).rounded()), y: LONG(((box.y + box.h + 4) * canvas.scale).rounded()))
        ClientToScreen(hwnd, &point)
        // The pick comes back as WM_COMMAND with the item's id.
        TrackPopupMenu(menu, UINT(TPM_RIGHTALIGN), point.x, point.y, 0, hwnd, nil)
    }

    /// The choice whose menu is open.
    private var opened: Choice?

    private func picked(_ id: Int) {
        guard let choice = opened, choice.names.indices.contains(id - 1) else { return }
        choice.picked = id - 1
        if choice == .language { SetWindowTextW(hwnd, Array(Self.title.utf16) + [0]) }
        InvalidateRect(hwnd, nil, false)
    }

    // MARK: Pages

    private func sections(_ page: Page) -> [Section] {
        switch page {
        case .general:
            return [
                Section(rows: [Row(title: L("표시 언어", "Display language"), kind: .choice(.language))]),
                Section(header: L("시작", "Startup"), rows: [Row(title: L("로그인 시 실행", "Launch at login"), kind: .login)]),
                Section(header: L("소리", "Sound"), rows: [
                    Row(title: L("효과음", "Sounds"),
                        caption: L("질문, 권한 요청이 오면 확인 필요 소리, 세션이 끝나면 완료 소리.",
                                   "A chime when a question or a permission request comes, another when a session finishes."),
                        kind: .toggle(.sounds)),
                    Row(title: L("답변 대기 시 다시 알림", "Remind while waiting"), kind: .choice(.reminder)),
                    Row(title: L("화면 잠금 시 소리 끄기", "Mute while the screen is locked"), kind: .toggle(.muteWhenLocked)),
                ]),
                Section(header: L("업데이트", "Updates"), rows: [
                    Row(title: L("업데이트 자동으로 받기", "Download updates automatically"),
                        caption: L("새 버전을 받아 두고 정보와 트레이 메뉴에 표시.", "Downloads a new version and shows it in About and the tray menu."),
                        kind: .toggle(.checkForUpdates)),
                ]),
            ]
        case .notch:
            return [Section(rows: [Row(title: L("노치를 표시할 디스플레이", "Show the notch on"), kind: .choice(.display)),
                                   Row(title: L("바탕", "Surface"), kind: .choice(.surface))]),
                    Section(header: L("세션", "Sessions"), rows: [
                Row(title: L("쉬는 세션이 목록에 남는 시간", "How long a quiet session stays listed"),
                    caption: L("마지막 활동 뒤, 설정 시간이 지나면 세션이 목록에서 제외. 작업 중인 세션은 유지.",
                               "A session leaves the list this long after its last activity. Working sessions stay."),
                    kind: .choice(.sessionKeep)),
                Row(title: L("채팅 질문 감지", "Detect questions in chat"),
                    caption: L("답변이 질문으로 끝나면 '확인 필요' 드롭다운과 NEEDS YOU 카드에 표시.",
                               "Show a Needs reply dropdown and NEEDS YOU card when a reply ends with a question."),
                    kind: .toggle(.detectChatQuestions)),
            ]),
                    Section(header: L("열기", "Opening"), rows: [
                Row(title: L("전체 화면에서도 표시", "Show in full screen"),
                    caption: L("전체 화면 앱 위에도 노치 유지.", "Keeps the notch over full-screen apps."), kind: .toggle(.keepInFullScreen)),
            ])]
        case .claude:
            return [
                Section(rows: [Row(title: "Claude Code", kind: .identity(.claude, .claude))]),
                Section(header: L("사용량", "Usage"), rows: [
                    Row(title: L("사용량 한도 표시", "Show usage limits"),
                        caption: L("Claude Code 로그인 정보로 한도를 읽어 사용량 카드에 표시.",
                                   "Shows Claude's limits in the usage card, read with Claude Code's sign-in."),
                        kind: .toggle(.claudeUsage), needs: .claude),
                    Row(title: L("맥에서도 같은 계정 사용", "Same account on a Mac"),
                        caption: L("맥 ClangNotch와 겹치지 않게 30분마다 확인. 끄면 5분마다.",
                                   "Checks every 30 minutes so the Mac's ClangNotch can ask too. Off, every 5."),
                        kind: .toggle(.claudeUsageOnMac), needs: .claude),
                ]),
                Section(header: L("노치에서 답하기", "Answering from the notch"), rows: [
                    Row(title: L("권한 요청과 질문에 노치에서 답하기", "Answer approvals and questions from the notch"),
                        caption: L("Claude Code 설정에 훅 추가. 앱 종료 시 터미널에서 확인.",
                                   "Adds a hook to Claude Code's settings. With the app closed, the terminal asks."),
                        kind: .toggle(.claudeHooks), needs: .claude),
                ]),
            ]
        case .codex:
            return [
                Section(rows: [Row(title: "Codex", kind: .identity(.codex, .codex))]),
                Section(header: L("사용량", "Usage"), rows: [
                    Row(title: L("사용량 한도 표시", "Show usage limits"),
                        caption: L("세션 기록에서 한도를 읽어 사용량 카드에 표시. 별도 로그인 불필요.",
                                   "Shows Codex's limits in the usage card, read from its session logs. No sign-in needed."),
                        kind: .toggle(.codexUsage), needs: .codex),
                ]),
                Section(header: L("노치에서 답하기", "Answering from the notch"), rows: [
                    Row(title: L("Codex 질문에 노치에서 답하기", "Answer Codex questions from the notch"),
                        caption: L("Codex 앱에서 질문 시 노치에서 답변 가능.", "Answer questions from the Codex app in the notch."),
                        kind: .toggle(.codexAnswers), needs: .codex),
                ]),
            ]
        case .gemini:
            return [
                Section(rows: [Row(title: "Gemini", kind: .identity(.gemini, .gemini))]),
                Section(header: L("사용량", "Usage"), rows: [
                    Row(title: L("사용량 한도 표시", "Show usage limits"),
                        caption: L("Antigravity CLI에서 5분마다 Gemini 한도를 읽어 사용량 카드에 표시.",
                                   "Reads Gemini's limits from Antigravity CLI every 5 minutes for the usage card."),
                        kind: .toggle(.geminiUsage), needs: .gemini),
                ]),
            ]
        case .about:
            return [Section(rows: [Row(title: "ClangNotch", kind: .app)]),
                    Section(header: L("업데이트", "Updates"), rows: [Row(title: update().line, kind: .update)])]
        case .security:
            return [Section(header: L("노치에서 허용", "Allowing from the notch"), rows: [
                Row(title: L("위험 표시가 있는 명령도 허용", "Allow despite a danger sign"),
                    caption: L("다운로드 스크립트 실행, 관리자 권한, 비밀 정보 접근 등 위험 표시 시에도 노치에서 허용 가능.",
                               "Allow from the notch even when it flags a downloaded script, administrator rights or secrets."),
                    kind: .toggle(.allowFlagged)),
                Row(title: L("긴 명령도 펼치지 않고 허용", "Allow long commands without opening them"),
                    caption: L("3줄 또는 180자 초과 명령을 전체 보기 확인 없이 허용 가능.",
                               "Allow a command longer than 3 lines or 180 characters without reading it to the end in Show all."),
                    kind: .toggle(.allowUnread)),
            ], footer: L("기본 설정에서는 위험 표시가 있는 명령은 터미널에서만 허용. 잘린 명령은 전체 보기에서 끝까지 확인한 뒤 노치에서 허용 가능, 전체 보기에 다 담기지 않으면 터미널에서 허용. 위 옵션 사용 시 명령 실행 결과는 사용자 책임.",
                         "By default a command with a danger sign is allowed only in the terminal. A command that doesn't show in full can be allowed from the notch once read to the end in Show all, or in the terminal when it's too long for Show all. What a command does after you turn these on is your own responsibility."))]
        }
    }

    // MARK: Drawing

    private typealias RGB = Canvas.RGB

    private var text: RGB { dark ? (236, 236, 240) : (29, 29, 31) }
    private var secondary: RGB { dark ? (152, 152, 157) : (134, 134, 139) }
    private var primary: RGB { dark ? (255, 255, 255) : (0, 0, 0) }
    private var accent: RGB { dark ? (10, 132, 255) : (0, 122, 255) }

    /// Windows' "앱 모드" (Settings › Personalization › Colors).
    private static var appsUseDark: Bool {
        let key = Array("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize".utf16) + [0]
        let name = Array("AppsUseLightTheme".utf16) + [0]
        var value: DWORD = 1
        var size = DWORD(MemoryLayout<DWORD>.size)
        let currentUser = HKEY(bitPattern: Int(Int32(bitPattern: 0x8000_0001)))
        guard RegGetValueW(currentUser, key, name, DWORD(RRF_RT_REG_DWORD), nil, &value, &size) == ERROR_SUCCESS else { return false }
        return value == 0
    }

    private func render() {
        dark = Self.appsUseDark
        hits = []
        choiceBoxes = []
        canvas.clear(dark ? (30, 30, 30) : (236, 236, 236))
        drawSidebar()
        drawDetail()
        drawCaptionButtons()
    }

    private func hovering(_ action: Action) -> Bool {
        hover.flatMap { self.action(at: $0) } == action
    }

    private func drawSidebar() {
        canvas.roundRect(0, 0, Self.sidebarWidth, Self.height, radius: 0, fill: (dark ? (38, 38, 38) : (226, 226, 226), 1))
        canvas.roundRect(Self.sidebarWidth, 0, 1, Self.height, radius: 0, fill: (primary, dark ? 0.12 : 0.1))
        // The app's card, as the Mac sidebar's top.
        canvas.icon(.app, x: 18, y: 46, size: 32)
        canvas.text("ClangNotch", size: 13, weight: 600, x: 60, y: 54, rgb: text)
        canvas.text("Windows", size: 11, x: 60, y: 70, rgb: secondary)
        var y = 96.0
        for group in [[Page.general, .notch], [.claude, .codex, .gemini, .security], [.about]] {
            for page in group {
                let selected = page == self.page
                if selected || hovering(.page(page)) {
                    canvas.roundRect(10, y, Self.sidebarWidth - 20, 32, radius: 8, fill: (primary, selected ? 0.08 : 0.04))
                }
                pageIcon(page, x: 18, y: y + 5)
                canvas.text(page.title, size: 13, weight: selected ? 600 : 400, x: 50, y: y + 16, rgb: text)
                hits.append((10, y, Self.sidebarWidth - 20, 32, .page(page)))
                y += 34
            }
            y += 12
        }
    }

    /// The Mac's `SettingsPageIcon`: a tinted tile with a symbol, or an agent's logo on a faint tile.
    private func pageIcon(_ page: Page, x: Double, y: Double) {
        if let agent = page.agent {
            canvas.roundRect(x, y, 22, 22, radius: 6, fill: (primary, 0.08))
            mark(agent, x: x + 4.4, y: y + 4.4, size: 13.2)
            return
        }
        // The Mac's 정보 is the app icon.
        if page == .about {
            canvas.icon(.app, x: x, y: y, size: 22)
            return
        }
        canvas.icon(page == .general ? .generalPage : page == .notch ? .notchPage : .securityPage, x: x, y: y, size: 22)
    }

    /// Codex's logo is a template: drawn in the text's colour, as the Mac tints it.
    private func mark(_ agent: ClosedWingAgent, x: Double, y: Double, size: Double, alpha: Double = 1) {
        canvas.icon(AgentIcon.of(agent), x: x, y: y, size: size, tint: agent == .codex ? text : nil, alpha: alpha)
    }

    private func drawCaptionButtons() {
        let top = 0.0, h = Self.captionHeight, w = Self.captionButton
        let close = Self.width - w, maximize = close - w, minimize = maximize - w
        if hovering(.close) { canvas.roundRect(close, top, w, h, radius: 0, fill: ((196, 43, 28), 1)) }
        if hovering(.minimize) { canvas.roundRect(minimize, top, w, h, radius: 0, fill: (primary, 0.06)) }
        let ink = text, mid = h / 2
        canvas.line(minimize + 18, mid, minimize + 28, mid, width: 1, rgb: ink)
        // A fixed-size window: maximize is there, greyed, as Windows draws it.
        canvas.roundRect(maximize + 18, mid - 5, 10, 10, radius: 1.5, stroke: (ink, 0.35))
        let x = close + 18, closeInk: RGB = hovering(.close) ? (255, 255, 255) : ink
        canvas.line(x, mid - 5, x + 10, mid + 5, width: 1, rgb: closeInk)
        canvas.line(x, mid + 5, x + 10, mid - 5, width: 1, rgb: closeInk)
        hits.append((minimize, top, w, h, .minimize))
        hits.append((close, top, w, h, .close))
    }

    private func drawDetail() {
        let left = Self.detailLeft, width = Self.detailWidth
        canvas.text(page.title, size: 15, weight: 700, x: left, y: 26, rgb: text)
        var y = 54.0
        for section in sections(page) {
            if let header = section.header {
                canvas.text(header, size: 13, weight: 600, x: left + 2, y: y + 8, rgb: text)
                y += 22
            }
            let heights = section.rows.map { rowHeight($0, width: width) }
            let cardHeight = heights.reduce(0, +)
            canvas.roundRect(left, y, width, cardHeight, radius: 10, fill: (dark ? (43, 43, 45) : (255, 255, 255), 1),
                             stroke: (primary, dark ? 0.1 : 0.08))
            var top = y
            for (index, row) in section.rows.enumerated() {
                if index > 0 { canvas.roundRect(left + 12, top, width - 12, 1, radius: 0, fill: (primary, dark ? 0.1 : 0.08)) }
                draw(row, left: left, top: top, width: width, height: heights[index])
                top += heights[index]
            }
            y += cardHeight
            if let footer = section.footer {
                for line in canvas.wrap(footer, size: 11, width: width - 4) {
                    canvas.text(line, size: 11, x: left + 2, y: y + 13, rgb: secondary)
                    y += 15
                }
                y += 4
            }
            y += 18
        }
    }

    private static let switchWidth = 38.0

    private func captionLines(_ row: Row, width: Double) -> [String] {
        row.caption.isEmpty ? [] : canvas.wrap(row.caption, size: 11, width: width - 24 - Self.switchWidth - 12)
    }

    private func rowHeight(_ row: Row, width: Double) -> Double {
        switch row.kind {
        case .identity: return 56
        case .app: return 76
        default: break
        }
        let lines = captionLines(row, width: width).count
        return max(38, 9 + 17 + (lines > 0 ? 2 + Double(lines) * 15 : 0) + 9)
    }

    private func draw(_ row: Row, left: Double, top: Double, width: Double, height: Double) {
        let enabled = row.needs.map { settings[$0] } ?? true
        let fade = enabled ? 1.0 : 0.4
        let switchX = left + width - 12 - Self.switchWidth, switchY = top + height / 2 - 11
        switch row.kind {
        case .identity(let agent, let setting):
            mark(agent, x: left + 12, y: top + 13, size: 30)
            canvas.text(row.title, size: 14, weight: 600, x: left + 54, y: top + 20, rgb: text)
            canvas.text(status(agent), size: 11, x: left + 54, y: top + 37, rgb: secondary)
            drawSwitch(settings[setting], x: switchX, y: switchY, alpha: 1)
            hits.append((switchX - 6, switchY - 6, Self.switchWidth + 12, 34, .toggle(setting)))
        case .toggle(let setting):
            drawText(row, left: left, top: top, width: width, alpha: fade)
            drawSwitch(settings[setting], x: switchX, y: switchY, alpha: fade)
            if enabled { hits.append((switchX - 6, switchY - 6, Self.switchWidth + 12, 34, .toggle(setting))) }
        case .login:
            drawText(row, left: left, top: top, width: width, alpha: fade)
            drawSwitch(LoginItem.isOn, x: switchX, y: switchY, alpha: fade)
            hits.append((switchX - 6, switchY - 6, Self.switchWidth + 12, 34, .login))
        case .choice(let choice):
            drawText(row, left: left, top: top, width: width, alpha: 1)
            drawPicker(choice, right: left + width - 12, middle: top + height / 2)
        case .app:
            canvas.icon(.app, x: left + 12, y: top + 12, size: 52)
            canvas.text(row.title, size: 15, weight: 600, x: left + 76, y: top + 22, rgb: text)
            canvas.text(L("버전 \(appVersion)", "Version \(appVersion)"), size: 12, x: left + 76, y: top + 40, rgb: secondary)
            canvas.text(L("개발자 Clang_error", "Developer: Clang_error"), size: 11, x: left + 76, y: top + 56, rgb: secondary)
        case .update:
            drawText(row, left: left, top: top, width: width, alpha: 1)
            if let title = update().button { drawButton(title, right: left + width - 12, middle: top + height / 2, action: .update) }
        }
    }

    /// The Mac's bordered push button.
    private func drawButton(_ title: String, right: Double, middle: Double, action: Action) {
        let w = canvas.textWidth(title, size: 13) + 24, h = 24.0, x = right - w, y = middle - h / 2
        canvas.roundRect(x, y, w, h, radius: 6, fill: (primary, hovering(action) ? 0.12 : 0.07), stroke: (primary, dark ? 0.1 : 0.08))
        canvas.text(title, size: 13, x: x + 12, y: middle, rgb: text)
        hits.append((x, y, w, h, action))
    }

    private func drawText(_ row: Row, left: Double, top: Double, width: Double, alpha: Double) {
        let lines = captionLines(row, width: width)
        let titleY = lines.isEmpty ? top + rowHeight(row, width: width) / 2 : top + 9 + 8.5
        canvas.text(row.title, size: 13, x: left + 12, y: titleY, rgb: text, alpha: alpha)
        for (index, line) in lines.enumerated() {
            canvas.text(line, size: 11, x: left + 12, y: top + 9 + 17 + 2 + 7.5 + Double(index) * 15, rgb: secondary, alpha: alpha)
        }
    }

    /// Where each choice's value sits, for its menu to open under.
    private var choiceBoxes: [(choice: Choice, box: (x: Double, y: Double, w: Double, h: Double))] = []

    /// The Mac's menu picker: the value and an up-down chevron, a faint box under it on hover.
    private func drawPicker(_ choice: Choice, right: Double, middle: Double) {
        let value = choice.names[choice.picked]
        let textWidth = canvas.textWidth(value, size: 13)
        let w = textWidth + 8 + 8 + 16, h = 24.0, x = right - w + 6, y = middle - h / 2
        choiceBoxes.append((choice, (x, y, w, h)))
        if hovering(.choice(choice)) { canvas.roundRect(x, y, w, h, radius: 6, fill: (primary, 0.06)) }
        canvas.text(value, size: 13, x: x + 8, y: middle, rgb: secondary)
        let cx = x + 8 + textWidth + 8 + 4
        for (dy, flip) in [(-3.5, -1.0), (3.5, 1.0)] {
            canvas.line(cx - 3, middle + dy - 1.5 * flip, cx, middle + dy + 1.5 * flip, width: 1.2, rgb: secondary)
            canvas.line(cx, middle + dy + 1.5 * flip, cx + 3, middle + dy - 1.5 * flip, width: 1.2, rgb: secondary)
        }
        hits.append((x, y, w, h, .choice(choice)))
    }

    /// The Mac's switch: a 38 × 22 capsule, the knob at the end it's turned to.
    private func drawSwitch(_ on: Bool, x: Double, y: Double, alpha: Double) {
        let track: (RGB, Double) = on ? (accent, alpha) : (primary, (dark ? 0.16 : 0.09) * alpha)
        canvas.roundRect(x, y, Self.switchWidth, 22, radius: 11, fill: track)
        let knob = on ? x + Self.switchWidth - 11 : x + 11
        canvas.circle(x: knob, y: y + 11.5, radius: 9.5, rgb: (0, 0, 0), alpha: 0.12 * alpha)
        canvas.circle(x: knob, y: y + 11, radius: 9, rgb: (255, 255, 255), alpha: max(alpha, on ? alpha : 0.9))
    }
}
