import Foundation
import WinSDK

// Per-monitor DPI, so the pill is drawn at the display's real pixels.
SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT(bitPattern: -4))

let demo = CommandLine.arguments.contains("--demo")
let pill = Pill()
pill.create { hwnd, message, wParam, lParam in
    if message == UINT(WM_DESTROY) { PostQuitMessage(0); return 0 }
    return DefWindowProcW(hwnd, message, wParam, lParam)
}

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

/// `--trace` writes each change of what the wings show to %TEMP%\clangnotch-trace.log, to check
/// the readers without looking at the screen.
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
    if now.timeIntervalSince(lastPoll) >= 0.5 {
        lastPoll = now
        if !demo { claude.poll(now: now) }
        let layout = ClosedWingLayout(demo ? demoInput(now.timeIntervalSince(launched), start: launched) : wingInput(claude, now: now))
        record(layout, now: now)
        pill.show(layout, now: now)
    }
    let dt = min(now.timeIntervalSince(lastFrame), 1.0 / 20)
    lastFrame = now
    if pill.isAnimating {
        pill.step(dt, now: now)
        // One frame per display refresh.
        DwmFlush()
    } else {
        pill.step(0, now: now)
        // The spinner and the elapsed time still move: ten frames a second for the spinner.
        MsgWaitForMultipleObjects(0, nil, false, pill.hasSpinner ? 100 : 250, DWORD(QS_ALLINPUT))
        lastFrame = Date()
    }
}
