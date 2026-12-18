import Foundation
import WinSDK

// Per-monitor DPI, so the pill is drawn at the display's real pixels.
SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))

let demo = CommandLine.arguments.contains("--demo")
// The uninstaller's last call before the files go: the hooks and the login item go with the app.
if CommandLine.arguments.contains("--uninstall") {
    try? ClaudeHooks.remove()
    try? GeminiHooks.remove(from: GeminiWatcher.hooksFile)
    try? CodexAnswerHook.sync(enabled: false)
    LoginItem.set(false)
    exit(0)
}
// One copy: the login item and a start by hand would make two notches.
if !demo {
    _ = CreateMutexW(nil, false, Array("Local\\ClangNotchWin".utf16) + [0])
    if GetLastError() == DWORD(ERROR_ALREADY_EXISTS) { exit(0) }
}
let pill = Pill()
/// A click on the notch, for the loop to act on.
var clicked = false
/// Wheel turns over the notch not yet acted on, in WHEEL_DELTA units (120 a notch).
var wheel = 0
pill.display = settings.notchDisplay
pill.create { hwnd, message, wParam, lParam in
    switch message {
    case UINT(WM_DESTROY): PostQuitMessage(0); return 0
    // A click takes no focus from the app in front.
    case UINT(WM_MOUSEACTIVATE): return LRESULT(MA_NOACTIVATE)
    case UINT(WM_LBUTTONDOWN): clicked = true; return 0
    case UINT(WM_MOUSEWHEEL): wheel += Int(Int16(truncatingIfNeeded: Int(wParam >> 16))); return 0
    default: return DefWindowProcW(hwnd, message, wParam, lParam)
    }
}
/// A click on the tray icon, for the loop to show its menu, and what was picked in it.
var trayClicked = false
var trayPicked: Tray.Command?
let tray = Tray()
tray.create { hwnd, message, wParam, lParam in
    if message == Tray.message {
        let event = UINT(UInt(bitPattern: Int(lParam)) & 0xFFFF)
        if event == UINT(WM_LBUTTONUP) || event == UINT(WM_RBUTTONUP) { trayClicked = true }
        return 0
    }
    if message == UINT(WM_COMMAND) { trayPicked = Tray.Command(rawValue: Int(wParam & 0xFFFF)); return 0 }
    if message == Tray.taskbarCreated { tray.add(); return 0 }
    return DefWindowProcW(hwnd, message, wParam, lParam)
}

func quit() -> Never {
    tray.remove()
    exit(0)
}

/// The window lets clicks through except over the notch, as the Mac's panel toggles
/// `ignoresMouseEvents` from the cursor's place.
var takesClicks = false
/// When the cursor left the open notch: it closes a moment later, as the Mac's does on leaving.
var leftOpenAt: Date?
/// When the 완료 드롭다운 folds: 5 s after it came down (and the 0.5 s it takes to), held while read.
var peekFoldAt: Date?
/// A finish whose session is in front shows Done in the wings for 3 s instead of the dropdown.
var doneFlashAt: Date?
var doneFlashAgent = ClosedWingAgent.claude
var handledDone: Foundation.UUID?
var handledCodexDone: Foundation.UUID?
var handledGeminiDone: Foundation.UUID?
/// A Done that came while a request held the dropdown: it comes down after, if still fresh.
var pendingDone: DoneNotice?
func track(now: Date) {
    var cursor = POINT()
    GetCursorPos(&cursor)
    pill.cursor = cursor
    var box = pill.hitBox
    let over = PtInRect(&box, cursor)
    pill.hovered = over
    // Reading the 완료 드롭다운 holds it; leaving it folds it 1.5 s later. A request stays till answered.
    if pill.peekDown, case .done = pill.peek {
        if over { peekFoldAt = nil } else if peekFoldAt == nil { peekFoldAt = now.addingTimeInterval(1.5) }
        if let at = peekFoldAt, now >= at { pill.fold(); peekFoldAt = nil }
    }
    if pill.isOpen, !over {
        if let left = leftOpenAt {
            if now.timeIntervalSince(left) > 0.15 { pill.close(); leftOpenAt = nil }
        } else {
            leftOpenAt = now
        }
    } else {
        leftOpenAt = nil
    }
    guard over != takesClicks, let hwnd = pill.hwnd else { return }
    takesClicks = over
    let style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE)
    let transparent = LONG_PTR(0x0000_0020)
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, over ? style & ~transparent : style | transparent)
}

/// The Mac's `scheduleClosedLabelTransition`: a new name shows at once, then holds 1.5 s so its
/// change can be seen; names that come meanwhile give way to the newest.
struct LabelPace {
    private(set) var shown = ""
    private var heldUntil = Date.distantPast

    mutating func follow(_ label: String, hasContent: Bool, now: Date) -> String {
        guard hasContent else { shown = ""; heldUntil = .distantPast; return shown }
        if shown.isEmpty || (label != shown && now >= heldUntil) {
            if !shown.isEmpty { heldUntil = now.addingTimeInterval(1.5) }
            shown = label
        }
        return shown
    }
}
var labelPace = LabelPace()

let claude = ClaudeWatcher()
let codex = CodexWatcher()
let gemini = GeminiWatcher()
let geminiLimits = GeminiLimits()
let hookServer = HookServer()
let claudeUsage = ClaudeUsage()
let permissions = PermissionQueue()
let questions = QuestionQueue()
let chatQuestions = ChatQuestions()

/// Sessions a question hook, or one read from the transcript, waits in.
func hookedSessions() -> Set<String> {
    Set(questions.items.map(\.notice.sessionId) + [claudeReadQuestion, claudeWait, codexQuestion].compactMap { $0?.sessionId })
}

/// Those, and the sessions that asked in chat.
func askingSessions() -> Set<String> { hookedSessions().union(chatQuestions.items.map(\.sessionId)) }

