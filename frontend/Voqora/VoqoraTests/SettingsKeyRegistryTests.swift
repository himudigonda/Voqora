@testable import Voqora
import XCTest

@MainActor
final class SettingsKeyRegistryTests: XCTestCase {
    private struct Site {
        let file: String
        let value: String
    }

    private struct SharedKey {
        let key: String
        let sites: [Site]
    }

    private let registry: [SharedKey] = [
        SharedKey(key: "showMenuBarIcon", sites: [
            Site(file: "VoqoraApp.swift", value: "true"),
            Site(file: "GeneralSettingsPage.swift", value: "true"),
        ]),
        SharedKey(key: "hideFromDock", sites: [
            Site(file: "GeneralSettingsPage.swift", value: "false"),
            Site(file: "AppPresence.swift", value: "false"),
        ]),
        SharedKey(key: "dictationEngine", sites: [
            Site(file: "DictationSetupSections.swift", value: ".apple"),
            Site(file: "GeneralSettingsPage.swift", value: ".apple"),
            Site(file: "DictationEnginePicker.swift", value: ".apple"),
            Site(file: "OnboardingSetupSteps.swift", value: ".apple"),
            Site(file: "DictationPreferences.swift", value: ".apple"),
        ]),
        SharedKey(key: "dictationLocaleIdentifier", sites: [
            Site(file: "DictationSetupSections.swift", value: "\"\""),
            Site(file: "DictationView.swift", value: "\"\""),
            Site(file: "DictationSettingsCard.swift", value: "\"\""),
            Site(file: "DictationEnginePicker.swift", value: "\"\""),
        ]),
        SharedKey(key: "dictationInsertionMode", sites: [
            Site(file: "DictationSetupSections.swift", value: ".paste"),
            Site(file: "DictationSettingsCard.swift", value: ".paste"),
            Site(file: "DictationPreferences.swift", value: ".paste"),
        ]),
        SharedKey(key: "dictationSilenceTimeout", sites: [
            Site(file: "DictationSetupSections.swift", value: "0"),
            Site(file: "DictationSettingsCard.swift", value: "0"),
            Site(file: "DictationPreferences.swift", value: "0"),
        ]),
        SharedKey(key: "dictationAllowsServerRecognition", sites: [
            Site(file: "DictationSetupSections.swift", value: "false"),
            Site(file: "DictationSettingsCard.swift", value: "false"),
            Site(file: "DictationSettingsPage.swift", value: "false"),
            Site(file: "DictationPreferences.swift", value: "false"),
        ]),
        SharedKey(key: "dictationTidyWithAI", sites: [
            Site(file: "DictationSettingsCard.swift", value: "false"),
            Site(file: "DictationSettingsPage.swift", value: "false"),
            Site(file: "DictationPreferences.swift", value: "false"),
        ]),
        SharedKey(key: "voqoraPlaysSounds", sites: [
            Site(file: "DictationEngineSettingsSection.swift", value: "true"),
            Site(file: "DictationPreferences.swift", value: "true"),
        ]),
        SharedKey(key: "dictationDebugTrace", sites: [
            Site(file: "DictationEngineSettingsSection.swift", value: "false"),
            Site(file: "DictationTrace.swift", value: "false"),
        ]),
        SharedKey(key: "analyticsEnabled", sites: [
            Site(file: "SharedSettingsSections.swift", value: "false"),
            Site(file: "GeneralSettingsPage.swift", value: "false"),
            Site(file: "MetricsService.swift", value: "false"),
        ]),
        SharedKey(key: "audiobookExportBitrateKbps", sites: [
            Site(file: "SharedSettingsSections.swift", value: "64"),
            Site(file: "AudiobookExportController.swift", value: "64"),
        ]),
        SharedKey(key: "audiobookMP3BitrateKbps", sites: [
            Site(file: "SharedSettingsSections.swift", value: "96"),
            Site(file: "AudiobookExportController.swift", value: "96"),
        ]),
        SharedKey(key: "respondToMediaKeys", sites: [
            Site(file: "ShortcutsSettingsPage.swift", value: "true"),
            Site(file: "NowPlayingState.swift", value: "true"),
        ]),
        SharedKey(key: "defaultBookVoice", sites: [
            Site(file: "AudiobookViewModel.swift", value: "\"af_bella\""),
            Site(file: "DashboardViewModel.swift", value: "\"af_bella\""),
        ]),
        SharedKey(key: "appIconID", sites: [
            Site(file: "DashboardViewModel.swift", value: ".waveLight"),
            Site(file: "AppIconOption.swift", value: ".waveLight"),
        ]),
        SharedKey(key: "mingEmotion", sites: [
            Site(file: "DashboardViewModel.swift", value: "\"\""),
            Site(file: "SpeechDelivery.swift", value: "\"\""),
        ]),
        SharedKey(key: "mingStyle", sites: [
            Site(file: "DashboardViewModel.swift", value: "\"\""),
            Site(file: "SpeechDelivery.swift", value: "\"\""),
        ]),
        SharedKey(key: "mingPace", sites: [
            Site(file: "DashboardViewModel.swift", value: "\"\""),
            Site(file: "SpeechDelivery.swift", value: "\"\""),
        ]),
        SharedKey(key: "mingPitch", sites: [
            Site(file: "DashboardViewModel.swift", value: "\"\""),
            Site(file: "SpeechDelivery.swift", value: "\"\""),
        ]),
        SharedKey(key: "mingDialect", sites: [
            Site(file: "DashboardViewModel.swift", value: "\"\""),
            Site(file: "SpeechDelivery.swift", value: "\"\""),
        ]),
    ]

