import Foundation
import WinSDK

// Per-monitor DPI, so the pill is drawn at the display's real pixels.
SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))

let demo = CommandLine.arguments.contains("--demo")
let pill = Pill()
/// A click on the notch, for the loop to act on.
var clicked = false
pill.create { hwnd, message, wParam, lParam in
    switch message {
    case UINT(WM_DESTROY): PostQuitMessage(0); return 0
    // A click takes no focus from the app in front.
    case UINT(WM_MOUSEACTIVATE): return LRESULT(MA_NOACTIVATE)
    case UINT(WM_LBUTTONDOWN): clicked = true; return 0
    default: return DefWindowProcW(hwnd, message, wParam, lParam)
    }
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
var handledDone: Foundation.UUID?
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
let hookServer = HookServer()
let claudeUsage = ClaudeUsage()
let permissions = PermissionQueue()
let questions = QuestionQueue()

/// The facts the shared wing layout reads, gathered as the Mac's `closedWingInput` gathers them.
func wingInput(_ watcher: ClaudeWatcher, now: Date) -> ClosedWingInput {
    var input = ClosedWingInput()
    if let state = watcher.current {
        let tool: (ClaudeToolExecution) -> ClosedWingInput.Tool = {
            .init(name: $0.displayName, isRunning: $0.isRunning, duration: $0.isRunning ? "" : $0.formattedDuration)
        }
        input.claude.isActive = true
        input.claude.isWorking = true
        input.claude.activeTool = state.activeTools.first.map(tool)
        if !state.isThinking, let recent = state.recentTools.first, let end = recent.endTime, now.timeIntervalSince(end) < 5 {
            input.claude.recentTool = tool(recent)
        }
        input.claude.isQuestionWaiting = state.isAwaitingInput
        input.claude.iconCount = 1
        input.claude.turnStart = state.turnStartTime
    }
    if let at = doneFlashAt, now.timeIntervalSince(at) < 3 { input.done = .claude }
    return input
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
        input.claude.iconCount = 1
        input.claude.turnStart = start
        if !tool.isEmpty { input.claude.activeTool = .init(name: tool) }
    }
    if done { input.done = .claude }
    return input
}

/// The demo's sessions: the one at work follows the wings, two more sit quiet.
func demoRows(_ input: ClosedWingInput) -> [SessionRow] {
    let working = input.claude.isWorking
    return [
        SessionRow(id: "orbit", name: "orbit-api", model: "Opus 5.5", app: "Terminal",
                   activity: working ? input.claude.activeTool?.name ?? "Thinking" : "Add retry to the upload client",
                   working: working),
        SessionRow(id: "atlas", name: "atlas-cli", model: "Sonnet 5.5", app: "Claude app",
                   activity: "Retry failed uploads with backoff", working: false),
        SessionRow(id: "notch", name: "clangnotch-windows", model: "Opus 5.5", app: "VS Code",
                   activity: "Pill draws the shared wing layout", working: false),
    ]
}

