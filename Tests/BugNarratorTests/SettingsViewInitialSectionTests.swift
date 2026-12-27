import Foundation
import XCTest
@testable import BugNarrator

/// Covers the Settings landing-pane rule from #911: an install with no usable
/// AI provider credential opens on `AI Engines` rather than `General`.
///
/// Two layers on purpose. The first pair pins the pure mapping. The second pair
/// drives a real `SettingsStore` so the *wiring* is covered too — that
/// `initialSection` is fed `hasUsableAIProviderCredential` and not some other
/// readiness signal. A review of the original version noted the pure-function
/// tests alone would still pass if the init were wired to the wrong input.
@MainActor
final class SettingsViewInitialSectionTests: XCTestCase {
    // MARK: - Pure mapping

    func testUnconfiguredInstallOpensOnAIEngines() {
        XCTAssertEqual(
            SettingsView.initialSection(hasUsableAIProviderCredential: false),
            .aiEngines,
            "A user with no usable provider credential is sent to Settings by the recording gate; they must land on the pane that resolves it."
        )
    }

    func testConfiguredInstallOpensOnGeneral() {
        XCTAssertEqual(
            SettingsView.initialSection(hasUsableAIProviderCredential: true),
            .general,
            "Once a provider is configured, Settings keeps its established General landing pane."
        )
    }

    /// #357 extended the rule: the welcome tour's provider step routes here, and
    /// a provider that has a credential but fails `aiProviderCompatibilityIssue`
    /// would otherwise land on `General`, which cannot resolve it.
    func testCredentialWithACompatibilityIssueStillOpensOnAIEngines() {
        XCTAssertEqual(
            SettingsView.initialSection(
                hasUsableAIProviderCredential: true,
                hasProviderCompatibilityIssue: true
            ),
            .aiEngines,
            "A configured-but-incompatible provider is not a working setup; General cannot fix it."
        )
    }

    func testCompatibleCredentialKeepsGeneralLanding() {
        XCTAssertEqual(
            SettingsView.initialSection(
                hasUsableAIProviderCredential: true,
                hasProviderCompatibilityIssue: false
            ),
            .general
        )
    }

    // MARK: - Wiring against a real SettingsStore

    func testStoreWithNoCredentialResolvesToAIEngines() {
        let harness = AppStateHarness(apiKey: "")
        harness.settingsStore.aiProvider = .openAI

        XCTAssertFalse(
            harness.settingsStore.hasUsableAIProviderCredential,
            "Precondition: an empty OpenAI key means no usable credential."
        )
        XCTAssertEqual(
            SettingsView.initialSection(
                hasUsableAIProviderCredential: harness.settingsStore.hasUsableAIProviderCredential
            ),
            .aiEngines
        )
    }

    func testStoreWithCredentialResolvesToGeneral() {
        let harness = AppStateHarness(apiKey: "sk-test-123")
        harness.settingsStore.aiProvider = .openAI

        XCTAssertTrue(
            harness.settingsStore.hasUsableAIProviderCredential,
            "Precondition: a present OpenAI key means a usable credential."
        )
        XCTAssertEqual(
            SettingsView.initialSection(
                hasUsableAIProviderCredential: harness.settingsStore.hasUsableAIProviderCredential
            ),
            .general
        )
    }

    /// Local providers report `true` unconditionally — they need no credential —
    /// so they keep the General landing even with an empty key. This pins the
    /// behavior a review flagged as easy to misread as a bug.
    func testKeylessLocalProviderKeepsGeneralLanding() {
        let harness = AppStateHarness(apiKey: "")
        harness.settingsStore.aiProvider = .parakeetLocal

        XCTAssertTrue(
            harness.settingsStore.hasUsableAIProviderCredential,
            "Local (Parakeet) requires no API key, so credential readiness is true even with an empty key."
        )
        XCTAssertEqual(
            SettingsView.initialSection(
                hasUsableAIProviderCredential: harness.settingsStore.hasUsableAIProviderCredential
            ),
            .general,
            "A keyless local provider was never blocked by a missing credential, so it should not be redirected."
        )
    }

    // MARK: - The single-render wiring (#1291)