    func test_sharedKeysUseTheSameDefaultEverywhere() {
        let mismatches = registry.compactMap { entry -> String? in
            guard Set(entry.sites.map(\.value)).count > 1 else { return nil }
            let listed = entry.sites.map { "\($0.file)=\($0.value)" }.joined(separator: ", ")
            return "\(entry.key): \(listed)"
        }

        XCTAssertTrue(mismatches.isEmpty, "Shared settings keys disagree on their default:\n" + mismatches.joined(separator: "\n"))
    }

    func test_everyRegistryEntryIsActuallySharedByAtLeastTwoSites() {
        let singles = registry.filter { $0.sites.count < 2 }.map(\.key)

        XCTAssertTrue(singles.isEmpty, "Registry entries used in only one place: \(singles.joined(separator: ", "))")
    }

    func test_productionKeyConstantsMatchTheRegistryKeyLiterals() {
        let pairs: [(constant: String, literal: String)] = [
            (AppPresence.showMenuBarIconKey, "showMenuBarIcon"),
            (AppPresence.hideFromDockKey, "hideFromDock"),
            (DictationPreferences.engineKey, "dictationEngine"),
            (DictationPreferences.localeKey, "dictationLocaleIdentifier"),
            (DictationPreferences.insertionModeKey, "dictationInsertionMode"),
            (DictationPreferences.silenceTimeoutKey, "dictationSilenceTimeout"),
            (DictationPreferences.allowsServerRecognitionKey, "dictationAllowsServerRecognition"),
            (DictationPreferences.tidiesWithAIKey, "dictationTidyWithAI"),
            (DictationPreferences.playsSoundsKey, "voqoraPlaysSounds"),
            (DictationTrace.defaultsKey, "dictationDebugTrace"),
            (MetricsService.analyticsEnabledKey, "analyticsEnabled"),
            (AudiobookExportSettings.bitrateKey, "audiobookExportBitrateKbps"),
            (AudiobookExportSettings.mp3BitrateKey, "audiobookMP3BitrateKbps"),
            (NowPlayingPreferences.respondToMediaKeysKey, "respondToMediaKeys"),
        ]
        let mismatches = pairs.filter { $0.constant != $0.literal }.map { "\($0.constant) != \($0.literal)" }

        XCTAssertTrue(mismatches.isEmpty, "Production key constants drifted from the registry:\n" + mismatches.joined(separator: "\n"))
    }
}
