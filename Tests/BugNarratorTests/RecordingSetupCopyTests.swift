import XCTest
@testable import BugNarrator

/// #910, #1401: the setup copy on the menu bar and the empty session library
/// must describe what the app actually does. It used to claim setup was a
/// prerequisite for recording while the gate enforced that; recording now
/// proceeds and transcription waits (a stop without a usable provider
/// preserves the session as a retryable pending transcription), so these tests
/// pin the copy to the deferred arrangement — and forbid the old
/// prerequisite wording from creeping back.
final class RecordingSetupCopyTests: XCTestCase {
    private let keyRequiringProviders: [AIProvider] = AIProvider.allCases.filter(\.requiresAPIKey)
    private let keylessProviders: [AIProvider] = AIProvider.allCases.filter { !$0.requiresAPIKey }

    func testEverySurfaceSaysRecordingWorksAndTranscriptionWaits() {
        for provider in AIProvider.allCases {
            for text in [
                RecordingSetupCopy.menuBannerDescription(for: provider),
                RecordingSetupCopy.emptyLibraryDescription(for: provider)
            ] {
                XCTAssertTrue(
                    text.localizedCaseInsensitiveContains("record"),
                    "\(provider.displayName) copy should make clear recording is available: \"\(text)\""
                )
                XCTAssertTrue(
                    text.localizedCaseInsensitiveContains("transcrib"),
                    "\(provider.displayName) copy should say what waits for setup: \"\(text)\""
                )
                XCTAssertTrue(
                    text.contains(provider.displayName),
                    "Copy should name the provider it is talking about: \"\(text)\""
                )
            }
        }
    }

    func testNoSurfaceMakesSetupAPrerequisiteForRecording() {
        // The phrasings that shipped the old contradiction, plus the general
        // shape of it, so a reworded regression is still caught.
        let forbidden = [
            "before recording",
            "Finish setup before",
            "cannot be transcribed into the library without",
            "requires your own API key",
        ]

        for provider in AIProvider.allCases {
            for text in [
                RecordingSetupCopy.menuBannerDescription(for: provider),
                RecordingSetupCopy.emptyLibraryDescription(for: provider)
            ] {
                for phrase in forbidden {
                    XCTAssertFalse(
                        text.localizedCaseInsensitiveContains(phrase),
                        "\(provider.displayName) copy makes setup a prerequisite for recording again: \"\(text)\""
                    )
                }
            }
        }
    }

    func testKeyRequiringProvidersAskForAKeyAndDiscloseCost() {
        XCTAssertFalse(keyRequiringProviders.isEmpty, "Precondition: at least one provider requires a key.")

        for provider in keyRequiringProviders {
            let banner = RecordingSetupCopy.menuBannerDescription(for: provider)
            XCTAssertTrue(banner.localizedCaseInsensitiveContains("API key"))
            XCTAssertTrue(
                banner.localizedCaseInsensitiveContains("charges"),
                "Bring-your-own-key providers must keep disclosing that usage may cost money."
            )
            XCTAssertTrue(
                RecordingSetupCopy.emptyLibraryDescription(for: provider).localizedCaseInsensitiveContains("API key")
            )
        }
    }

    func testKeylessProvidersPointAtLocalSetupRatherThanAKey() {
        XCTAssertFalse(keylessProviders.isEmpty, "Precondition: at least one provider needs no key.")

        for provider in keylessProviders {
            for text in [
                RecordingSetupCopy.menuBannerDescription(for: provider),
                RecordingSetupCopy.emptyLibraryDescription(for: provider)
            ] {
                XCTAssertTrue(
                    text.localizedCaseInsensitiveContains("local server"),
                    "Keyless providers should point at local setup: \"\(text)\""
                )
                XCTAssertFalse(
                    text.localizedCaseInsensitiveContains("API key"),
                    "Keyless providers must not ask for an API key: \"\(text)\""
                )
            }
        }
    }
}