    /// The settings screen shows a refused endpoint's refusal once: the warning
    /// next to the base URL field says it, and the compatibility issue is
    /// rendered only when the store hands the screen something to render. The
    /// decision lives in `SettingsStore.aiProviderCompatibilityIssueToRender`;
    /// the view has none to make. A store test alone cannot see the view, so
    /// restoring the pre-#1273 condition would pass a green suite — this pins
    /// the wiring the same way the pure-mapping tests above pin `initialSection`.
    func testTheSettingsViewRendersOnlyTheStoresRenderProperty() throws {
        let viewURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Views/AISetupSectionsView.swift")
        let source = try String(contentsOf: viewURL, encoding: .utf8)
        let withoutRenderProperty = source.replacingOccurrences(
            of: "aiProviderCompatibilityIssueToRender",
            with: ""
        )
        XCTAssertFalse(
            withoutRenderProperty.contains("aiProviderCompatibilityIssue"),
            "The settings screen must render the store's render property instead of consulting aiProviderCompatibilityIssue directly (#1291)."
        )
    }
}

/// #1504 point 3: a failure caused by a refused key has to lead to the AI
/// provider settings, and every other failure keeps the retry alone.
///
/// The decision is made from the saved reason of the failure. The old rule
/// asked whether a key happened to be in the keychain right now, which hid the
/// Settings button exactly when it was needed — a revoked key is still saved —
/// and sent a session that failed for another reason to Settings merely
/// because the user had no key.
final class ProviderSetupRecoveryTests: XCTestCase {
    // MARK: - The issue-extraction notice

