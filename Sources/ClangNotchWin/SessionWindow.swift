import Foundation
import WinSDK

/// The window a Claude Code session runs in, for the 완료 드롭다운's button and to tell whether
/// it is in front. The session's process comes from Claude Code's registry
/// (`~/.claude/sessions/<pid>.json`); its window is the nearest of it and its parents' to own a
/// visible top-level window (Windows Terminal starts the shell itself), else its console's.
enum SessionWindow {
    static func find(session: String) -> HWND? {
        guard let pid = process(of: session) else { return nil }
        let parents = parentMap()
        var chain: [DWORD] = []
        var next: DWORD? = pid
        while let current = next, chain.count < 16, !chain.contains(current) {
            chain.append(current)
            next = parents[current]
        }
        let windows = topWindows()
        for id in chain {
            if let window = windows[id] { return window }
        }
        return consoleWindow(of: pid)
    }

    static func isInFront(_ window: HWND?) -> Bool {
        guard let window, let front = GetForegroundWindow() else { return false }
        return front == window || GetAncestor(front, UINT(GA_ROOTOWNER)) == window
    }

    /// Brings the window forward; the click on the notch is the input that lets this app do it.
    static func focus(_ window: HWND) {
        if IsIconic(window) { ShowWindow(window, SW_RESTORE) }
        SetForegroundWindow(window)
    }

    private static func process(of session: String) -> DWORD? {
        let folder = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude").appendingPathComponent("sessions")
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  record["sessionId"] as? String == session, let pid = record["pid"] as? Int else { continue }
            return DWORD(pid)
        }
        return nil
    }

    private static func parentMap() -> [DWORD: DWORD] {
        guard let snapshot = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0), snapshot != INVALID_HANDLE_VALUE else { return [:] }
        defer { CloseHandle(snapshot) }
        var entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        var map: [DWORD: DWORD] = [:]
        guard Process32FirstW(snapshot, &entry) else { return [:] }
        repeat { map[entry.th32ProcessID] = entry.th32ParentProcessID } while Process32NextW(snapshot, &entry)
        return map
    }

    /// The first visible, unowned, titled top-level window of each process.
    private static func topWindows() -> [DWORD: HWND] {
        final class Found { var windows: [DWORD: HWND] = [:] }
        let found = Found()
        let box = Unmanaged.passRetained(found)
        defer { box.release() }
        EnumWindows({ window, context in
            guard let window, IsWindowVisible(window), GetWindow(window, UINT(GW_OWNER)) == nil,
                  GetWindowTextLengthW(window) > 0 else { return true }
            var pid: DWORD = 0
            GetWindowThreadProcessId(window, &pid)
            let found = Unmanaged<Found>.fromOpaque(UnsafeRawPointer(bitPattern: Int(context))!).takeUnretainedValue()
            if found.windows[pid] == nil { found.windows[pid] = window }
            return true
        }, LPARAM(Int(bitPattern: box.toOpaque())))
        return found.windows
    }

    /// A process in a classic console: the console's window, through attaching to it a moment.
    private static func consoleWindow(of pid: DWORD) -> HWND? {
        guard AttachConsole(pid) else { return nil }
        defer { FreeConsole() }
        guard let window = GetConsoleWindow(), IsWindowVisible(window) else { return nil }
        return window
    }
}
