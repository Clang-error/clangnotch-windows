import Foundation

/// The settings window's switches, the Mac's `AppSettings` keys where there is one. Kept in
/// `%LOCALAPPDATA%\ClangNotch\settings.json`; "로그인 시 실행" lives in the registry (`LoginItem`).
enum Setting: String, CaseIterable {
    case claude, claudeUsage, claudeHooks
    case codex, codexUsage
    case gemini, geminiUsage
    case keepInFullScreen
    case allowFlagged, allowUnread

    var defaultValue: Bool {
        switch self {
        case .keepInFullScreen, .allowFlagged, .allowUnread: return false
        default: return true
        }
    }
}

final class SettingsStore {
    private static let file = ClaudeUsage.folder.appendingPathComponent("settings.json")
    private var values: [String: Bool] =
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } ?? [:]

    subscript(_ setting: Setting) -> Bool {
        get { values[setting.rawValue] ?? setting.defaultValue }
        set {
            values[setting.rawValue] = newValue
            guard let data = try? JSONEncoder().encode(values) else { return }
            try? FileManager.default.createDirectory(at: ClaudeUsage.folder, withIntermediateDirectories: true)
            try? data.write(to: Self.file, options: .atomic)
        }
    }
}

let settings = SettingsStore()
