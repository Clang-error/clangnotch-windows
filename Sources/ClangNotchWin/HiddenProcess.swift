import Foundation
import WinSDK

/// A command line run with no console window (the app has none to lend it), off the main loop.
enum HiddenProcess {
    /// What it wrote, when it exits with 0 within `limit` seconds; killed after that. Blocks.
    static func run(_ commandLine: String, limit: TimeInterval) -> Data? {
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
        var line = Array(commandLine.utf16) + [0]
        let started = CreateProcessW(nil, &line, nil, nil, true, DWORD(CREATE_NO_WINDOW), nil, nil, &startup, &info)
        CloseHandle(write)
        guard started else { return nil }
        defer {
            CloseHandle(info.hProcess)
            CloseHandle(info.hThread)
        }
        // Read only what is there: a helper it starts may keep the pipe open after it ends.
        let deadline = Date().addingTimeInterval(limit)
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

    /// One argument as the C runtime splits a command line: quoted, with quotes and the
    /// backslashes before them escaped.
    static func quote(_ argument: String) -> String {
        var out = "\"", slashes = 0
        for character in argument {
            if character == "\\" {
                slashes += 1
                continue
            }
            if character == "\"" {
                out += String(repeating: "\\", count: slashes * 2 + 1) + "\""
            } else {
                out += String(repeating: "\\", count: slashes) + String(character)
            }
            slashes = 0
        }
        return out + String(repeating: "\\", count: slashes * 2) + "\""
    }
}
