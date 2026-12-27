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
            [.openSettings],
            "Without a credential a retry cannot work, so Settings is the only way out."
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
            let recovery = PendingTranscriptionBanner.recovery(for: [reason], keyMissingNow: false)
            XCTAssertTrue(
                recovery.needsProviderSetup,
                "\(reason.rawValue) has to be fixed in the provider setup."
            )
            XCTAssertTrue(
                recovery.isCredentialFailure,
                "\(reason.rawValue) is a credential failure."
            )
        }
    }

    /// A refusal is not the key's fault: the region, the model or the
    /// organisation may be. It leads to the provider setup, and the message
    /// must not send the person off to replace a key that works.
    func testARefusedRequestIsNotTheKeysFault() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [.providerSetup], keyMissingNow: false),
            ProviderFailureGuidance.Failure.refusal(providerReason: nil),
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
                .transient,
                "\(reason.rawValue) is not a credential failure."
            )
        }
    }

    func testARecordingThatFailedBecauseTheAccountHasNoCreditsSaysSo() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [.providerQuotaExhausted], keyMissingNow: false),
            ProviderFailureGuidance.Failure.quotaExhausted,
            "The account has no credits left, so the person has to add credits."
        )
    }

    func testOneRefusedKeyAmongThePendingRecordingsIsEnough() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [.networkTimeout, .revokedAPIKey], keyMissingNow: false),
            ProviderFailureGuidance.Failure.rejectedCredential,
            "One refused key among the pending recordings is a setup problem."
        )
    }

    func testNoPendingRecordingsNeedNoSettings() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [], keyMissingNow: false),
            ProviderFailureGuidance.Failure.transient,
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
                ProviderFailureGuidance.Failure.missingCredential,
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

/// The one provider-failure table, tested as a table (#1504).
///
/// Every surface that shows a provider failure reads this table, so the table
/// is where the behaviour is pinned: one test over every combination of the
/// failure, the provider, whether a credential is saved now and whether the
/// settings changed since the failure — and one test per surface that it uses
/// the table.
final class ProviderFailureGuidanceTests: XCTestCase {
    private let failures: [ProviderFailureGuidance.Failure] = [
        .missingCredential,
        .rejectedCredential,
        .refusal(providerReason: "Unsupported country, region, or territory."),
        .quotaExhausted,
        .transient
    ]

    private func isRefusal(_ failure: ProviderFailureGuidance.Failure) -> Bool {
        if case .refusal = failure {
            return true
        }

        return false
    }

    /// The whole table: every failure, every provider, a credential saved now
    /// or not, and the settings changed since the failure or not.
    func testTheWholeTable() {
        for failure in failures {
            for provider in AIProvider.allCases {
                for credentialSavedNow in [true, false] {
                    for settingsChangedSinceFailure in [true, false] {
                        let facts = ProviderFailureGuidance.Facts(
                            provider: provider,
                            credentialSavedNow: credentialSavedNow,
                            settingsChangedSinceFailure: settingsChangedSinceFailure
                        )
                        let guidance = ProviderFailureGuidance.guidance(
                            for: failure,
                            facts: facts,
                            text: "The failure happened."
                        )

                        XCTAssertEqual(guidance.failure, failure)
                        XCTAssertFalse(guidance.title.isEmpty, "Every failure has a short title.")
                        XCTAssertFalse(guidance.headline.isEmpty, "Every failure has a headline.")
                        XCTAssertFalse(guidance.cardText.isEmpty, "Every failure has a card text.")

                        if let mainAction = guidance.mainAction {
                            XCTAssertEqual(
                                mainAction,
                                ProviderFailureGuidance.Action.openSettings(SettingsPaneRequest.aiEngines),
                                "The provider settings live on one pane, so that is the only destination."
                            )
                        }

                        if let secondAction = guidance.secondAction, case .retry = secondAction {
                            XCTAssertTrue(
                                credentialSavedNow || isRefusal(failure),
                                "A retry needs a credential, unless the provider refused the request and the person may fix the setup and try again."
                            )
                        }
                    }
                }
            }
        }
    }