/// The facts the shared wing layout reads, gathered as the Mac's `closedWingInput` gathers them.
func wingInput(now: Date) -> ClosedWingInput {
    var input = ClosedWingInput()
    let asking = askingSessions()
    /// A session of the agent works that isn't one a question waits in.
    func worksBeside(_ rows: [(row: SessionRow, at: Date)]) -> Bool { rows.contains { $0.row.working && !asking.contains($0.row.id) } }
    if settings[.claude] {
        input.claude.isQuestionWaiting = claude.current?.isAwaitingInput == true || chatQuestions.has(.claude)
        input.claude.worksBesideQuestion = worksBeside(claude.rows)
    }
    if settings[.codex] {
        input.codex.isQuestionWaiting = codex.current?.pendingInputRequest != nil || chatQuestions.has(.codex)
        input.codex.worksBesideQuestion = worksBeside(codex.rows)
    }
    if settings[.gemini] {
        input.gemini.isQuestionWaiting = chatQuestions.has(.gemini)
        input.gemini.worksBesideQuestion = worksBeside(gemini.rows)
    }
    if settings[.claude], let state = claude.current {
        let tool: (ClaudeToolExecution) -> ClosedWingInput.Tool = {
            .init(name: $0.displayName, isRunning: $0.isRunning, duration: $0.isRunning ? "" : $0.formattedDuration)
        }
        input.claude.isActive = true
        input.claude.isWorking = true
        input.claude.activeTool = state.activeTools.first.map(tool)
        if !state.isThinking, let recent = state.recentTools.first, let end = recent.endTime, now.timeIntervalSince(end) < 5 {
            input.claude.recentTool = tool(recent)
        }
        input.claude.iconCount = 1
        // Subagents running on after the turn: their time.
        input.claude.turnStart = state.turnStartTime ?? claude.subagentStart
    }
    if settings[.codex], let state = codex.current {
        let tool: (CodexToolExecution) -> ClosedWingInput.Tool = {
            .init(name: $0.toolName, isRunning: $0.isRunning, duration: $0.isRunning ? "" : $0.formattedDuration)
        }
        input.codex.isActive = true
        input.codex.isWorking = true
        input.codex.activeTool = state.activeTools.first.map(tool)
        if !state.isThinking, let recent = state.recentTools.first, let end = recent.endTime, now.timeIntervalSince(end) < 5 {
            input.codex.recentTool = tool(recent)
        }
        input.codex.iconCount = 1
        input.codex.turnStart = state.turnStartTime
    }
    if settings[.gemini], let state = gemini.current {
        let tool: (GeminiToolExecution) -> ClosedWingInput.Tool = {
            .init(name: $0.displayName, isRunning: $0.isRunning, duration: $0.isRunning ? "" : $0.formattedDuration)
        }
        input.gemini.isActive = true
        input.gemini.isWorking = true
        input.gemini.activeTool = state.activeTool.map(tool)
        if !state.isThinking, let recent = state.recentTools.first, let end = recent.endTime, now.timeIntervalSince(end) < 5 {
            input.gemini.recentTool = tool(recent)
        }
        input.gemini.iconCount = 1
        input.gemini.turnStart = state.turnStartTime
    }
    input.needsPermission = settings[.claude] && claude.needsPermission
    if let at = doneFlashAt, now.timeIntervalSince(at) < 3 { input.done = doneFlashAgent }
    return input
}

/// A session's title and folder, from whichever agent's it is.
func label(for id: String) -> SessionLabel {
    codex.owns(id) ? codex.label(for: id) : gemini.owns(id) ? gemini.label(for: id) : claude.label(for: id)
}

/// `--demo` walks through wing states without an agent, to look at the motion.
func demoInput(_ t: Double, start: Date) -> ClosedWingInput {
    var input = ClosedWingInput()
    let steps: [(String?, Bool)] = [(nil, false), ("", false), ("Bash", false), ("Read", false), ("WebFetch", false),
                                    ("Edit", false), (nil, true), (nil, false)]
    let (tool, done) = steps[Int(t / 2.5) % steps.count]
    if let tool {
        input.claude.isActive = true
        input.claude.isWorking = true
        input.claude.iconCount = 2
        input.claude.turnStart = start
        if !tool.isEmpty { input.claude.activeTool = .init(name: tool) }
    }
    if done { input.done = .claude }
    input.claude.isQuestionWaiting = chatQuestions.has(.claude)
    let codexTools = ["Shell", "Read", "Edit", "Search"]
    input.codex.isActive = true
    input.codex.isWorking = true
    input.codex.iconCount = 1
    input.codex.turnStart = start.addingTimeInterval(-40)
    input.codex.activeTool = .init(name: codexTools[Int(t / 3.5) % codexTools.count])
    input.gemini.isActive = true
    input.gemini.isWorking = true
    input.gemini.iconCount = 1
    input.gemini.turnStart = start.addingTimeInterval(-15)
    return input
}

/// `--demo-drop chat` or `--demo-drop done` brings that dropdown down in the demo, to look at it;
/// `--demo-drop wing` leaves the chat question in the wings.
let demoDrop = CommandLine.arguments.firstIndex(of: "--demo-drop")
    .flatMap { CommandLine.arguments.indices.contains($0 + 1) ? CommandLine.arguments[$0 + 1] : nil }
var demoDropped = false
func dropDemo(now: Date) {
    guard demo, !demoDropped, now.timeIntervalSince(launched) > 1.5 else { return }
    demoDropped = true
    let label = SessionLabel(title: "Upload retries", folder: "orbit-api")
    switch demoDrop {
    case "chat", "wing":
        let turn = CompletedTurn(sessionId: "orbit", answer: "업로드 재시도를 넣었습니다.\n\n어느 쪽으로 갈지 골라 주세요.\n1. 지수 백오프로 세 번\n2. 고정 간격으로 다섯 번",
                                 elapsed: 42)
        if let item = chatQuestions.evaluate(turn, agent: .claude, asksByHook: false, label: label,
                                             goTitle: L("터미널 열기", "Open terminal"), now: now) {
            if demoDrop == "wing" { item.folded = true } else { pill.drop(.chat(item), now: now) }
        }
    case "done":
        let turn = CompletedTurn(sessionId: "orbit", answer: "업로드 클라이언트에 재시도를 넣고 테스트를 돌렸습니다.", elapsed: 42)
        pill.drop(.done(DoneNotice(turn: turn, agent: .claude, label: label, window: GetDesktopWindow(),
                                   buttonTitle: L("터미널 열기", "Open terminal"), at: now)), now: now)
    default:
        break
    }
}

