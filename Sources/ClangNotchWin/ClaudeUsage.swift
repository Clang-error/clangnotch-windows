import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One window of the 한도 card: what the Mac's `OverviewLimitsCard` cell shows.
struct LimitCell {
    let period: String
    let percent: Double
    let resetsAt: Date?
    let blocked: Bool
    let forecast: UsagePaceRules.Forecast?
    /// 0–1, where usage lands at reset.
    let projected: Double?
}

/// One agent's card in the 한도 section; `stale` dims it under 갱신 실패.
struct AgentLimits {
    var agent: ClosedWingAgent = .claude
    var five: LimitCell?
    var week: LimitCell?
    var stale = false
}

/// The Claude Code account's limits, asked as the Mac's `ClaudeUsageManager` asks: with the OAuth
/// token Claude Code keeps in `~/.claude/.credentials.json`, read and never written (Claude Code
/// renews it while it runs; a bad write would sign it out), and not again inside a 429's wait.
/// Every 5 minutes as on the Mac, or every 30 when the Mac app asks for the same account
/// (`claudeUsageOnMac`): the endpoint shuts for half an hour when asked more often than every 5.
/// The last answer, when it was
/// asked and the wait persist in `%LOCALAPPDATA%\ClangNotch`, so a restart shows it and asks
/// no sooner; the 사용량 추정 readings persist beside it.
final class ClaudeUsage {
    private static let url = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private static let interval: TimeInterval = 300
    private static let intervalBesideMac: TimeInterval = 1800
    private static let rateLimitBackoff: TimeInterval = 1800
    private static let rateLimitBackoffCap: TimeInterval = 7200

    static let folder: URL = {
        let base = ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? NSTemporaryDirectory()
        return URL(fileURLWithPath: base).appendingPathComponent("ClangNotch")
    }()
    private static let stateFile = folder.appendingPathComponent("claude-usage.json")
    private static let paceFile = folder.appendingPathComponent("usage-pace.json")
    private static let credentials = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude").appendingPathComponent(".credentials.json")

    private struct Saved: Codable {
        var lastRequest = Date.distantPast
        var rateLimitedUntil: Date?
        var rateLimitStreak = 0
        var response: String?
    }

    private(set) var data: ClaudeUsageData?
    /// The last ask got no answer (an expired token, a refusal, no network).
    private(set) var failed = false
    private var saved: Saved
    private var pace: UsagePaceRules.History

    /// A finished request, handed from URLSession's thread to `poll`.
    private let lock = NSLock()
    private var landed: (body: Data?, status: Int, retryAfter: String?)?
    private var asking = false
    /// When the last look found no sign-in: it is looked for again a minute later, not at the
    /// next ask, so signing in to Claude Code shows the limits soon.
    private var noTokenAt: Date?