/// The demo's limits: a 5-hour window at an easy pace and a weekly one heading for its cap.
func demoLimits(_ now: Date) -> ClaudeLimits {
    func cell(_ period: String, percent: Double, left: TimeInterval, rate: Double) -> LimitCell {
        let forecast = UsagePaceRules.forecast(percent: percent, rate: rate, remaining: left)
        return LimitCell(period: period, percent: percent, resetsAt: now.addingTimeInterval(left), blocked: false,
                         forecast: forecast, projected: min(percent + rate * left, 100) / 100)
    }
    return ClaudeLimits(five: cell(L("5시간", "5h"), percent: 42, left: 2 * 3_600 + 240, rate: 6.0 / 3_600),
                        week: cell(L("주간", "Weekly"), percent: 71, left: 2 * 86_400 + 5 * 3_600, rate: 1.2 / 3_600))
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

/// A finished session: the 완료 드롭다운, unless its window is in front or the notch is open.
func finished(_ turn: CompletedTurn, now: Date) {
    guard !pill.isOpen else { return }
    let window = SessionWindow.find(session: turn.sessionId)
    if SessionWindow.isInFront(window) {
        doneFlashAt = now
        return
    }
    let title = window == nil ? L("확인", "OK") : goTitle(turn.sessionId)
    let notice = DoneNotice(turn: turn, label: claude.label(for: turn.sessionId), window: window, buttonTitle: title, at: now)
    if permissions.first != nil || questions.first != nil {
        pendingDone = notice
    } else {
        dropDone(notice, now: now)
    }
    trace?.write(Data("\(ISO8601DateFormatter().string(from: now)) peek \(notice.label.title ?? "-") | \(notice.label.folder) | \(turn.headline ?? "-") | window \(window != nil) | \(title)\n".utf8))
}

/// The way to the session's window: its app for the desktop app and VS Code, else its terminal.
func goTitle(_ sessionId: String) -> String {
    let entrypoint = claude.entrypoint(for: sessionId)
    return entrypoint == .desktop || entrypoint == .vscode ? L("GUI 열기", "Open app") : L("터미널 열기", "Open terminal")
}

func dropDone(_ notice: DoneNotice, now: Date) {
    pill.drop(.done(notice), now: now)
    peekFoldAt = now.addingTimeInterval(5.5)
}

if !demo {
    hookServer.start()
    do { try ClaudeHooks.install() } catch {
        trace?.write(Data("hook install failed: \(error)\n".utf8))
    }
}

/// The 권한 드롭다운 for the oldest request, else the 질문 드롭다운; when the last one goes, a Done
/// that waited or the fold. The open notch shows none: they come down once it closes.
func updateDropdown(now: Date) {
    pill.permissionCount = permissions.items.count
    guard !pill.isOpen else { return }
    if let first = permissions.first {
        if pill.peekDown, case .permission(let shown) = pill.peek, shown.id == first.id { return }
        if pill.peekDown, case .done(let notice) = pill.peek { pendingDone = notice }
        pill.drop(.permission(first), now: now)
        peekFoldAt = nil
    } else if let question = questions.first {
        if pill.peekDown, case .question(let shown) = pill.peek, shown === question { return }
        if pill.peekDown, case .done(let notice) = pill.peek { pendingDone = notice }
        pill.drop(.question(question), now: now)
        peekFoldAt = nil
    } else if pill.peekDown, pill.holdsRequest {
        if let pending = pendingDone, now.timeIntervalSince(pending.at) < 60 {
            dropDone(DoneNotice(turn: pending.turn, label: pending.label, window: pending.window,
                                buttonTitle: pending.buttonTitle, at: now), now: now)
        } else {
            pill.fold()
        }
        pendingDone = nil
    }
}

let launched = Date()
var lastPoll = Date.distantPast
var lastFrame = Date()
var message = MSG()
while true {
    while PeekMessageW(&message, nil, 0, 0, UINT(PM_REMOVE)) {
        if message.message == UINT(WM_QUIT) { exit(0) }
        TranslateMessage(&message)
        DispatchMessageW(&message)
    }
    let now = Date()
    track(now: now)
    // A single pick has shown: the next question, or the answer.
    if pill.peekDown, case .question(let notice) = pill.peek, let at = notice.advanceAt, now >= at {
        notice.advanceAt = nil
        if notice.step < notice.questions.count - 1 {
            notice.step += 1
        } else {
            questions.answer(notice)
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
                case .deny, .allow:
                    // A click meant for the request before this one can land here just after it.
                    guard now.timeIntervalSince(pill.peekShownAt) >= 0.5 else { break }
                    permissions.decide(notice.id, hit == .allow ? .allow : .deny)
                default:
                    break
                }
                updateDropdown(now: now)
            case .question(let notice):
                switch hit {
                case .close:
                    questions.release(notice)
                case .terminal:
                    questions.release(notice)
                    if let window = SessionWindow.find(session: notice.sessionId) { SessionWindow.focus(window) }
                case .back:
                    notice.step = max(0, notice.step - 1)
                    notice.advanceAt = nil
                case .next:
                    if notice.step < notice.questions.count - 1 { notice.step += 1 } else { questions.answer(notice) }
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
            case nil:
                break
            }
        } else if !pill.isOpen {
            pill.open()
        } else {
            var cursor = POINT()
            GetCursorPos(&cursor)
            if pill.clickQuits(at: cursor) { exit(0) }
        }
    }
    if now.timeIntervalSince(lastPoll) >= 0.5 {
        lastPoll = now
        pill.followDpi()
        if !demo {
            claude.poll(now: now)
            for held in hookServer.take() {
                if !questions.take(held, label: claude.label(for:), goTitle: goTitle, now: now) {
                    permissions.receive(held, now: now)
                }
            }
            claudeUsage.poll(now: now)
            questions.poll(now: now) { claude.asking(in: $0) }
            permissions.poll(now: now) { claude.toolLanded(in: $0.sessionId, tool: $0.toolName, since: $0.receivedAt) }
            updateDropdown(now: now)
            if let done = claude.lastDone, done.turn.id != handledDone {
                handledDone = done.turn.id
                finished(done.turn, now: now)
            }
        }
        var input = demo ? demoInput(now.timeIntervalSince(launched), start: launched) : wingInput(claude, now: now)
        let wanted = ClosedWingLayout(input)
        input.shownLabel = labelPace.follow(wanted.sourceLabel, hasContent: wanted.hasAnyContent, now: now)
        let layout = ClosedWingLayout(input)
        record(layout, now: now)
        pill.show(layout, now: now)
        // The Mac glows for work really going on, and not while Done shows.
        pill.glows = input.claude.isWorking && input.done == nil
        pill.sessions = demo ? demoRows(input) : claude.rows
        pill.limits = demo ? demoLimits(now) : claudeUsage.limits(now: now)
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