/// The demo's sessions: Claude's follows the wings with two subagents under it, Codex and
/// Gemini work beside it, one more sits quiet.
func demoRows(_ input: ClosedWingInput, now: Date) -> [SessionRow] {
    let working = input.claude.isWorking
    let subagents = working ? [
        ClaudeSubagent(id: "explore", description: "Find the upload tests", agentType: "Explore", awaitedToolUseId: nil,
                       tool: ClaudeToolExecution(id: "grep", toolName: "Grep", argument: "retryUpload", startTime: now)),
        ClaudeSubagent(id: "review", description: "Review the backoff change", agentType: "code-reviewer",
                       awaitedToolUseId: nil, tool: nil),
    ] : []
    return [
        SessionRow(id: "orbit", agent: .claude, name: "orbit-api", model: "Opus 5.5", app: "Terminal",
                   activity: working ? input.claude.activeTool?.name ?? "Thinking" : "Add retry to the upload client",
                   working: working, subagents: subagents),
        SessionRow(id: "atlas", agent: .codex, name: "atlas-cli", model: "GPT-6.2 Astra", app: "Codex app",
                   activity: input.codex.activeTool?.name ?? "Thinking", working: true),
        SessionRow(id: "nova", agent: .gemini, name: "nova-web", model: "Gemini 3.5 Pro", app: "Terminal",
                   activity: "Thinking", working: true),
        SessionRow(id: "notch", agent: .claude, name: "clangnotch-windows", model: "Opus 5.5", app: "VS Code",
                   activity: "Pill draws the shared wing layout", working: false),
    ]
}

/// The demo's limits: a 5-hour window at an easy pace and a weekly one heading for its cap.
func demoLimits(_ now: Date) -> [AgentLimits] {
    func cell(_ period: String, percent: Double, left: TimeInterval, rate: Double) -> LimitCell {
        let forecast = UsagePaceRules.forecast(percent: percent, rate: rate, remaining: left)
        return LimitCell(period: period, percent: percent, resetsAt: now.addingTimeInterval(left), blocked: false,
                         forecast: forecast, projected: min(percent + rate * left, 100) / 100)
    }
    return [AgentLimits(five: cell(L("5시간", "5h"), percent: 42, left: 2 * 3_600 + 240, rate: 6.0 / 3_600),
                        week: cell(L("주간", "Weekly"), percent: 71, left: 2 * 86_400 + 5 * 3_600, rate: 1.2 / 3_600)),
            AgentLimits(agent: .codex, five: cell(L("5시간", "5h"), percent: 18, left: 3 * 3_600, rate: 3.0 / 3_600),
                        week: cell(L("주간", "Weekly"), percent: 36, left: 4 * 86_400, rate: 0.3 / 3_600)),
            AgentLimits(agent: .gemini, five: cell(L("5시간", "5h"), percent: 9, left: 4 * 3_600 + 1_800, rate: 1.5 / 3_600),
                        week: cell(L("주간", "Weekly"), percent: 24, left: 3 * 86_400 + 6 * 3_600, rate: 0.25 / 3_600))]
}

/// `--trace` writes each change of what the wings and the session rows show to
/// %TEMP%\clangnotch-trace.log, to check the readers without looking at the screen.
let trace: FileHandle? = {
    guard CommandLine.arguments.contains("--trace") else { return nil }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("clangnotch-trace.log")
    FileManager.default.createFile(atPath: url.path, contents: nil)
    return try? FileHandle(forWritingTo: url)
}()
var traced: String?
func record(_ layout: ClosedWingLayout, now: Date) {
    guard let trace else { return }
    let text = layout.hasAnyContent
        ? "\(layout.sourceLabel) [\(layout.left.map(\.id).joined(separator: " "))] [\(layout.right.map(\.id).joined(separator: " "))] wing \(Int(layout.wingWidth))"
        : "-"
    guard text != traced else { return }
    traced = text
    trace.write(Data("\(ISO8601DateFormatter().string(from: now)) \(text)\n".utf8))
}
var tracedRows: [SessionRow] = []
func record(_ rows: [SessionRow], now: Date) {
    guard let trace, rows != tracedRows else { return }
    tracedRows = rows
    for row in rows {
        trace.write(Data("\(ISO8601DateFormatter().string(from: now)) row \(row.name) | \(row.model ?? "-") | \(row.app ?? "-") | \(row.activity)\n".utf8))
    }
}

/// A finished session: the 확인 필요 드롭다운 when it ended on a question in chat, else the 완료
/// 드롭다운; neither drops while its window is in front or the notch is open.
func finished(_ turn: CompletedTurn, agent: ClosedWingAgent, now: Date) {
    let window = SessionWindow.find(session: turn.sessionId)
    if let asked = chatQuestions.evaluate(turn, agent: agent, asksByHook: hookedSessions().contains(turn.sessionId),
                                          label: label(for: turn.sessionId), goTitle: goTitle(turn.sessionId), now: now) {
        // Its chime comes with the other questions' (`followAttention`).
        asked.folded = pill.isOpen || SessionWindow.isInFront(window)
        trace?.write(Data("\(ISO8601DateFormatter().string(from: now)) chat question \(asked.sessionId.prefix(8)) folded \(asked.folded) | \(asked.question) | \(asked.choices.count) choices\n".utf8))
        return
    }
    guard !pill.isOpen else { return }
    Sounds.play(.done)
    if SessionWindow.isInFront(window) {
        doneFlashAt = now
        doneFlashAgent = agent
        return
    }
    let title = window == nil ? L("확인", "OK") : goTitle(turn.sessionId)
    let notice = DoneNotice(turn: turn, agent: agent, label: label(for: turn.sessionId), window: window, buttonTitle: title, at: now)
    if permissions.first != nil || questions.first != nil || claudeReadQuestion != nil || codexQuestion != nil
        || chatQuestions.shown != nil {
        pendingDone = notice
    } else {
        dropDone(notice, now: now)
    }
    trace?.write(Data("\(ISO8601DateFormatter().string(from: now)) peek \(notice.label.title ?? "-") | \(notice.label.folder) | \(turn.headline ?? "-") | window \(window != nil) | \(title)\n".utf8))
}

