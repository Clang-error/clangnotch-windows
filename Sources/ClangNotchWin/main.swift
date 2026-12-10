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

/// `--demo` walks through states without an agent, to look at the motion.
func demoActivity(_ t: Double, start: Date) -> AgentActivity? {
    let steps: [String?] = [nil, "Thinking", "Bash", "Read", "WebFetch", "Thinking", nil]
    return steps[Int(t / 2.5) % steps.count].map { AgentActivity(label: $0, since: start) }
}

/// What the Claude sessions say, in the order the Mac wing says it: Done for 3 s after a turn
/// ends, then a running tool, a question waiting, or thinking.
func claudeActivity(_ watcher: ClaudeWatcher, now: Date) -> AgentActivity? {
    if let done = watcher.lastDone, now.timeIntervalSince(done.at) < 3 {
        return AgentActivity(label: "Done", since: done.at.addingTimeInterval(-(done.turn.elapsed ?? 0)))
    }
    guard let state = watcher.current else { return nil }
    let since = state.turnStartTime ?? state.lastUpdateTime ?? now
    if let tool = state.activeTools.first { return AgentActivity(label: tool.displayName, since: since) }
    if state.isAwaitingInput { return AgentActivity(label: "Question", since: since) }
    return AgentActivity(label: "Thinking", since: since)
}

let claude = ClaudeWatcher()

/// `--trace` writes each change of what the pill shows to %TEMP%\clangnotch-trace.log, to check
/// the readers without looking at the screen.
let trace: FileHandle? = {
    guard CommandLine.arguments.contains("--trace") else { return nil }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("clangnotch-trace.log")
    FileManager.default.createFile(atPath: url.path, contents: nil)
    return try? FileHandle(forWritingTo: url)
}()
var traced: String?
func record(_ activity: AgentActivity?, now: Date) {
    guard let trace, activity?.label != traced else { return }
    traced = activity?.label
    let line = "\(ISO8601DateFormatter().string(from: now)) \(activity?.label ?? "-")\n"
    trace.write(Data(line.utf8))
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
        let activity = demo ? demoActivity(now.timeIntervalSince(launched), start: launched) : claudeActivity(claude, now: now)
        record(activity, now: now)
        pill.show(activity, now: now)
    }
    let dt = min(now.timeIntervalSince(lastFrame), 1.0 / 20)
    lastFrame = now
    if pill.isAnimating {
        pill.step(dt)
        // One frame per display refresh.
        DwmFlush()
    } else {
        pill.step(0)
        MsgWaitForMultipleObjects(0, nil, false, 250, DWORD(QS_ALLINPUT))
        lastFrame = Date()
    }
}
