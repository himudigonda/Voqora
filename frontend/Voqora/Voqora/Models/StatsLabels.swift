import Foundation

enum StatsAssumptions {
    static let readingWordsPerMinute = 238.0
    static let typingWordsPerMinute = 40.0
}

enum StatsLabels {
    static func engine(_ key: String) -> String {
        switch key {
        case SpeechEngineID.kokoro: "Kokoro"
        case SpeechEngineID.supertonic: "Supertonic"
        case SpeechEngineID.ming: "Ming"
        case "blend": "Blend"
        case "other": "Other"
        default: key.prefix(1).uppercased() + key.dropFirst()
        }
    }

    static func tool(_ key: String) -> String {
        switch key {
        case "podcast_script": "Podcast script"
        case "flashcards": "Flashcards"
        default: key.prefix(1).uppercased() + key.dropFirst()
        }
    }

    static func provider(_ key: String) -> String {
        LLMProvider(rawValue: key)?.displayName ?? (key.prefix(1).uppercased() + key.dropFirst())
    }

    static func importKind(_ key: String) -> String {
        switch key {
        case "pdf": "PDF"
        case "epub": "EPUB"
        case "txt": "Text file"
        case "docx": "Word"
        case "md": "Markdown"
        case "html": "HTML"
        case "web": "Web page"
        case "inbox": "Inbox"
        case "text": "Pasted text"
        default: "Other"
        }
    }

    static func outcome(_ key: String) -> String {
        switch key {
        case "pasted": "Pasted"
        case "copied": "Copied"
        case "copied_needs_accessibility": "Needs Accessibility"
        case "copied_app_changed": "App changed"
        case "cancelled": "Cancelled"
        case "recovered": "Recovered"
        case "failed": "Failed"
        default: "Other"
        }
    }

    static func language(_ code: String) -> String {
        let base = code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? code
        return Locale.current.localizedString(forLanguageCode: base)?.capitalized ?? code.uppercased()
    }

    static func source(_ key: String) -> String {
        SpeechSource(rawValue: key)?.title ?? key.capitalized
    }
}
