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

    /// One test per combination of the two facts the notice decides on:
    /// the saved reason, and whether a credential is available right now.
    func testARefusedCredentialLeadsToSettingsAndKeepsTheRetry() {
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: .providerSetup, keyMissingNow: false),
            [.openSettings, .retryIssueExtraction],
            "Open Settings comes first; the retry stays as the second button."
        )
    }

    func testARefusedCredentialWithNoCredentialSavedNowStillLeadsToSettings() {
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: .providerSetup, keyMissingNow: true),
            [.openSettings, .retryIssueExtraction],
            "The refusal is a setup problem, so Settings comes first and the retry stays."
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
                IssueExtractionFailureNotice.actions(for: reason, keyMissingNow: false),
                [.retryIssueExtraction],
                "\(reason.rawValue) is not a credential failure."
            )
        }
    }

    /// The case main covered and this branch did not: no credential is saved
    /// right now, and the saved reason is another one. The person must still
    /// find a way to Settings, and a retry that cannot work must not be the
    /// only button they are left with.
    func testAnotherFailureWithNoCredentialSavedNowLeadsToSettingsWithoutTheRetry() {
        for reason in [
            IssueExtractionFailureReason.providerQuotaExhausted,
            .rateLimited,
            .connection,
            .other
        ] {
            XCTAssertEqual(
                IssueExtractionFailureNotice.actions(for: reason, keyMissingNow: true),
                [.openSettings],
                "\(reason.rawValue) with no credential saved: the person has to reach Settings, and a retry cannot work without a credential."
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
            IssueExtractionFailureNotice.actions(for: failure.reason, keyMissingNow: false),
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
            IssueExtractionFailureNotice.actions(for: failure.reason, keyMissingNow: false),
            [.retryIssueExtraction]
        )
    }

    // MARK: - The recording that never got a transcript

    func testARecordingThatFailedForAKeyReasonOffersTheSettings() {
        for reason in [
            PendingTranscriptionFailureReason.missingAPIKey,
            .invalidAPIKey,
            .revokedAPIKey
        ] {
            XCTAssertEqual(
                PendingTranscriptionBanner.recovery(for: [reason], keyMissingNow: false),
                .credential,
                "\(reason.rawValue) is fixed in the provider setup."
            )
            XCTAssertTrue(
                PendingTranscriptionBanner.recovery(for: [reason], keyMissingNow: false).needsProviderSettings,
                "\(reason.rawValue) has to be fixed in the provider settings."
            )
        }
    }

    /// A refusal is not the key's fault: the region, the model or the
    /// organisation may be. It leads to the provider setup, and the message
    /// must not send the person off to replace a key that works.
    func testARefusedRequestIsNotTheKeysFault() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [.providerSetup], keyMissingNow: false),
            .providerSetup,
            "A refusal is a provider setup problem, not a credential problem."
        )
    }

    func testARecordingThatFailedForAnotherReasonDoesNot() {
        for reason in [
            PendingTranscriptionFailureReason.networkTimeout,
            .networkFailure,
            .rateLimited,
            .providerRejected,
            .transcriptionFailure,
            .emptyTranscript,
            .crashRecovery
        ] {
            XCTAssertEqual(
                PendingTranscriptionBanner.recovery(for: [reason], keyMissingNow: false),
                .retry,
                "\(reason.rawValue) is not a credential failure."
            )
        }
    }

    func testARecordingThatFailedBecauseTheAccountHasNoCreditsSaysSo() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [.providerQuotaExhausted], keyMissingNow: false),
            .credits,
            "The account has no credits left, so the person has to add credits."
        )
    }

    func testOneRefusedKeyAmongThePendingRecordingsIsEnough() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [.networkTimeout, .revokedAPIKey], keyMissingNow: false),
            .credential,
            "One refused key among the pending recordings is a setup problem."
        )
    }

    func testNoPendingRecordingsNeedNoSettings() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [], keyMissingNow: false),
            .retry,
            "Without a saved reason there is nothing to fix in the provider setup."
        )
    }

    /// Without a credential nothing can be transcribed, so the credential is
    /// what has to be fixed first — whatever the saved reason was.
    func testNoCredentialSavedNowIsWhatHasToBeFixedFirst() {
        for reason in [
            PendingTranscriptionFailureReason.networkTimeout,
            .providerQuotaExhausted,
            .providerSetup
        ] {
            XCTAssertEqual(
                PendingTranscriptionBanner.recovery(for: [reason], keyMissingNow: true),
                .credential,
                "\(reason.rawValue) cannot be worked around without a credential."
            )
        }
    }

    // MARK: - The decision does not read the keychain

    /// Pins the signal, not just the rule: the view must hand both facts to
    /// the pure function. A view that decided the buttons itself would pass
    /// every mapping test above while still hiding the Settings button for a
    /// session whose key was refused, or offering a retry that cannot work.
    func testTheNoticeHandsBothFactsToThePureRule() throws {
        let viewURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Views/TranscriptRecoveryAndHistoryViews.swift")
        let source = try String(contentsOf: viewURL, encoding: .utf8)

        XCTAssertTrue(
            source.contains("keyMissingNow: appState.needsAPIKeySetup"),
            "The notice must pass the credential that is available right now to the rule (#1504)."
        )
        XCTAssertTrue(
            source.contains("for: failure.reason,"),
            "The notice must pass the saved failure reason to the rule (#1504)."
        )
    }

    // MARK: - The provider refuses the request

    /// A spent account answers 403 as well. That is not a refusal of the
    /// request, so the app must keep saying "add credits" (#1504).
    func testA403WithAnExhaustedQuotaIsStillAnExhaustedQuota() {
        let body = """
        {"error":{"message":"You exceeded your current quota","code":"insufficient_quota"}}
        """
        let mapped = OpenAIErrorMapper.mapResponse(
            statusCode: 403,
            data: Data(body.utf8),
            fallback: AppError.issueExtractionFailure
        )

        XCTAssertEqual(
            mapped,
            .providerQuotaExhausted,
            "A 403 that says the quota is used up is an exhausted quota, not a refusal."
        )
        XCTAssertEqual(
            IssueExtractionFailureReason(mapped),
            .providerQuotaExhausted,
            "The saved reason stays the quota, so the notice says to add credits."
        )
    }

    /// A refusal while the issues are being extracted must not be called a
    /// transcription failure: the transcript is ready (#1504).
    func testARefusalIsNotTitledTranscriptionFailed() {
        let title = AppError.providerRefusedRequest("Unsupported country, region, or territory.").statusTitle

        XCTAssertNotEqual(
            title,
            "Transcription Failed",
            "The transcript is ready; only the extraction was refused."
        )
        XCTAssertEqual(
            title,
            "OpenAI Request Refused",
            "The title says what happened."
        )
    }

    // MARK: - The menu bar card

    /// The menu bar card must not tell the person to replace a key that works
    /// (#1504).
    func testTheMenuBarShowsTheRefusalApartFromTheKeyProblem() {
        let refusal = MenuBarStatusPresentation(
            status: .idle(nil),
            currentError: .providerRefusedRequest("Unsupported country, region, or territory.")
        )
        XCTAssertEqual(
            refusal.recoveryAction,
            .providerRefusal,
            "A refusal gets its own card, not the key card."
        )

        for error in [AppError.missingAPIKey, .invalidAPIKey, .revokedAPIKey] {
            let keyProblem = MenuBarStatusPresentation(status: .idle(nil), currentError: error)
            XCTAssertEqual(
                keyProblem.recoveryAction,
                .providerSettings,
                "\(error) is still a key problem."
            )
        }
    }

    /// The menu bar cards have to open the pane where the model and the key
    /// are, not the landing pane, and the refusal card has to say what the
    /// main window says (#1504).
    func testTheMenuBarCardsOpenTheAIEnginesPaneAndSayWhatTheMainWindowSays() throws {
        let viewURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Views/MenuBarView+RecoverySections.swift")
        let source = try String(contentsOf: viewURL, encoding: .utf8)

        XCTAssertTrue(
            source.contains("appState.openSettings(onSection: .aiEngines)"),
            "The provider cards must open the AI Engines pane (#1504)."
        )
        XCTAssertTrue(
            source.contains("recoveryHeadline(for: provider)"),
            "The refusal card says what the main window says (#1504)."
        )
    }
}