    func testARefusedCredentialLeadsToSettingsAndKeepsTheRetry() {
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: .providerSetup),
            [.openSettings, .retryIssueExtraction],
            "Open Settings comes first; the retry stays as the second button."
        )
    }

    func testEveryOtherFailureKeepsTheRetryAlone() {
        for reason in [
            IssueExtractionFailureReason.providerQuotaExhausted,
            .rateLimited,
            .connection,
            .other
        ] {
            XCTAssertEqual(
                IssueExtractionFailureNotice.actions(for: reason),
                [.retryIssueExtraction],
                "\(reason.rawValue) is not a credential failure."
            )
        }
    }

    func testTheSavedReasonCoversAMissingRefusedOrRevokedKey() {
        XCTAssertEqual(IssueExtractionFailureReason(AppError.missingAPIKey), .providerSetup)
        XCTAssertEqual(IssueExtractionFailureReason(AppError.invalidAPIKey), .providerSetup)
        XCTAssertEqual(IssueExtractionFailureReason(AppError.revokedAPIKey), .providerSetup)
    }

    /// A provider that refuses the request answers 403. The reason is
    /// often not the key: the region may be unsupported, the organisation may
    /// not have access to the model, or the organisation may forbid the
    /// request. So the app must not call the key wrong (#1504).
    func testA403IsAProviderRefusalAndNotAWrongKey() {
        let body = """
        {"error":{"message":"Your API key does not have permission to use this model."}}
        """
        let mapped = OpenAIErrorMapper.mapResponse(
            statusCode: 403,
            data: Data(body.utf8),
            fallback: AppError.issueExtractionFailure
        )

        XCTAssertEqual(
            mapped,
            .providerRefusedRequest("Your API key does not have permission to use this model."),
            "A 403 that is not a revocation is a refusal of the request, not a wrong key."
        )
        XCTAssertEqual(
            IssueExtractionFailureReason(mapped),
            .providerSetup,
            "It still leads to the provider settings, where the model is chosen."
        )
    }

    /// The message must not blame the key. A person whose region or
    /// organisation is the problem must not be told that their key is wrong,
    /// and must not be sent off to replace a key that works.
    func testTheRefusalMessageSaysWhatToCheckAndNotThatTheKeyIsWrong() {
        let message = AppError.providerRefusedRequest("Unsupported country, region, or territory.").userMessage

        XCTAssertTrue(
            message.contains("OpenAI refused the request"),
            "The message says that the provider refused the request."
        )
        XCTAssertTrue(message.contains("region"), "It says to check the region.")
        XCTAssertTrue(message.contains("model"), "It says to check the model.")
        XCTAssertTrue(message.contains("organisation"), "It says to check the organisation.")
        XCTAssertFalse(
            message.localizedCaseInsensitiveContains("api key was rejected"),
            "The key may be perfectly fine, so the app must not say it was rejected."
        )
        XCTAssertFalse(
            message.localizedCaseInsensitiveContains("replace it"),
            "The app must not send the person off to replace a key that works."
        )
    }

    func testARevokedKeyIsStillARefusedCredential() {
        let body = """
        {"error":{"message":"Your key was revoked."}}
        """
        let mapped = OpenAIErrorMapper.mapResponse(
            statusCode: 403,
            data: Data(body.utf8),
            fallback: AppError.issueExtractionFailure
        )

        XCTAssertEqual(mapped, .revokedAPIKey)
        XCTAssertEqual(IssueExtractionFailureReason(mapped), .providerSetup)
    }

    // MARK: - Sessions saved before this change

    /// A session saved before this change carries the coarse reason it was
    /// saved with. It has to stay readable, and it has to keep leading to the
    /// provider settings.
    func testASessionSavedBeforeThisChangeStillReadsAndStillLeadsToSettings() throws {
        let saved = """
        {"reason":"providerSetup","failedAt":700000000}
        """
        let failure = try JSONDecoder().decode(IssueExtractionFailure.self, from: Data(saved.utf8))

        XCTAssertEqual(failure.reason, .providerSetup)
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: failure.reason),
            [.openSettings, .retryIssueExtraction],
            "A session saved before this change must still lead to the provider settings."
        )
    }

    func testAReasonFromANewerVersionStaysReadable() throws {
        let saved = """
        {"reason":"somethingFromTheFuture","failedAt":700000000}
        """
        let failure = try JSONDecoder().decode(IssueExtractionFailure.self, from: Data(saved.utf8))

        XCTAssertEqual(failure.reason, .other)
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: failure.reason),
            [.retryIssueExtraction]
        )
    }

    // MARK: - The recording that never got a transcript

    func testARecordingThatFailedForAKeyReasonOffersTheSettings() {
        for reason in [
            PendingTranscriptionFailureReason.missingAPIKey,
            .invalidAPIKey,
            .revokedAPIKey,
            .providerSetup
        ] {
            XCTAssertTrue(
                PendingTranscriptionBanner.needsProviderSetup(for: [reason]),
                "\(reason.rawValue) is fixed in the provider setup."
            )
        }
    }

    func testARecordingThatFailedForAnotherReasonDoesNot() {
        for reason in [
            PendingTranscriptionFailureReason.networkTimeout,
            .networkFailure,
            .rateLimited,
            .providerQuotaExhausted,
            .providerRejected,
            .transcriptionFailure,
            .emptyTranscript,
            .crashRecovery
        ] {
            XCTAssertFalse(
                PendingTranscriptionBanner.needsProviderSetup(for: [reason]),
                "\(reason.rawValue) is not a credential failure."
            )
        }
    }

    func testOneRefusedKeyAmongThePendingRecordingsIsEnough() {
        XCTAssertTrue(
            PendingTranscriptionBanner.needsProviderSetup(for: [.networkTimeout, .revokedAPIKey]),
            "One refused key among the pending recordings is a setup problem."
        )
    }

    func testNoPendingRecordingsNeedNoSettings() {
        XCTAssertFalse(PendingTranscriptionBanner.needsProviderSetup(for: []))
    }

    // MARK: - The decision does not read the keychain

    /// Pins the signal, not just the rule: a view that asked the keychain
    /// again would pass every mapping test above while still hiding the
    /// Settings button for a session whose key was refused.
    func testTheNoticeDoesNotAskWhetherAKeyIsPresent() throws {
        let viewURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Views/TranscriptRecoveryAndHistoryViews.swift")
        let source = try String(contentsOf: viewURL, encoding: .utf8)

        XCTAssertFalse(
            source.contains("needsAPIKeySetup"),
            "The notice must decide from the saved failure reason, not from the keychain (#1504)."
        )
    }
}
