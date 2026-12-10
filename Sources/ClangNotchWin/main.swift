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
func track(now: Date) {
    var cursor = POINT()
    GetCursorPos(&cursor)
    var box = pill.hitBox
    let over = PtInRect(&box, cursor)
    pill.hovered = over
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
    if let done = watcher.lastDone, now.timeIntervalSince(done.at) < 3 { input.done = .claude }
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
    if clicked {
        clicked = false
        if !pill.isOpen {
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
        if !demo { claude.poll(now: now) }
        var input = demo ? demoInput(now.timeIntervalSince(launched), start: launched) : wingInput(claude, now: now)
        let wanted = ClosedWingLayout(input)
        input.shownLabel = labelPace.follow(wanted.sourceLabel, hasContent: wanted.hasAnyContent, now: now)
        let layout = ClosedWingLayout(input)
        record(layout, now: now)
        pill.show(layout, now: now)
        // The Mac glows for work really going on, and not while Done shows.
        pill.glows = input.claude.isWorking && input.done == nil
        pill.sessions = demo ? demoRows(input) : claude.rows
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
