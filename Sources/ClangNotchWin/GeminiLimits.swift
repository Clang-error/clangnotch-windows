import Foundation
import WinSDK

/// The Gemini card of the 한도 section: `agy usage --json` every 5 minutes, run with no window off
/// the main loop. Its log goes to one file of ours, overwritten each run: by default each run left
/// a new `cli-*.log` in agy's `log/`. Its buckets carry the same `remaining_fraction` and `reset_time` as the Mac's
/// status line, so the shared `GeminiUsage.parse` reads them. Three misses in a row stop the asking
/// until the next launch, as on the Mac.
final class GeminiLimits {
    static let interval: TimeInterval = 300
    static let runLimit: TimeInterval = 20
    static let missLimit = 3

    private static let usageFile = ClaudeUsage.folder.appendingPathComponent("gemini-usage.json")
    private static let paceFile = ClaudeUsage.folder.appendingPathComponent("gemini-pace.json")

    private var usage: GeminiUsage? = (try? Data(contentsOf: usageFile)).flatMap { try? JSONDecoder().decode(GeminiUsage.self, from: $0) }
    private var pace = UsagePaceRules.History(
        (try? Data(contentsOf: paceFile)).flatMap { try? JSONDecoder().decode([String: [UsagePaceRules.Reading]].self, from: $0) } ?? [:])
    private var lastAsk = Date.distantPast
    private var asking = false
    private var misses = 0
    private let lock = NSLock()
    /// The finished run's reading; `.some(nil)` for a miss.
    private var answer: GeminiUsage??

    /// winget's link, or the install script's folder.
    static var agy: String? {
        let local = ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? ""
        return [local + "\\Microsoft\\WinGet\\Links\\agy.exe", local + "\\agy\\bin\\agy.exe"]
            .first { FileManager.default.fileExists(atPath: $0) }
    }

    func poll(now: Date) {
        lock.lock()
        let finished = answer
        answer = nil
        lock.unlock()
        if let finished { take(finished) }
        guard !asking, misses < Self.missLimit, now.timeIntervalSince(lastAsk) >= Self.interval, let agy = Self.agy else { return }
        asking = true
        lastAsk = now
        Thread.detachNewThread { [weak self] in
            let reading = Self.run(agy).flatMap { Self.parse($0, at: Date()) }
            guard let self else { return }
            self.lock.lock()
            self.answer = .some(reading)
            self.lock.unlock()
        }
    }

    private func take(_ reading: GeminiUsage?) {
        asking = false
        guard var reading else {
            misses += 1
            return
        }
        misses = 0
        reading.plan = reading.plan ?? usage?.plan
        reading = reading.holdingHigher(than: usage)
        usage = reading
        if let data = try? JSONEncoder().encode(reading) {
            try? FileManager.default.createDirectory(at: ClaudeUsage.folder, withIntermediateDirectories: true)
            try? data.write(to: Self.usageFile, options: .atomic)
        }
    }

    func limits(now: Date) -> AgentLimits? {
        guard let usage, usage.hasData else { return nil }
        func cell(_ window: GeminiUsage.Window?, minutes: Int) -> LimitCell? {
            guard let window else { return nil }
            let paced = pace.pace(series: "gemini.\(minutes)", percent: window.usedPercent, resetsAt: window.resetsAt,
                                  window: TimeInterval(minutes * 60), now: now)
            return LimitCell(period: minutes == 300 ? L("5시간", "5h") : L("주간", "Weekly"), percent: window.usedPercent,
                             resetsAt: window.resetsAt, blocked: window.usedPercent >= 100,
                             forecast: paced?.forecast, projected: paced?.projected)
        }
        let before = pace.series
        let card = AgentLimits(agent: .gemini, five: cell(usage.fiveHour, minutes: 300),
                               week: cell(usage.weekly, minutes: 10_080), stale: misses > 0)
        if pace.series != before, let encoded = try? JSONEncoder().encode(pace.series) {
            try? FileManager.default.createDirectory(at: ClaudeUsage.folder, withIntermediateDirectories: true)
            try? encoded.write(to: Self.paceFile, options: .atomic)
        }
        return card
    }

    /// `command.data.groups[].buckets[]`, keyed by bucket id as the status line's `quota` is.
    static func parse(_ data: Data, at now: Date) -> GeminiUsage? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let command = json["command"] as? [String: Any], let body = command["data"] as? [String: Any],
              let groups = body["groups"] as? [[String: Any]] else { return nil }
        var quota: [String: Any] = [:]
        for bucket in groups.flatMap({ $0["buckets"] as? [[String: Any]] ?? [] }) {
            if let id = bucket["id"] as? String { quota[id] = bucket }
        }
        return GeminiUsage.parse(["quota": quota], at: now)
    }

    /// agy's output, with no console window (the app has none to lend it); killed after `runLimit`.
    private static func run(_ agy: String) -> Data? {
        var security = SECURITY_ATTRIBUTES(nLength: DWORD(MemoryLayout<SECURITY_ATTRIBUTES>.size), lpSecurityDescriptor: nil, bInheritHandle: true)
        var read: HANDLE?
        var write: HANDLE?
        guard CreatePipe(&read, &write, &security, 0), let read, let write else { return nil }
        defer { CloseHandle(read) }
        SetHandleInformation(read, DWORD(HANDLE_FLAG_INHERIT), 0)
        var startup = STARTUPINFOW()
        startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
        startup.dwFlags = DWORD(STARTF_USESTDHANDLES)
        startup.hStdOutput = write
        startup.hStdError = write
        var info = PROCESS_INFORMATION()
        let log = HookServer.folder + "\\agy-usage.log"
        var line = Array("\"\(agy)\" --log-file \"\(log)\" usage --json".utf16) + [0]
        let started = CreateProcessW(nil, &line, nil, nil, true, DWORD(CREATE_NO_WINDOW), nil, nil, &startup, &info)
        CloseHandle(write)
        guard started else { return nil }
        defer {
            CloseHandle(info.hProcess)
            CloseHandle(info.hThread)
        }
        // Read only what is there: a helper agy starts may keep the pipe open after agy itself ends.
        let deadline = Date().addingTimeInterval(runLimit)
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let exited = WaitForSingleObject(info.hProcess, 50) == WAIT_OBJECT_0
            var available: DWORD = 0
            while PeekNamedPipe(read, nil, 0, nil, &available, nil), available > 0 {
                var count: DWORD = 0
                guard ReadFile(read, &buffer, min(available, DWORD(buffer.count)), &count, nil), count > 0 else { break }
                output.append(buffer, count: Int(count))
            }
            if exited { break }
            if Date() > deadline {
                TerminateProcess(info.hProcess, 1)
                return nil
            }
        }
        var code: DWORD = 1
        GetExitCodeProcess(info.hProcess, &code)
        return code == 0 ? output : nil
    }
}