/// The way to the session's window: its app for the desktop app and VS Code, else its terminal.
func goTitle(_ sessionId: String) -> String {
    if codex.owns(sessionId) { return codex.isApp(sessionId) ? L("GUI 열기", "Open app") : L("터미널 열기", "Open terminal") }
    let entrypoint = claude.entrypoint(for: sessionId)
    return entrypoint == .desktop || entrypoint == .vscode ? L("GUI 열기", "Open app") : L("터미널 열기", "Open terminal")
}

func dropDone(_ notice: DoneNotice, now: Date) {
    pill.drop(.done(notice), now: now)
    peekFoldAt = now.addingTimeInterval(5.5)
}

if !demo {
    hookServer.start()
    hooksFollowSettings()
}

/// Our hook entries are in the agents' settings only while their switches are on.
func hooksFollowSettings() {
    do { try ClaudeHooks.sync(permission: settings[.claude] && settings[.claudeHooks], notification: settings[.claude]) } catch {
        trace?.write(Data("hook update failed: \(error)\n".utf8))
    }
    do { try settings[.gemini] ? gemini.installHooks() : gemini.removeHooks() } catch {
        trace?.write(Data("gemini hook update failed: \(error)\n".utf8))
    }
    do { try CodexAnswerHook.sync(enabled: settings[.codex] && settings[.codexAnswers]) } catch {
        trace?.write(Data("codex hook update failed: \(error)\n".utf8))
    }
}

func accountStatus(_ agent: ClosedWingAgent) -> String {
    let on: Bool, count: Int, found: Bool, what: String
    let home = FileManager.default.homeDirectoryForCurrentUser
    switch agent {
    case .claude:
        (on, count, what) = (settings[.claude], claude.rows.count, L("계정", "account"))
        found = ClaudeUsage.signedIn
    case .codex:
        (on, count, what) = (settings[.codex], codex.rows.count, L("계정", "account"))
        found = FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex/auth.json").path)
    case .gemini:
        (on, count, what) = (settings[.gemini], gemini.rows.count, "Antigravity CLI")
        found = GeminiLimits.agy != nil
    }
    guard on else { return L("꺼짐", "Off") }
    return L("세션 \(count)개", "\(count) sessions") + ", "
        + (found ? L("\(what) 감지됨", "\(what) detected") : L("\(what) 감지 안 됨", "\(what) not detected"))
}

SettingsWindow.shared.status = accountStatus
SettingsWindow.shared.changed = { setting in
    switch setting {
    case .claude, .claudeHooks, .codex, .codexAnswers, .gemini: if !demo { hooksFollowSettings() }
    case .keepInFullScreen, .notchLiquidGlass, .detectChatQuestions, .claudeUsage, .claudeUsageOnMac, .codexUsage, .geminiUsage, .allowFlagged, .allowUnread,
         .checkForUpdates, .sounds, .muteWhenLocked: break
    }
}

let updater = Updater(feed: CommandLine.arguments.firstIndex(of: "--update-feed")
    .flatMap { CommandLine.arguments.indices.contains($0 + 1) ? URL(string: CommandLine.arguments[$0 + 1]) : nil })

/// 재시작해서 업데이트: the installer stops this copy, so it goes first.
func installUpdate() {
    if updater.install() { quit() }
    SettingsWindow.shared.refresh()
}

SettingsWindow.shared.update = {
    switch updater.state {
    case .idle: return (L("새 버전 확인", "Check for a new version"), L("지금 확인", "Check Now"))
    case .checking: return (L("확인 중…", "Checking…"), nil)
    case .upToDate: return (L("최신 버전 사용 중", "You're up to date"), L("지금 확인", "Check Now"))
    case .failed: return (L("확인 실패. 인터넷 연결 확인 필요.", "Couldn't check. Check your connection."), L("지금 확인", "Check Now"))
    case .available(let version): return (L("새 버전 \(version)", "Version \(version) available"), L("받기", "Download"))
    case .downloading(let version): return (L("새 버전 \(version) 받는 중…", "Downloading version \(version)…"), nil)
    case .ready(let version): return (L("새 버전 \(version) 준비됨", "Version \(version) is ready"), L("재시작해서 업데이트", "Restart to Update"))
    case .rejected(let version):
        return (L("새 버전 \(version)의 서명이 맞지 않아 설치 안 함.", "Version \(version) isn't signed as expected, so it isn't installed."),
                L("지금 확인", "Check Now"))
    case .installFailed:
        return (L("설치하지 못했습니다. 릴리스 페이지에서 받으세요.", "Couldn't install. Get it from the release page."), L("받기", "Download"))
    }
}
SettingsWindow.shared.updatePressed = {
    switch updater.state {
    case .ready: installUpdate()
    case .available, .installFailed: updater.openReleasePage()
    default: updater.checkNow()
    }
    SettingsWindow.shared.refresh()
}

/// The Codex question on show, as the Mac shows one when it can't answer from the notch.
var codexQuestion: QuestionNotice?
/// Folded with ✕: it stays away; another question from Codex comes down.
var dismissedCodexQuestions: Set<String> = []
let codexAnswers = CodexAnswers()
let codexSleeps = CodexSleeps()

/// The picks go back: Claude's through its held hook; Codex's through the sleep its turn waits in,
/// or its queue once the turn has ended.
func answer(_ notice: QuestionNotice) {
    guard notice.agent == .codex else {
        questions.answer(notice)
        return
    }
    dismissedCodexQuestions.insert(notice.requestId)
    codexQuestion = nil
    guard let text = CodexAnswers.reply(for: notice) else { return }
    if codexSleeps.deliver(sessionId: notice.sessionId, requestId: notice.requestId, reply: text, codex: codex) {
        codex.dismiss(requestId: notice.requestId)
        trace?.write(Data("\(ISO8601DateFormatter().string(from: Date())) codex answer \(notice.requestId.prefix(13)) handed to its sleep\n".utf8))
    } else {
        codexAnswers.queue(text, sessionId: notice.sessionId, requestId: notice.requestId)
    }
}