    /// P1: a refusal must never be presented as a provider that is configured
    /// now, and its reason must stay visible (#1504).
    func testARefusalIsNeverPresentedAsConfiguredNow() {
        for provider in AIProvider.allCases {
            for credentialSavedNow in [true, false] {
                for settingsChangedSinceFailure in [true, false] {
                    let facts = ProviderFailureGuidance.Facts(
                        provider: provider,
                        credentialSavedNow: credentialSavedNow,
                        settingsChangedSinceFailure: settingsChangedSinceFailure
                    )
                    let guidance = ProviderFailureGuidance.guidance(
                        for: .refusal(providerReason: "Unsupported country, region, or territory."),
                        facts: facts,
                        text: "The failure happened."
                    )

                    XCTAssertNotEqual(
                        guidance.title,
                        ProviderFailureGuidance.settingsUpdatedTitle,
                        "A refusal is never a provider that has been configured."
                    )
                    XCTAssertFalse(
                        guidance.headline.contains("Provider settings updated"),
                        "A refusal never says that the provider settings were updated."
                    )
                    XCTAssertFalse(
                        guidance.text.localizedCaseInsensitiveContains("configured now"),
                        "A refusal never says that the provider is configured now."
                    )
                    XCTAssertTrue(
                        guidance.title.hasSuffix("Request Refused"),
                        "The title says that the request was refused."
                    )
                    XCTAssertTrue(
                        guidance.headline.contains("refused the request"),
                        "The headline says that the provider refused the request."
                    )
                }
            }
        }
    }

    /// The live refusal keeps the provider's own reason, during transcription
    /// and during issue extraction (#1504).
    func testTheLiveRefusalKeepsTheProvidersReason() {
        let guidance = ProviderFailureGuidance.guidance(
            forError: AppError.providerRefusedRequest("Unsupported country, region, or territory."),
            facts: ProviderFailureGuidance.Facts(
                provider: .openAI,
                credentialSavedNow: true,
                settingsChangedSinceFailure: false
            )
        )

        XCTAssertEqual(guidance?.title, "OpenAI Request Refused")
        XCTAssertTrue(
            guidance?.text.contains("Unsupported country, region, or territory.") ?? false,
            "The provider's own reason stays visible."
        )
        XCTAssertTrue(guidance?.text.contains("region") ?? false, "It says to check the region.")
        XCTAssertTrue(guidance?.text.contains("model") ?? false, "It says to check the model.")
        XCTAssertTrue(guidance?.text.contains("organisation") ?? false, "It says to check the organisation.")
    }

    /// P2: a compatible or local provider is never called OpenAI (#1504).
    func testACompatibleProviderIsNeverCalledOpenAI() {
        for provider in [AIProvider.openAICompatible, .localCompatible, .parakeetLocal] {
            let guidance = ProviderFailureGuidance.guidance(
                forError: AppError.providerRefusedRequest("Unsupported country, region, or territory."),
                facts: ProviderFailureGuidance.Facts(
                    provider: provider,
                    credentialSavedNow: true,
                    settingsChangedSinceFailure: false
                )
            )

            XCTAssertTrue(
                guidance?.text.hasPrefix("\(provider.displayName) refused the request") ?? false,
                "\(provider.displayName) is named, and it is named as itself."
            )
        }

        let local = AppError.providerRefusedRequest("Unsupported country").userMessage(for: .localCompatible)
        XCTAssertFalse(local.contains("OpenAI"), "A local provider's refusal never says OpenAI.")
    }

