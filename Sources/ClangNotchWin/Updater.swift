import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import WinSDK

/// The Mac's `UpdateChecker` and `UpdateInstaller` for Windows: asks GitHub for the latest release
/// at launch and once a day, downloads a newer one's installer for this architecture, checks its
/// signature (`UpdateSignature`) and keeps it until 재시작해서 업데이트 runs it silently. The
/// installer stops this copy and starts the new one.
final class Updater {
    enum State: Equatable {
        case idle, checking, upToDate, failed
        /// Newer, but with no signed installer for this PC: the release page has what there is.
        case available(String)
        case downloading(String)
        case ready(String)
        /// The download's signature didn't check out; it isn't fetched again this run.
        case rejected(String)
        case installFailed(String)
    }

    private(set) var state = State.idle
    private(set) var releasePage = URL(string: "https://github.com/Clang-error/clangnotch-windows/releases/latest")!

    /// `--update-feed <url>` stands in for GitHub's answer when testing; what it offers is checked
    /// the same way.
    private let feed: URL
    private static let folder = ClaudeUsage.folder.appendingPathComponent("Updates")
    #if arch(arm64)
    private static let suffix = "-arm64"
    #else
    private static let suffix = ""
    #endif

    private var nextCheck = Date().addingTimeInterval(10)
    private var installer: URL?
    private var rejected: String?
    /// What the background check got to, for `poll` to take on the loop's thread.
    private let lock = NSLock()
    private var landed: (state: State, installer: URL?, page: URL?)?

    init(feed: URL?) {
        self.feed = feed ?? URL(string: "https://api.github.com/repos/Clang-error/clangnotch-windows/releases/latest")!
    }

    /// True when the state changed, for the settings window and the tray to follow.
    func poll(now: Date, automatic: Bool) -> Bool {
        lock.lock()
        let result = landed
        landed = nil
        lock.unlock()
        if let result {
            state = result.state
            installer = result.installer
            if let page = result.page { releasePage = page }
            if case .rejected(let version) = result.state { rejected = version }
        }
        if automatic, now >= nextCheck, !busy {
            if case .ready = state {} else { check(now: now) }
        }
        return result != nil
    }

    func checkNow() {
        guard !busy else { return }
        check(now: Date())
    }

    private var busy: Bool {
        switch state {
        case .checking, .downloading: return true
        default: return false
        }
    }

    private func check(now: Date) {
        nextCheck = now.addingTimeInterval(24 * 60 * 60)
        state = .checking
        let feed = feed, rejected = rejected
        DispatchQueue.global().async { [weak self] in
            let result = Self.fetch(feed: feed, rejected: rejected) { self?.land((.downloading($0), nil, nil)) }
            self?.land(result)
        }
    }

    private func land(_ result: (state: State, installer: URL?, page: URL?)) {
        lock.lock()
        landed = result
        lock.unlock()
    }

    private static func fetch(feed: URL, rejected: String?, downloading: (String) -> Void) -> (state: State, installer: URL?, page: URL?) {
        guard let body = get(feed, api: true),
              let release = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let tag = release["tag_name"] as? String else { return (.failed, nil, nil) }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let page = (release["html_url"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" && $0.host == "github.com" ? $0 : nil }
        guard isNewer(version, than: appVersion) else { return (.upToDate, nil, page) }
        if version == rejected { return (.rejected(version), nil, page) }
        let name = "ClangNotch-Setup-\(version)\(suffix).exe"
        var assets: [String: URL] = [:]
        for asset in release["assets"] as? [[String: Any]] ?? [] {
            if let assetName = asset["name"] as? String, let url = (asset["browser_download_url"] as? String).flatMap(URL.init(string:)) {
                assets[assetName] = url
            }
        }
        guard let installerURL = assets[name], let signatureURL = assets[name + ".sig"] else { return (.available(version), nil, page) }
        let file = folder.appendingPathComponent(name)
        // Downloaded on an earlier run and still good.
        if let kept = try? Data(contentsOf: file), let signature = get(signatureURL, api: false),
           UpdateSignature.verify(name: name, installer: kept, signature: String(decoding: signature, as: UTF8.self)) {
            return (.ready(version), file, page)
        }
        downloading(version)
        guard let signature = get(signatureURL, api: false), let bytes = get(installerURL, api: false) else { return (.failed, nil, page) }
        guard UpdateSignature.verify(name: name, installer: bytes, signature: String(decoding: signature, as: UTF8.self)) else {
            return (.rejected(version), nil, page)
        }
        // Only the newest is kept.
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? bytes.write(to: file, options: .atomic)) != nil else { return (.failed, nil, page) }
        return (.ready(version), file, page)
    }

    /// A GET's body on a 200, waited for on this background thread.
    private static func get(_ url: URL, api: Bool) -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = api ? 30 : 300
        // GitHub turns away requests with no User-Agent.
        request.setValue("ClangNotch", forHTTPHeaderField: "User-Agent")
        if api { request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        let done = DispatchSemaphore(value: 0)
        let result = Landed()
        URLSession.shared.dataTask(with: request) { body, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200 { result.body = body }
            done.signal()
        }.resume()
        done.wait()
        return result.body
    }

    /// The body handed from URLSession's thread; the semaphore orders the write before the read.
    private final class Landed: @unchecked Sendable {
        var body: Data?
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }, b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// Runs the downloaded installer silently, leaving 로그인 시 실행 as the app's own switch has
    /// it. False when it didn't start.
    func install() -> Bool {
        guard case .ready(let version) = state, let installer else { return false }
        let process = Process()
        process.executableURL = installer
        process.arguments = ["/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/MERGETASKS=!startatlogin"]
        do {
            try process.run()
            return true
        } catch {
            state = .installFailed(version)
            return false
        }
    }

    func openReleasePage() {
        ShellExecuteW(nil, Array("open".utf16) + [0], Array(releasePage.absoluteString.utf16) + [0], nil, nil, SW_SHOWNORMAL)
    }
}