/// The question whose 직접 입력 row has the keyboard.
var typingIn: QuestionNotice?

func startTyping(_ notice: QuestionNotice) {
    guard notice.editing != notice.step, let frame = pill.customFieldFrame(notice), let hwnd = pill.hwnd else { return }
    if typingIn !== notice { stopTyping() }
    notice.editing = notice.step
    typingIn = notice
    AnswerField.shared.show(owner: hwnd, frame: frame, text: notice.customText[notice.step] ?? "",
                            sizePx: pill.customFieldSize, rgb: pill.customFieldColor(notice))
}

/// The keyboard goes back; what was typed stays in the row. A typed answer emptied is no longer picked.
func stopTyping() {
    defer { AnswerField.shared.hide(); typingIn = nil }
    guard let notice = typingIn, let step = notice.editing else { return }
    notice.editing = nil
    let text = AnswerField.shared.text
    notice.customText[step] = text
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        notice.picks[step]?.remove(QuestionNotice.custom)
    }
}

/// Enter picks the typed answer as an option click would; an empty one does nothing.
func commitTyping(now: Date) {
    guard let notice = typingIn, let step = notice.editing else { return }
    let text = AnswerField.shared.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    stopTyping()
    notice.customText[step] = text
    if notice.questions[step].multiSelect {
        notice.picks[step, default: []].insert(QuestionNotice.custom)
    } else {
        notice.picks[step] = [QuestionNotice.custom]
        notice.advanceAt = now.addingTimeInterval(0.35)
    }
}

/// The text box follows its row, and goes with the question: answered, folded, replaced or hidden.
func followTyping(now: Date) {
    guard let notice = typingIn else { return }
    guard pill.peekDown, !pill.hidden, case .question(let shown) = pill.peek, shown === notice,
          notice.editing == notice.step, let frame = pill.customFieldFrame(notice) else {
        stopTyping()
        return
    }
    AnswerField.shared.place(frame)
    switch AnswerField.shared.takeEvent() {
    case .commit?: commitTyping(now: now)
    case .cancel?, .leave?: stopTyping()
    case nil: break
    }
}

/// ✕ or the way to the session: a question read from a session stays away.
func dismissWait(_ notice: QuestionNotice) {
    if notice === claudeWait { claude.dismissWait(notice.requestId, in: notice.sessionId); claudeWait = nil }
    if notice.agent == .claude, !notice.questions.isEmpty {
        dismissedClaudeQuestions.formUnion(claude.dismissQuestions(in: notice.sessionId))
        if notice === claudeReadQuestion { claudeReadQuestion = nil }
    }
    if notice.agent == .codex { dismissedCodexQuestions.insert(notice.requestId); codexQuestion = nil }
}

/// A wait Claude's Notification hook told of (an MCP form, a background agent): the 질문 드롭다운
/// with nothing to pick, only the way to the session.
var claudeWait: QuestionNotice?
func followClaudeWait(now: Date) {
    guard settings[.claude], let (id, request) = claude.inputWait else {
        claudeWait = nil
        return
    }
    guard claudeWait?.sessionId != id || claudeWait?.requestId != request.id else { return }
    let notice = QuestionNotice(sessionId: id, label: claude.label(for: id), questions: [], input: [:], receivedAt: now)
    notice.answerable = false
    notice.requestId = request.id
    notice.goTitle = goTitle(id)
    claudeWait = notice
}

/// A question read from a Claude session that no hook holds (the Claude app's, or one whose hook
/// let go), so, as the Mac shows a question it can't answer, it comes down to read, with the way
/// to the session.
var claudeReadQuestion: QuestionNotice?
var dismissedClaudeQuestions: Set<String> = []
/// When each session last had a question held by its hook. That question is the one the session
/// shows pending until Claude writes the answer: it doesn't come down again to read after the pick.
var heldClaudeQuestionAt: [String: Date] = [:]
func followClaudeReadQuestion(now: Date) {
    for item in questions.items { heldClaudeQuestionAt[item.notice.sessionId] = now }
    guard settings[.claude], let (id, request) = claude.readQuestion, !dismissedClaudeQuestions.contains(request.id),
          heldClaudeQuestionAt[id].map({ now.timeIntervalSince($0) >= 10 }) ?? true else {
        claudeReadQuestion = nil
        return
    }
    guard claudeReadQuestion?.requestId != request.id else { return }
    let notice = QuestionNotice(sessionId: id, label: claude.label(for: id), questions: request.questions, input: [:], receivedAt: now)
    notice.answerable = false
    notice.requestId = request.id
    notice.goTitle = goTitle(id)
    claudeReadQuestion = notice
}

func followCodexQuestion(now: Date) {
    guard settings[.codex], let (id, request) = codex.question, !request.questions.isEmpty,
          !dismissedCodexQuestions.contains(request.id) else {
        codexQuestion = nil
        return
    }
    guard codexQuestion?.requestId != request.id else { return }
    let notice = QuestionNotice(sessionId: id, label: codex.label(for: id), questions: request.questions, input: [:], receivedAt: now)
    notice.agent = .codex
    // As the Mac: the app's questions (async), each a single pick from its options.
    notice.answerable = settings[.codexAnswers] && request.isAsync
        && request.questions.allSatisfy { !$0.options.isEmpty && !$0.multiSelect }
    notice.requestId = request.id
    notice.goTitle = goTitle(id)
    codexQuestion = notice
}

/// A chat question goes once its session works again, leaves the list, or a question hook takes it.
func followChatQuestions() {
    guard settings[.detectChatQuestions] else {
        chatQuestions.clearAll()
        return
    }
    let rows = (settings[.claude] ? claude.rows : []) + (settings[.codex] ? codex.rows : []) + (settings[.gemini] ? gemini.rows : [])
    chatQuestions.sync(listed: Set(rows.map(\.row.id)), working: Set(rows.filter(\.row.working).map(\.row.id)), hooked: hookedSessions())
}

