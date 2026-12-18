import Foundation

/// The settings window's switches, the Mac's `AppSettings` keys where there is one. Kept in
/// `%LOCALAPPDATA%\ClangNotch\settings.json`; "로그인 시 실행" lives in the registry (`LoginItem`).
enum Setting: String, CaseIterable {
    case claude, claudeUsage, claudeUsageOnMac, claudeHooks
    case codex, codexUsage, codexAnswers
    case gemini, geminiUsage
    case keepInFullScreen, notchLiquidGlass
    case detectChatQuestions
    case sounds, muteWhenLocked
    case allowFlagged, allowUnread
    case checkForUpdates

    var defaultValue: Bool {
        switch self {
        case .keepInFullScreen, .allowFlagged, .allowUnread, .codexAnswers, .claudeUsageOnMac: return false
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

    /// 노치를 표시할 디스플레이: `Displays.main` or a monitor's device path, the Mac's `notchDisplay`.
    var notchDisplay: String {
        get { values["notchDisplay"] as? String ?? Displays.main }
        set {
            values["notchDisplay"] = newValue
            save()
        }
    }

    /// 쉬는 세션이 목록에 남는 시간, in minutes: the Mac's `sessionKeepMinutes`, 5 by default, 1 to 240.
    var sessionKeepMinutes: Int {
        get { min(240, max(1, values["sessionKeepMinutes"] as? Int ?? 5)) }
        set {
            values["sessionKeepMinutes"] = min(240, max(1, newValue))
            save()
        }
    }

    /// 답변 대기 시 다시 알림, in minutes, 0 for never: the Mac's `attentionReminderMinutes`, 5 by default.
    var attentionReminderMinutes: Int {
        get { values["attentionReminderMinutes"] as? Int ?? 5 }
        set {
            values["attentionReminderMinutes"] = newValue
            save()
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