    /// P2: a refusal opens Settings on the AI Engines pane (#1504).
    func testARefusalOpensSettingsOnTheAIEnginesPane() {
        XCTAssertEqual(
            ProviderFailureGuidance.settingsPane(forFailure: ProviderFailureGuidance.Failure.refusal(providerReason: "Unsupported country")),
            SettingsPaneRequest.aiEngines,
            "The model, the credential and the endpoint are on the AI Engines pane."
        )
        XCTAssertEqual(
            ProviderFailureGuidance.settingsPane(forFailure: ProviderFailureGuidance.Failure.missingCredential),
            SettingsPaneRequest.aiEngines
        )
        XCTAssertNil(
            ProviderFailureGuidance.settingsPane(forFailure: ProviderFailureGuidance.Failure.quotaExhausted),
            "There is nothing to fix in the provider settings when the account has no credits."
        )
        XCTAssertNil(
            ProviderFailureGuidance.settingsPane(forFailure: ProviderFailureGuidance.Failure.transient),
            "There is nothing to fix in the provider settings when the connection failed."
        )
    }

    /// The credential failure that the person has already fixed is the only
    /// one that may say that the provider is configured now.
    func testOnlyAFixedCredentialFailureSaysTheProviderIsConfiguredNow() {
        let facts = ProviderFailureGuidance.Facts(
            provider: .openAI,
            credentialSavedNow: true,
            settingsChangedSinceFailure: true
        )
        let guidance = ProviderFailureGuidance.guidance(
            for: .missingCredential,
            facts: facts,
            text: "The failure happened."
        )

        XCTAssertEqual(guidance?.title, ProviderFailureGuidance.settingsUpdatedTitle)
        XCTAssertEqual(guidance?.headline, "Provider settings updated.")
        XCTAssertTrue(
            guidance?.text.contains("configured now") ?? false,
            "The person fixed the credential, so the app says so."
        )
    }

    // MARK: - One test per surface

    /// The menu bar popover reads the table: a refusal gets its own card and
    /// a key problem keeps the key card (#1504).
    func testTheMenuBarPopoverUsesTheTable() {
        let refusal = MenuBarStatusPresentation(
            status: .idle(nil),
            currentError: .providerRefusedRequest("Unsupported country, region, or territory.")
        )
        XCTAssertEqual(refusal.recoveryAction, .providerRefusal, "A refusal is not a key problem.")

        for error in [AppError.missingAPIKey, .invalidAPIKey, .revokedAPIKey] {
            let keyProblem = MenuBarStatusPresentation(status: .idle(nil), currentError: error)
            XCTAssertEqual(keyProblem.recoveryAction, .providerSettings, "\(error) is a key problem.")
        }
    }

    /// The recording panel reads the table: the badge, the headline and the
    /// message (#1504).
    func testTheRecordingPanelUsesTheTable() {
        let guidance = ProviderFailureGuidance.guidance(
            forError: AppError.providerRefusedRequest("Unsupported country, region, or territory."),
            facts: ProviderFailureGuidance.Facts(
                provider: .openAI,
                credentialSavedNow: true,
                settingsChangedSinceFailure: false
            )
        )

        XCTAssertEqual(guidance?.title, "OpenAI Request Refused", "The badge says what happened.")
        XCTAssertEqual(
            guidance?.headline,
            "OpenAI refused the request. Check the region, the model and the organisation.",
            "The headline keeps the provider's reason."
        )
    }