/// What waits on the user, by key: a permission request each, a question one per session (the
/// hook's and the transcript's are the same question). nil until the first pass, which stays quiet.
var chimed: Set<String>?
/// The sessions waiting when the reminder was last set, and when it is due.
var remindFor: Set<String> = []
var remindAt: Date?

/// The Mac's sounds and count for what waits on the user: 확인 필요 for each new request (a
/// permission only while the notch is closed), again every 답변 대기 시 다시 알림 minutes while
/// the same sessions wait and the notch is closed.
func followAttention(now: Date) {
    let asked = askingSessions()
    let requests = permissions.items.map(\.notice)
    if let chimed,
       asked.contains(where: { !chimed.contains("q" + $0) })
        || (!pill.isOpen && requests.contains { !chimed.contains("p" + $0.id.uuidString) }) {
        Sounds.play(.attention)
    }
    chimed = Set(requests.map { "p" + $0.id.uuidString } + asked.map { "q" + $0 })

    var waiting = Set(requests.map(\.sessionId)).union(asked)
    if settings[.claude] { waiting.formUnion(claude.permissionSessions) }
    pill.waitingCount = waiting.count
    let minutes = settings.attentionReminderMinutes
    if waiting != remindFor {
        remindFor = waiting
        remindAt = waiting.isEmpty || minutes == 0 ? nil : now.addingTimeInterval(Double(minutes * 60))
    } else if let due = remindAt, now >= due {
        if !pill.isOpen { Sounds.play(.attention) }
        remindAt = minutes == 0 ? nil : now.addingTimeInterval(Double(minutes * 60))
    }
}

/// The NEEDS YOU 카드 in the open notch: the request the dropdown would bring down.
func followNeeds() {
    guard pill.isOpen else {
        pill.needs = nil
        return
    }
    if let first = permissions.first {
        pill.needs = .permission(first, go: goTitle(first.sessionId))
    } else if let question = questions.first ?? claudeReadQuestion ?? claudeWait ?? codexQuestion {
        pill.needs = .question(question)
    } else if let item = chatQuestions.items.first {
        pill.needs = .chat(item)
    } else if settings[.claude], let id = claude.permissionSessions.first {
        pill.needs = .claudePrompt(sessionId: id, go: goTitle(id))
    } else {
        pill.needs = nil
    }
}

func clickNeeds(_ hit: Pill.NeedsHit, now: Date) {
    switch pill.needs {
    case .claudePrompt(let id, _)?:
        guard hit == .open || hit == .close else { break }
        claude.dismissPermission(in: id)
        if hit == .open {
            pill.close()
            if let window = SessionWindow.find(session: id) { SessionWindow.focus(window) }
        }
    case .permission(let notice, _)?:
        guard hit == .open || hit == .close else { break }
        // Claude's own prompt is where the answer goes now.
        permissions.decide(notice.id, .terminal)
        if hit == .open {
            pill.close()
            if let window = SessionWindow.find(session: notice.sessionId) { SessionWindow.focus(window) }
        }
    case .question(let notice)?:
        switch hit {
        case .close, .open:
            questions.release(notice)
            dismissWait(notice)
            if hit == .open {
                pill.close()
                if let window = SessionWindow.find(session: notice.sessionId) { SessionWindow.focus(window) }
            }
        case .option(let index):
            guard notice.advanceAt == nil, notice.questions.indices.contains(notice.step) else { break }
            if notice.questions[notice.step].multiSelect {
                notice.picks[notice.step, default: []].formSymmetricDifference([index])
            } else {
                notice.picks[notice.step] = [index]
                notice.advanceAt = now.addingTimeInterval(0.35)
            }
        case .next:
            guard notice.picks[notice.step]?.isEmpty == false else { break }
            if notice.step < notice.questions.count - 1 { notice.step += 1 } else { answer(notice) }
        }
    case .chat(let item)?:
        switch hit {
        case .close: chatQuestions.dismiss(item)
        case .open: openChatSession(item)
        default: break
        }
    case nil:
        break
    }
    followNeeds()
}

/// The way to a chat question's session: its window comes forward and the question waits in the
/// wings; with no window to go to, it is only acknowledged and goes.
func openChatSession(_ item: ChatQuestion) {
    guard let window = SessionWindow.find(session: item.sessionId) else {
        chatQuestions.dismiss(item)
        return
    }
    item.folded = true
    pill.close()
    SessionWindow.focus(window)
}

/// The 권한 드롭다운 for the oldest request, else the 질문 드롭다운, else the 확인 필요 드롭다운; when
/// the last one goes, a Done that waited or the fold. The open notch shows none: they come down once
/// it closes.
func updateDropdown(now: Date) {
    pill.permissionCount = permissions.items.count
    guard !pill.isOpen else { return }
    if let first = permissions.first {
        if pill.peekDown, case .permission(let shown) = pill.peek, shown.id == first.id { return }
        if pill.peekDown, case .done(let notice) = pill.peek { pendingDone = notice }
        pill.drop(.permission(first), now: now)
        peekFoldAt = nil
    } else if let question = questions.first ?? claudeReadQuestion ?? claudeWait ?? codexQuestion {
        if pill.peekDown, case .question(let shown) = pill.peek, shown === question { return }
        if pill.peekDown, case .done(let notice) = pill.peek { pendingDone = notice }
        pill.drop(.question(question), now: now)
        peekFoldAt = nil
    } else if let item = chatQuestions.shown {
        if pill.peekDown, case .chat(let shown) = pill.peek, shown === item { return }
        if pill.peekDown, case .done(let notice) = pill.peek { pendingDone = notice }
        pill.drop(.chat(item), now: now)
        peekFoldAt = nil
    } else if pill.peekDown, pill.holdsRequest {
        if let pending = pendingDone, now.timeIntervalSince(pending.at) < 60 {
            dropDone(DoneNotice(turn: pending.turn, agent: pending.agent, label: pending.label, window: pending.window,
                                buttonTitle: pending.buttonTitle, at: now), now: now)
        } else {
            pill.fold()
        }
        pendingDone = nil
    }
}