    init() {
        saved = (try? Data(contentsOf: Self.stateFile)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        data = saved.response.flatMap { try? ClaudeUsageData(response: Data($0.utf8)) }
        let series = (try? Data(contentsOf: Self.paceFile))
            .flatMap { try? JSONDecoder().decode([String: [UsagePaceRules.Reading]].self, from: $0) }
        pace = UsagePaceRules.History(series ?? [:])
    }

    func poll(now: Date, besideMac: Bool) {
        lock.lock()
        let answer = landed
        landed = nil
        lock.unlock()
        if let answer {
            asking = false
            take(answer, now: now)
        }
        guard !asking, now >= nextAsk(now: now, besideMac: besideMac) else { return }
        ask(now: now)
    }

    /// The card's row; nil until a first answer.
    func limits(now: Date) -> AgentLimits? {
        guard let data else { return nil }
        let reached = data.accountLimitReached
        func cell(_ limit: ClaudeUsageData.LimitData?, minutes: Int, first: Bool) -> LimitCell? {
            guard let limit else { return nil }
            let window = TimeInterval(minutes * 60)
            let paced = pace.pace(series: "claude.\(minutes)", percent: limit.percentage, resetsAt: limit.resetsAt, window: window, now: now)
            // With both windows shown, the account's flag goes to the full one, or the first.
            let blocked = reached && (limit.percentage >= 100 || first && ![data.fiveHour, data.sevenDay].contains { ($0?.percentage ?? 0) >= 100 })
            return LimitCell(period: minutes == 300 ? L("5시간", "5h") : L("주간", "Weekly"), percent: limit.percentage,
                             resetsAt: limit.resetsAt, blocked: blocked, forecast: paced?.forecast, projected: paced?.projected)
        }
        let before = pace.series
        let row = AgentLimits(five: cell(data.fiveHour, minutes: 300, first: true),
                               week: cell(data.sevenDay, minutes: 10_080, first: data.fiveHour == nil), stale: failed)
        if pace.series != before, let encoded = try? JSONEncoder().encode(pace.series) {
            try? encoded.write(to: Self.paceFile, options: .atomic)
        }
        return row
    }

    /// A spent window can't move before it resets, and a 429 holds every ask till its wait ends.
    private func nextAsk(now: Date, besideMac: Bool) -> Date {
        if let noTokenAt { return noTokenAt.addingTimeInterval(60) }
        if let until = saved.rateLimitedUntil, until > now { return until.addingTimeInterval(1) }
        let spent = [data?.fiveHour, data?.sevenDay].compactMap { $0 }.filter { $0.percentage >= 100 }.compactMap(\.resetsAt).max()
        if let spent, spent > now { return spent.addingTimeInterval(60) }
        return saved.lastRequest.addingTimeInterval(besideMac ? Self.intervalBesideMac : Self.interval)
    }

    private func ask(now: Date) {
        guard let token = Self.token(now: now) else {
            failed = true
            noTokenAt = now
            return
        }
        noTokenAt = nil
        asking = true
        saved.lastRequest = now
        save()
        var request = URLRequest(url: Self.url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "accept")
        request.timeoutInterval = 30
        URLSession.shared.dataTask(with: request) { [weak self] body, response, _ in
            let http = response as? HTTPURLResponse
            guard let self else { return }
            self.lock.lock()
            self.landed = (body, http?.statusCode ?? 0, http?.value(forHTTPHeaderField: "Retry-After"))
            self.lock.unlock()
        }.resume()
    }

    private func take(_ answer: (body: Data?, status: Int, retryAfter: String?), now: Date) {
        switch answer.status {
        case 200...299:
            if let body = answer.body, let read = try? ClaudeUsageData(response: body) {
                data = read
                failed = false
                saved.response = String(decoding: body, as: UTF8.self)
                saved.rateLimitedUntil = nil
                saved.rateLimitStreak = 0
            } else {
                failed = true
            }
        case 429:
            saved.rateLimitStreak += 1
            let backoff = answer.retryAfter.flatMap { TimeInterval($0.trimmingCharacters(in: .whitespaces)) }.map { $0 + 5 }
                ?? min(Self.rateLimitBackoffCap, Self.rateLimitBackoff * pow(2, Double(saved.rateLimitStreak - 1)))
            saved.rateLimitedUntil = now.addingTimeInterval(backoff)
            failed = true
        default:
            failed = true
        }
        save()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        if let encoded = try? JSONEncoder().encode(saved) { try? encoded.write(to: Self.stateFile, options: .atomic) }
    }

    /// The access token while it is good; nil without a login or once it has expired.
    /// Claude Code's own sign-in is there. The Claude app's sign-in isn't kept in this file:
    /// with only the app, there is nothing to ask with.
    static var signedIn: Bool {
        guard let file = try? Data(contentsOf: credentials),
              let top = try? JSONSerialization.jsonObject(with: file) as? [String: Any] else { return false }
        return (top["claudeAiOauth"] as? [String: Any])?["accessToken"] as? String != nil
    }

    private static func token(now: Date) -> String? {
        guard let file = try? Data(contentsOf: credentials),
              let top = try? JSONSerialization.jsonObject(with: file) as? [String: Any],
              let oauth = top["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return nil }
        if let expires = (oauth["expiresAt"] as? NSNumber)?.doubleValue, expires > 0, expires / 1000 < now.timeIntervalSince1970 {
            return nil
        }
        return token
    }
}