    /// The main window's notice reads the table (#1504).
    func testTheMainWindowNoticeUsesTheTable() {
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: .providerSetup, keyMissingNow: false),
            [.openSettings, .retryIssueExtraction],
            "A refused request leads to the provider settings and keeps the retry."
        )
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: .providerQuotaExhausted, keyMissingNow: false),
            [.retryIssueExtraction],
            "A spent account keeps the retry alone."
        )
        XCTAssertEqual(
            IssueExtractionFailureNotice.actions(for: .other, keyMissingNow: true),
            [.openSettings],
            "Without a credential the retry cannot work, so Settings is the only way out."
        )
    }

    /// The session-list banner reads the table (#1504).
    func testTheSessionListBannerUsesTheTable() {
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [.providerSetup], keyMissingNow: false),
            ProviderFailureGuidance.Failure.refusal(providerReason: nil),
            "A refused request is a provider setup problem, not a credential problem."
        )
        XCTAssertEqual(
            PendingTranscriptionBanner.recovery(for: [.providerQuotaExhausted], keyMissingNow: false),
            ProviderFailureGuidance.Failure.quotaExhausted
        )
        XCTAssertTrue(
            PendingTranscriptionBanner.recovery(for: [.providerSetup], keyMissingNow: false).needsProviderSetup,
            "A refused request has to be fixed in the provider setup."
        )
    }

    /// The session-library card reads the table (#1504).
    func testTheSessionLibraryCardUsesTheTable() {
        let refusal = ProviderFailureGuidance.Failure.refusal(providerReason: nil)
        XCTAssertEqual(
            refusal.savedSessionAdvice(for: .openAI),
            "Check the OpenAI setup in Settings if needed, then retry the saved session.",
            "A refused request never says to replace a key that works."
        )

        let missing = ProviderFailureGuidance.Failure.missingCredential
        XCTAssertEqual(
            missing.savedSessionAdvice(for: .openAI),
            "Restore or replace your OpenAI API key in Settings if needed, then retry the saved session."
        )
    }

    /// The automatic opening of Settings reads the table (#1504).
    func testTheAutomaticOpeningOfSettingsUsesTheTable() throws {
        let viewURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Services/AppErrorPresenter.swift")
        let source = try String(contentsOf: viewURL, encoding: .utf8)

        XCTAssertTrue(
            source.contains("ProviderFailureGuidance.settingsPane(forFailure:"),
            "The automatic opening of Settings must read the one table (#1504)."
        )
        XCTAssertTrue(
            source.contains("presentationState.requestedSettingsSection"),
            "The automatic opening of Settings must ask for the AI Engines pane (#1504)."
        )
    }

    // MARK: - The busy guard (#1504, Codex comment 5068590794)

    /// The provider settings are locked while work is in progress, and the
    /// same rule guards the welcome tour's provider choice (#1504).
    func testTheProviderSettingsAreLockedWhileWorkIsInProgress() {
        XCTAssertTrue(
            ProviderSettingsBusyRule.controlsDisabled(
                isRecordingOrTranscribing: true,
                isExtractingIssues: false,
                isExporting: false
            ),
            "A recording must keep the provider it was started with."
        )
        XCTAssertTrue(
            ProviderSettingsBusyRule.controlsDisabled(
                isRecordingOrTranscribing: false,
                isExtractingIssues: true,
                isExporting: false
            ),
            "An issue extraction in progress locks the provider settings."
        )
        XCTAssertTrue(
            ProviderSettingsBusyRule.controlsDisabled(
                isRecordingOrTranscribing: false,
                isExtractingIssues: false,
                isExporting: true
            ),
            "An export in progress locks the provider settings."
        )
        XCTAssertFalse(
            ProviderSettingsBusyRule.controlsDisabled(
                isRecordingOrTranscribing: false,
                isExtractingIssues: false,
                isExporting: false
            ),
            "An idle app may change the provider."
        )
    }

    /// The tour's provider choice goes through the guarded setter, so the
    /// mutation itself is guarded and not only the button (#1504).
    func testTheTourProviderChoiceGoesThroughTheGuardedSetter() throws {
        let viewURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Views/WelcomeView.swift")
        let source = try String(contentsOf: viewURL, encoding: .utf8)

        XCTAssertTrue(
            source.contains("appState.selectAIProvider(choice.provider)"),
            "The tour must not set the provider directly (#1504)."
        )
        XCTAssertFalse(
            source.contains("settingsStore.aiProvider = choice.provider"),
            "The tour must not set the provider directly (#1504)."
        )
        XCTAssertTrue(
            source.contains("appState.providerSettingsControlsDisabled"),
            "The tour's choices are disabled while work is in progress (#1504)."
        )
    }
}