let launched = Date()
/// What the settings window's agent pages last showed, to redraw it when a count changes.
var shownStatuses: [String] = []
var lastPoll = Date.distantPast
var lastFrame = Date()
var message = MSG()
while true {
    while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) {
        if message.message == UINT(WM_QUIT) { quit() }
        TranslateMessage(&message)
        DispatchMessageW(&message)
    }
    let now = Date()
    track(now: now)
    // A single pick has shown, in the dropdown or the NEEDS YOU 카드: the next question, or the answer.
    var advancing: QuestionNotice?
    if pill.peekDown, case .question(let notice) = pill.peek { advancing = notice }
    if pill.isOpen, case .question(let notice)? = pill.needs { advancing = notice }
    if let notice = advancing, let at = notice.advanceAt, now >= at {
        notice.advanceAt = nil
        if notice.step < notice.questions.count - 1 {
            notice.step += 1
        } else {
            answer(notice)
            updateDropdown(now: now)
        }
    }
    if clicked {
        clicked = false
        if pill.peekDown {
            var cursor = POINT()
            GetCursorPos(&cursor)
            let hit = pill.dropdownHit(at: cursor)
            switch pill.peek {
            case .done(let notice):
                if hit == .close { pill.fold() }
                if hit == .open {
                    // Fold first, as the Mac does, then the session's window comes forward.
                    pill.fold()
                    if let window = notice.window { SessionWindow.focus(window) }
                }
            case .permission(let notice):
                switch hit {
                case .close:
                    permissions.decide(notice.id, .terminal)
                case .terminal:
                    // Claude's own prompt is where the answer goes now.
                    permissions.decide(notice.id, .terminal)
                    if let window = SessionWindow.find(session: notice.sessionId) { SessionWindow.focus(window) }
                case .expand:
                    pill.expandPermission(notice)
                case .deny, .allow:
                    // A click meant for the request before this one can land here just after it.
                    guard now.timeIntervalSince(pill.peekShownAt) >= 0.5 else { break }
                    permissions.decide(notice.id, hit == .allow ? .allow : .deny)
                default:
                    break
                }
                updateDropdown(now: now)
            case .question(let notice):
                if hit != .custom { stopTyping() }
                switch hit {
                case .close:
                    questions.release(notice)
                    dismissWait(notice)
                case .terminal:
                    questions.release(notice)
                    dismissWait(notice)
                    if let window = SessionWindow.find(session: notice.sessionId) { SessionWindow.focus(window) }
                case .back:
                    notice.step = max(0, notice.step - 1)
                    notice.advanceAt = nil
                case .next:
                    if notice.step < notice.questions.count - 1 { notice.step += 1 } else { answer(notice) }
                case .resize:
                    notice.enlarged.toggle()
                case .custom:
                    guard now.timeIntervalSince(pill.peekShownAt) >= 0.5, notice.advanceAt == nil else { break }
                    startTyping(notice)
                case .option(let index):
                    // A click meant for the dropdown before this one, or a second one while a pick shows.
                    guard now.timeIntervalSince(pill.peekShownAt) >= 0.5, notice.advanceAt == nil else { break }
                    if notice.questions[notice.step].multiSelect {
                        notice.picks[notice.step, default: []].formSymmetricDifference([index])
                    } else {
                        notice.picks[notice.step] = [index]
                        notice.advanceAt = now.addingTimeInterval(0.35)
                    }
                default:
                    break
                }
                updateDropdown(now: now)
            case .chat(let item):
                switch hit {
                case .close, .clearNotice: chatQuestions.dismiss(item)
                case .confirm: item.confirming = true
                case .closeOnly: item.folded = true
                case .open: openChatSession(item)
                default: break
                }
                updateDropdown(now: now)
            case nil:
                break
            }
        } else if !pill.isOpen {
            pill.open()
        } else {
            var cursor = POINT()
            GetCursorPos(&cursor)
            if let hit = pill.needsHit(at: cursor) { clickNeeds(hit, now: now) }
            switch pill.headerButton(at: cursor) {
            case .settings?:
                pill.close()
                SettingsWindow.shared.show()
            case .quit?: quit()
            case nil: break
            }
            if let id = pill.sessionHit(at: cursor), let window = SessionWindow.find(session: id) {
                pill.close()
                SessionWindow.focus(window)
            }
        }
    }
    followTyping(now: now)
    // 알림도 지우기 and 창만 닫기 fold back to 확인 when the cursor leaves them.
    if pill.peekDown, case .chat(let item) = pill.peek, item.confirming, let pair = pill.chatPairBox(item), !pill.hovering(pair) {
        item.confirming = false
    }
    // Three lines a notch, down for a turn toward the user; a touchpad's small turns add up.
    if wheel != 0 {
        let lines = -wheel / 40
        wheel += lines * 40
        if pill.peekDown, case .permission(let notice) = pill.peek, lines != 0 { pill.scrollPermission(notice, by: lines) }
        if pill.isOpen, lines != 0 { pill.scrollList(by: lines) }
        if !pill.peekDown, !pill.isOpen { wheel = 0 }
    }
    if trayClicked {
        trayClicked = false
        var lines = [L("세션 \(pill.sessions.count)개", "\(pill.sessions.count) sessions")]
        for card in pill.limits {
            let name = card.agent == .claude ? "Claude" : card.agent == .codex ? "Codex" : "Gemini"
            lines.append(name + " " + [card.five, card.week].compactMap { $0 }.map { "\($0.period) \(Int($0.percent.rounded()))%" }
                .joined(separator: ", "))
        }
        var ready: String?
        if case .ready(let version) = updater.state { ready = version }
        tray.menu(lines: lines.filter { !$0.isEmpty }, update: ready, loginOn: LoginItem.isOn)
    }
    if let picked = trayPicked {
        trayPicked = nil
        switch picked {
        case .update: installUpdate()
        case .settings: SettingsWindow.shared.show()
        case .login: LoginItem.set(!LoginItem.isOn)
        case .quit: quit()
        }
    }
    if now.timeIntervalSince(lastPoll) >= 0.5 {
        lastPoll = now
        pill.announcing = now.timeIntervalSince(launched) < 4.6
        pill.display = settings.notchDisplay
        pill.followDpi()
        Motion.read()
        pill.hidden = !settings[.keepInFullScreen] && FullScreen.covers(pill.hwnd)
        pill.keepOnTop()
        pill.liquidGlass = settings[.notchLiquidGlass]
        if !demo, updater.poll(now: now, automatic: settings[.checkForUpdates]) { SettingsWindow.shared.refresh() }
        if pill.hidden, pill.isOpen { pill.close() }
        if !demo {
            if settings[.claude] { claude.poll(now: now) }
            if settings[.codex] { codex.poll(now: now) }
            let geminiHooks = hookServer.takeGemini()
            if settings[.gemini] {
                for body in geminiHooks { gemini.receive(body, now: now) }
                gemini.poll(now: now)
                if settings[.geminiUsage] { geminiLimits.poll(now: now) }
            }
            for body in hookServer.takeClaude() where settings[.claude] { claude.notify(body, now: now) }
            for held in hookServer.take() {
                // One sent before its hook came out: the terminal asks.
                guard settings[.claude], settings[.claudeHooks] else {
                    HookServer.reply(held, nil)
                    continue
                }
                if !questions.take(held, label: claude.label(for:), goTitle: goTitle, now: now) {
                    permissions.receive(held, now: now)
                }
            }
            if settings[.claude], settings[.claudeUsage] { claudeUsage.poll(now: now, besideMac: settings[.claudeUsageOnMac]) }
            questions.poll(now: now) { claude.asking(in: $0) }
            if settings[.codex], settings[.codexAnswers] {
                codexSleeps.poll(codex: codex, now: now) { codexAnswers.queue($1, sessionId: $0, requestId: "") }
            }
            for result in codexAnswers.take() {
                if result.sent {
                    codex.dismiss(requestId: result.requestId)
                } else if let window = SessionWindow.find(session: result.sessionId) {
                    // Not taken: the question is answered in the app, as the Mac opens it.
                    SessionWindow.focus(window)
                }
                trace?.write(Data("\(ISO8601DateFormatter().string(from: result.started)) codex answer \(result.requestId.prefix(13)) sent \(result.sent) in \(String(format: "%.1f", result.finished.timeIntervalSince(result.started)))s, seen \(String(format: "%.1f", now.timeIntervalSince(result.finished)))s later\n".utf8))
            }
            followClaudeWait(now: now)
            followClaudeReadQuestion(now: now)
            followCodexQuestion(now: now)
            followChatQuestions()
            permissions.poll(now: now) { claude.toolLanded(in: $0.sessionId, tool: $0.toolName, since: $0.receivedAt) }
            updateDropdown(now: now)
            followAttention(now: now)
            if settings[.claude], let done = claude.lastDone, done.turn.id != handledDone {
                handledDone = done.turn.id
                finished(done.turn, agent: .claude, now: now)
            }
            if settings[.codex], let done = codex.lastDone, done.id != handledCodexDone {
                handledCodexDone = done.id
                finished(done, agent: .codex, now: now)
            }
            if settings[.gemini], let done = gemini.lastDone, done.id != handledGeminiDone {
                handledGeminiDone = done.id
                finished(done, agent: .gemini, now: now)
            }
        }
        if demo { dropDemo(now: now) }
        var input = demo ? demoInput(now.timeIntervalSince(launched), start: launched) : wingInput(now: now)
        let wanted = ClosedWingLayout(input)
        input.shownLabel = labelPace.follow(wanted.sourceLabel, hasContent: wanted.hasAnyContent, now: now)
        let layout = ClosedWingLayout(input)
        record(layout, now: now)
        pill.show(layout, now: now)
        // The Mac glows for work really going on, and not while Done shows.
        pill.glows = (input.claude.isWorking || input.codex.isWorking || input.gemini.isWorking) && input.done == nil
        let glowing = [input.codex.isWorking ? ClosedWingAgent.codex : nil, input.claude.isWorking ? .claude : nil,
                       input.gemini.isWorking ? .gemini : nil].compactMap { $0 }
        if !glowing.isEmpty { pill.glowAgents = glowing }
        pill.glowWaiting = pill.peekDown && pill.holdsRequest
        let rows = (settings[.claude] ? claude.rows : []) + (settings[.codex] ? codex.rows : []) + (settings[.gemini] ? gemini.rows : [])
        let asking = askingSessions().union(permissions.items.map(\.notice.sessionId))
        pill.sessions = demo ? demoRows(input, now: now) : rows.sorted { $0.at > $1.at }.map {
            var row = $0.row
            row.waiting = row.waiting || asking.contains(row.id)
            return row
        }
        followNeeds()
        pill.limits = demo ? demoLimits(now) : [
            settings[.claude] && settings[.claudeUsage] ? claudeUsage.limits(now: now) : nil,
            settings[.codex] && settings[.codexUsage] ? codex.limits(now: now) : nil,
            settings[.gemini] && settings[.geminiUsage] ? geminiLimits.limits(now: now) : nil,
        ].compactMap { $0 }
        let statuses = [ClosedWingAgent.claude, .codex, .gemini].map(accountStatus)
        if statuses != shownStatuses {
            shownStatuses = statuses
            SettingsWindow.shared.refresh()
        }
        record(pill.sessions, now: now)
    }
    let dt = min(now.timeIntervalSince(lastFrame), 1.0 / 20)
    lastFrame = now
    if pill.isAnimating {
        pill.step(dt, now: now)
        // One frame per display refresh.
        DwmFlush()
    } else {
        pill.step(0, now: now)
        // The spinner and the elapsed time still move, and the cursor is followed: ten looks a second.
        MsgWaitForMultipleObjects(0, nil, false, 100, DWORD(QS_ALLINPUT))
        lastFrame = Date()
    }
}
