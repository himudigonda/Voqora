import Foundation

enum OnboardingStep: Int, CaseIterable, Identifiable {
    case welcome
    case privacy
    case permissions
    case voice
    case shortcuts
    case dictation
    case ai
    case done

    var id: Int {
        rawValue
    }

    var key: String {
        switch self {
        case .welcome: "welcome"
        case .privacy: "privacy"
        case .permissions: "permissions"
        case .voice: "voice"
        case .shortcuts: "shortcuts"
        case .dictation: "dictation"
        case .ai: "ai"
        case .done: "done"
        }
    }

    var railTitle: String {
        switch self {
        case .welcome: "Welcome"
        case .privacy: "Privacy"
        case .permissions: "Permissions"
        case .voice: "Voice"
        case .shortcuts: "Shortcuts"
        case .dictation: "Dictation"
        case .ai: "AI Provider"
        case .done: "Finish"
        }
    }

    var systemImage: String {
        switch self {
        case .welcome: "hand.wave.fill"
        case .privacy: "lock.shield.fill"
        case .permissions: "hand.tap.fill"
        case .voice: "waveform"
        case .shortcuts: "command"
        case .dictation: "mic.fill"
        case .ai: "sparkles"
        case .done: "checkmark.seal.fill"
        }
    }

    var group: String {
        switch self {
        case .welcome, .privacy, .permissions: Self.groups[0]
        case .voice, .shortcuts, .dictation, .ai: Self.groups[1]
        case .done: Self.groups[2]
        }
    }

    var isOptional: Bool {
        switch self {
        case .privacy, .dictation, .ai: true
        default: false
        }
    }

    static let groups = ["Get started", "Set up", "Make it yours"]

    private static let legacyKeys: [String: OnboardingStep] = [
        "engine": .voice,
        "audiobooks": .voice,
        "appearance": .done,
    ]

    init?(key: String) {
        if let legacy = Self.legacyKeys[key] {
            self = legacy
            return
        }
        guard let match = Self.allCases.first(where: { $0.key == key }) else { return nil }
        self = match
    }

    static func clamped(_ raw: Int) -> OnboardingStep {
        OnboardingStep(rawValue: min(max(0, raw), allCases.count - 1)) ?? .welcome
    }

    static func firstUnseen(in seen: Set<String>) -> OnboardingStep {
        allCases.first { !seen.contains($0.key) } ?? .welcome
    }

    func nextUnseen(in seen: Set<String>) -> OnboardingStep {
        let later = Self.allCases.filter { $0.rawValue > rawValue }
        return later.first { !seen.contains($0.key) } ?? later.first ?? self
    }
}
