import Foundation

/// The settings window's switches, the Mac's `AppSettings` keys where there is one. Kept in
/// `%LOCALAPPDATA%\ClangNotch\settings.json`; "로그인 시 실행" lives in the registry (`LoginItem`).
enum Setting: String, CaseIterable {
    case claude, claudeUsage, claudeHooks
    case codex, codexUsage, codexAnswers
    case gemini, geminiUsage
    case keepInFullScreen, notchLiquidGlass
    case allowFlagged, allowUnread
    case checkForUpdates

    var defaultValue: Bool {
        switch self {
        case .keepInFullScreen, .allowFlagged, .allowUnread, .codexAnswers: return false
        default: return true
        }
    }
}

final class SettingsStore {
    private static let file = ClaudeUsage.folder.appendingPathComponent("settings.json")
    private var values: [String: Any] =
        (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]

    init() { applyLanguage() }

    subscript(_ setting: Setting) -> Bool {
        get { values[setting.rawValue] as? Bool ?? setting.defaultValue }
        set {
            values[setting.rawValue] = newValue
            save()
        }
    }

    /// 표시 언어: "system", "ko" or "en", the Mac's `settingsLanguage` values.
    var language: String {
        get { values["language"] as? String ?? "system" }
        set {
            values["language"] = newValue
            save()
            applyLanguage()
        }
    }

    /// The shared `L` reads the Mac's key from the defaults; a registered value lives only in memory.
    private func applyLanguage() {
        UserDefaults.standard.register(defaults: ["settingsLanguage": language])
    }

    private func save() {
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: ClaudeUsage.folder, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }
}

let settings = SettingsStore()
