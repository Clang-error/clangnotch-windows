import Foundation
import WinSDK

/// The Mac's `HookHTTPServer` on Windows: plain HTTP on a Unix socket (Windows 10 1803 and on),
/// read by the shared `HookRequestReader`. The socket sits in the user's own profile folder, so
/// only this user can reach it. Requests are taken on background threads and handed to the main
/// loop through `take()`; a held one (`/permission-hook`) is answered from there with `reply`.
/// `/gemini-hook` and `/claude-hook` posts are answered at once and their bodies handed over by
/// `takeGemini()` and `takeClaude()`.
final class HookServer {
    /// `%LOCALAPPDATA%\ClangNotch`, the app's own folder.
    static let folder = (ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? NSTemporaryDirectory()) + "\\ClangNotch"
    /// `%USERPROFILE%\.clangnotch\hook.sock`, outside AppData: a packaged app (the Claude desktop
    /// app) sees AppData through a layer of its own, and a Unix socket in it can't be reached from there.
    static let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".clangnotch")
        .appendingPathComponent("hook.sock").path.replacingOccurrences(of: "/", with: "\\")

    final class Held {
        let route: HookHTTP.Route
        let body: Data
        fileprivate let socket: SOCKET
        fileprivate var answered = false

        fileprivate init(route: HookHTTP.Route, body: Data, socket: SOCKET) {
            self.route = route
            self.body = body
            self.socket = socket
        }
    }

    private let lock = NSLock()
    private var inbox: [Held] = []
    private var gemini: [Data] = []
    private var claude: [Data] = []
    private var listener = INVALID_SOCKET

    /// Starts listening; false when the socket can't be made (another copy holds it, or Windows
    /// has no Unix sockets).
    @discardableResult
    func start() -> Bool {
        var data = WSADATA()
        guard WSAStartup(0x0202, &data) == 0 else { return false }
        let folder = (Self.path as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        if Self.answers() { return false }
        try? FileManager.default.removeItem(atPath: Self.path)
        let socket = WinSDK.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket != INVALID_SOCKET else { return false }
        let bound = Self.withAddress { address, length in WinSDK.bind(socket, address, length) }
        guard bound == 0, WinSDK.listen(socket, 16) == 0 else {
            closesocket(socket)
            return false
        }
        listener = socket
        Thread.detachNewThread { [weak self] in self?.acceptLoop() }
        return true
    }

    /// The requests that came since the last look.
    func take() -> [Held] {
        lock.lock()
        defer { lock.unlock() }
        let taken = inbox
        inbox.removeAll()
        return taken
    }

    func takeGemini() -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        let taken = gemini
        gemini.removeAll()
        return taken
    }

    func takeClaude() -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        let taken = claude
        claude.removeAll()
        return taken
    }

    /// The answer to a held request: a decision body, or nil for none (the agent asks itself).
    static func reply(_ held: Held, _ body: Data?) {
        guard !held.answered else { return }
        held.answered = true
        respond(held.socket, status: 200, body: body)
    }

    /// The hook gave up (its curl was killed, or it timed out).
    static func isGone(_ held: Held) -> Bool {
        guard !held.answered else { return true }
        var byte: CChar = 0
        let read = recv(held.socket, &byte, 1, Int32(MSG_PEEK))
        if read == 0 { return true }
        return read < 0 && WSAGetLastError() != WSAEWOULDBLOCK
    }

    static func drop(_ held: Held) {
        guard !held.answered else { return }
        held.answered = true
        closesocket(held.socket)
    }

    private func acceptLoop() {
        while true {
            let client = WinSDK.accept(listener, nil, nil)
            guard client != INVALID_SOCKET else { return }
            Thread.detachNewThread { [weak self] in self?.read(client) }
        }
    }

    private func read(_ client: SOCKET) {
        var reader = HookRequestReader()
        var buffer = [CChar](repeating: 0, count: 64 * 1024)
        while true {
            let count = recv(client, &buffer, Int32(buffer.count), 0)
            guard count > 0 else { closesocket(client); return }
            let bytes = buffer.withUnsafeBytes { Data($0.prefix(Int(count))) }
            switch reader.take(bytes) {
            case .waiting:
                continue
            case .refused(let status):
                Self.respond(client, status: status, body: nil)
                return
            case .complete(let route, let body):
                if route == .permissionHook {
                    // Not blocking from here on, so the main loop can see the hook go.
                    var on: u_long = 1
                    ioctlsocket(client, Self.fionbio, &on)
                    lock.lock()
                    inbox.append(Held(route: route, body: body, socket: client))
                    lock.unlock()
                } else {
                    Self.respond(client, status: 200, body: nil)
                    if route == .geminiHook || route == .claudeHook {
                        lock.lock()
                        if route == .geminiHook { gemini.append(body) } else { claude.append(body) }
                        lock.unlock()
                    }
                }
                return
            }
        }
    }

    private static func respond(_ socket: SOCKET, status: Int, body: Data?) {
        var on: u_long = 0
        ioctlsocket(socket, Self.fionbio, &on)
        let headers = body.map { "Content-Type: application/json\r\nContent-Length: \($0.count)" } ?? "Content-Length: 0"
        let message = Data("HTTP/1.1 \(status) OK\r\n\(headers)\r\nConnection: close\r\n\r\n".utf8) + (body ?? Data())
        message.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = send(socket, raw.baseAddress!.advanced(by: sent).assumingMemoryBound(to: CChar.self), Int32(raw.count - sent), 0)
                if n <= 0 { break }
                sent += Int(n)
            }
        }
        shutdown(socket, Int32(SD_SEND))
        closesocket(socket)
    }

    /// Another copy already answering at the path keeps it.
    private static func answers() -> Bool {
        let socket = WinSDK.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket != INVALID_SOCKET else { return false }
        defer { closesocket(socket) }
        return withAddress { address, length in WinSDK.connect(socket, address, length) } == 0
    }

    /// `sockaddr_un` (afunix.h, not in Swift's WinSDK): the family, then the path, NUL-ended.
    private static func withAddress<T>(_ body: (UnsafePointer<sockaddr>, Int32) -> T) -> T {
        var bytes = [UInt8](repeating: 0, count: 2 + 108)
        bytes[0] = UInt8(AF_UNIX)
        for (index, byte) in path.utf8.prefix(107).enumerated() { bytes[2 + index] = byte }
        return bytes.withUnsafeBytes { raw in
            body(raw.baseAddress!.assumingMemoryBound(to: sockaddr.self), Int32(bytes.count))
        }
    }

    /// `FIONBIO`, a macro Swift doesn't import: _IOW('f', 126, u_long).
    private static let fionbio = Int32(bitPattern: 0x8004_667E)
}
