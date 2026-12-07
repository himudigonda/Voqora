@testable import Voqora
import XCTest

@MainActor
final class OnboardingEngineChoiceTests: XCTestCase {
    private let engines = [SpeechEngineTests.kokoro, SpeechEngineTests.ming(), SpeechEngineTests.supertonic()]

    func testKeepsVoiceThatAlreadyBelongsToTheEngine() {
        XCTAssertEqual(OnboardingEngineChoice.voice(switching: "ming:CN_Xiaoyu", to: SpeechEngineID.ming, in: engines), "ming:CN_Xiaoyu")
        XCTAssertEqual(OnboardingEngineChoice.voice(switching: "af_sky", to: SpeechEngineID.kokoro, in: engines), "af_sky")
    }

    func testSwitchingToKokoroPicksTheDefaultVoice() {
        XCTAssertEqual(OnboardingEngineChoice.voice(switching: "ming:US_James", to: SpeechEngineID.kokoro, in: engines), "af_bella")
    }

    func testSwitchingToMingPrefersABuiltInEnglishVoice() {
        XCTAssertEqual(OnboardingEngineChoice.voice(switching: "af_bella", to: SpeechEngineID.ming, in: engines), "ming:US_James")
    }

    func testSwitchingToAnEngineThatIsNotInstalledReturnsNil() {
        let notInstalled = [SpeechEngineTests.kokoro, SpeechEngineTests.ming(installed: false)]
        XCTAssertNil(OnboardingEngineChoice.voice(switching: "af_bella", to: SpeechEngineID.ming, in: notInstalled))
    }

    func testSwitchingToSupertonicFallsBackToFirstVoice() {
        XCTAssertEqual(OnboardingEngineChoice.voice(switching: "af_bella", to: SpeechEngineID.supertonic, in: engines), "supertonic:M1")
    }

    func testPendingInstallWaitsWhileTheDownloadRuns() {
        let downloading = [SpeechEngineTests.kokoro, SpeechEngineTests.supertonic(installed: false, downloading: true, progress: 0.4)]
        XCTAssertEqual(OnboardingEngineChoice.pendingInstall(SpeechEngineID.supertonic, in: downloading), .waiting)
        XCTAssertEqual(OnboardingEngineChoice.pendingInstall(SpeechEngineID.ming, in: downloading), .waiting)
    }

    func testPendingInstallSettlesAsInstalledWhenTheEngineIsReady() {
        let ready = SpeechEngineTests.supertonic()
        XCTAssertEqual(OnboardingEngineChoice.pendingInstall(SpeechEngineID.supertonic, in: [SpeechEngineTests.kokoro, ready]), .installed(ready))
    }

    func testFailedInstallSettlesAsFailedSoThePendingChoiceIsDropped() {
        let failed = [SpeechEngineTests.kokoro, SpeechEngineTests.supertonic(installed: false, error: "Download failed")]
        XCTAssertEqual(OnboardingEngineChoice.pendingInstall(SpeechEngineID.supertonic, in: failed), .failed)
    }

    func testIdleEngineWithoutErrorKeepsWaiting() {
        let idle = [SpeechEngineTests.kokoro, SpeechEngineTests.supertonic(installed: false)]
        XCTAssertEqual(OnboardingEngineChoice.pendingInstall(SpeechEngineID.supertonic, in: idle), .waiting)
    }
}
