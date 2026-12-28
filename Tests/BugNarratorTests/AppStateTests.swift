import AppKit
import AVFAudio
import Combine
import XCTest
@testable import BugNarrator

@MainActor
final class AppStateTests: XCTestCase {
    func testPresentationStateBacksAppStateStatusErrorAndToastFacade() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        var appStateChangeCount = 0
        let cancellable = harness.appState.objectWillChange.sink {
            appStateChangeCount += 1
        }
        defer { cancellable.cancel() }

        harness.appState.presentationState.setStatus(.error("Needs attention"), error: .missingAPIKey)
        harness.appState.presentationState.showToast(TransientToast(message: "Saved", style: .success))

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(harness.appState.status.detail, "Needs attention")
        XCTAssertEqual(harness.appState.currentError, .missingAPIKey)
        XCTAssertEqual(harness.appState.transientToast?.message, "Saved")
        XCTAssertGreaterThanOrEqual(appStateChangeCount, 2)
    }

    func testSettingsStoreChangesInvalidateMenuFacingSetupState() {
        let harness = AppStateHarness(apiKey: "")
        defer { harness.cleanup() }

        // Pinned: this test verifies the KEYED-provider path, so it must not
        // depend on whatever the global default happens to be (#1026).
        harness.settingsStore.aiProvider = .openAI

        XCTAssertTrue(harness.appState.needsAPIKeySetup)

        var appStateChangeCount = 0
        let cancellable = harness.appState.objectWillChange.sink {
            appStateChangeCount += 1
        }
        defer { cancellable.cancel() }

        harness.settingsStore.apiKey = "fixture-openai-key"

        XCTAssertFalse(harness.appState.needsAPIKeySetup)
        XCTAssertGreaterThanOrEqual(appStateChangeCount, 1)
    }

    /// A rejected key is still saved, so a saved key alone must not make the
    /// app say that the provider is configured now (#1504).
    func testARejectedKeyIsNotCalledConfiguredUntilTheSettingsChange() {
        let harness = AppStateHarness(apiKey: "fixture-openai-key")
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI

        for error in [AppError.invalidAPIKey, .revokedAPIKey] {
            harness.appState.presentationState.setStatus(.error("The key was rejected."), error: error)

            XCTAssertFalse(harness.appState.needsAPIKeySetup)
            XCTAssertFalse(harness.appState.providerSettingsChangedSinceFailure)
            XCTAssertEqual(harness.appState.userFacingStatusMessage, "The key was rejected.")

            // Writing the same key again is not a change.
            let sameKey = harness.settingsStore.apiKey
            harness.settingsStore.apiKey = sameKey
            XCTAssertFalse(harness.appState.providerSettingsChangedSinceFailure)

            // Neither is a change that was undone.
            harness.settingsStore.aiProvider = .parakeetLocal
            harness.settingsStore.aiProvider = .openAI
            harness.settingsStore.apiKey = sameKey + "-typo"
            harness.settingsStore.apiKey = sameKey
            XCTAssertFalse(harness.appState.providerSettingsChangedSinceFailure)
            XCTAssertEqual(harness.appState.statusBadgeTitle, "OpenAI Key Rejected")

            harness.settingsStore.apiKey = sameKey + "-new"
            XCTAssertTrue(harness.appState.providerSettingsChangedSinceFailure)
            XCTAssertEqual(
                harness.appState.currentProviderFailureGuidance?.title,
                ProviderFailureGuidance.settingsUpdatedTitle
            )
            XCTAssertEqual(harness.appState.statusBadgeTitle, ProviderFailureGuidance.settingsUpdatedTitle)
        }
    }

    /// The field is emptied once a key is in the Keychain. A replaced key must
    /// stay a replaced key after it is saved, and the old one a rejected one.
    func testAReplacedKeyStaysReplacedAfterItIsSaved() {
        let harness = AppStateHarness(apiKey: "fixture-openai-key")
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI
        XCTAssertEqual(harness.settingsStore.openAIAPIKeyForUserInitiatedAccess(), "fixture-openai-key")
        XCTAssertEqual(harness.settingsStore.apiKey, "", "The saved key is not kept in the field.")

        harness.appState.presentationState.setStatus(.error("The key was rejected."), error: .invalidAPIKey)
        XCTAssertEqual(harness.settingsStore.openAIAPIKeyForUserInitiatedAccess(), "fixture-openai-key")
        XCTAssertFalse(harness.appState.providerSettingsChangedSinceFailure)

        // A cancelled Keychain prompt changes nothing: the rejected key is
        // still the saved one.
        harness.keychainService.promptIsCancelled = true
        XCTAssertNil(harness.settingsStore.openAIAPIKeyForUserInitiatedAccess())
        XCTAssertFalse(harness.appState.providerSettingsChangedSinceFailure)
        XCTAssertNotEqual(
            harness.appState.currentProviderFailureGuidance?.title,
            ProviderFailureGuidance.settingsUpdatedTitle
        )
        harness.keychainService.promptIsCancelled = false

        harness.settingsStore.apiKey = "fixture-openai-key-2"
        XCTAssertTrue(harness.appState.providerSettingsChangedSinceFailure)
        XCTAssertEqual(harness.settingsStore.openAIAPIKeyForUserInitiatedAccess(), "fixture-openai-key-2")
        XCTAssertEqual(harness.settingsStore.apiKey, "")
        XCTAssertTrue(harness.appState.providerSettingsChangedSinceFailure)
    }

    /// The setter itself is guarded, not only the buttons (#1504).
    func testTheProviderCannotChangeWhileARecordingIsRunning() async throws {
        let harness = AppStateHarness(apiKey: "fixture-openai-key")
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI

        await harness.appState.startSession()
        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertFalse(harness.appState.selectAIProvider(.parakeetLocal))
        XCTAssertEqual(harness.settingsStore.aiProvider, .openAI)

        await harness.appState.cancelSession()
        XCTAssertTrue(harness.appState.selectAIProvider(.parakeetLocal))
        XCTAssertEqual(harness.settingsStore.aiProvider, .parakeetLocal)
    }

    /// A missing key is fixed as soon as one is saved, and a refusal is never
    /// answered by a change of the settings (#1504).
    func testAMissingKeyIsAnsweredByASavedOneAndARefusalIsNot() {
        let harness = AppStateHarness(apiKey: "")
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI

        harness.appState.presentationState.setStatus(.error("No key."), error: .missingAPIKey)
        XCTAssertFalse(harness.appState.providerSettingsChangedSinceFailure)
        harness.settingsStore.apiKey = "fixture-openai-key"
        XCTAssertTrue(harness.appState.providerSettingsChangedSinceFailure)

        harness.appState.presentationState.setStatus(
            .error("Refused."),
            error: .providerRefusedRequest("Unsupported country, region, or territory.")
        )
        harness.settingsStore.apiKey = "fixture-openai-key-2"
        XCTAssertFalse(harness.appState.providerSettingsChangedSinceFailure)
    }

    func testRecordingControlsStartFlowShowsPanelAndStartsSession() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        var phaseWhenShown: AppStatus.Phase?
        harness.appState.showRecordingControlWindow = {
            XCTFail("A successful hotkey start should use the nonactivating controls")
        }
        harness.appState.showActiveRecordingControls = {
            phaseWhenShown = harness.appState.status.phase
        }

        await harness.appState.openRecordingControlsAndStartSession()

        XCTAssertEqual(phaseWhenShown, .recording)

        phaseWhenShown = nil
        await harness.appState.openRecordingControlsAndStartSession()
        XCTAssertEqual(phaseWhenShown, .recording)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 1)
    }

    func testRepeatedStartHotkeyDoesNotActivateCaptureWhileRecordingStarts() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        harness.audioRecorder.suspendStart = true
        harness.appState.showRecordingControlWindow = {
            XCTFail("A repeated hotkey must not open the activating controls")
        }
        var compactShows = 0
        harness.appState.showActiveRecordingControls = { compactShows += 1 }

        let firstStart = Task { await harness.appState.openRecordingControlsAndStartSession() }
        await waitUntil { harness.audioRecorder.startCallCount > 0 }
        guard harness.audioRecorder.startCallCount == 1 else {
            harness.audioRecorder.resumeStart()
            await firstStart.value
            return XCTFail("The first start never reached the recorder")
        }
        await harness.appState.openRecordingControlsAndStartSession()
        XCTAssertEqual(compactShows, 0)

        harness.audioRecorder.resumeStart()
        await firstStart.value
        XCTAssertEqual(compactShows, 1)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 1)
    }

    func testOpenRecordingControlsShowsPanelWithoutStartingSession() {
        let harness = AppStateHarness(apiKey: "")
        defer { harness.cleanup() }

        var didOpenRecordingControls = false
        harness.appState.showRecordingControlWindow = {
            didOpenRecordingControls = true
        }

        harness.appState.openRecordingControls()

        XCTAssertTrue(didOpenRecordingControls)
        XCTAssertEqual(harness.appState.status.phase, .idle)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 0)
    }

    func testOpenSettingsDoesNotForceInteractiveSecretRefresh() {
        let harness = AppStateHarness(apiKey: "")
        defer { harness.cleanup() }

        var didOpenSettings = false
        harness.appState.showSettingsWindow = {
            didOpenSettings = true
        }

        harness.appState.openSettings()

        XCTAssertTrue(didOpenSettings)
        XCTAssertFalse(
            harness.keychainService.readRequests.contains {
                $0.allowInteraction
            }
        )
    }

    func testRefreshExportHistoryLoadsReceiptsForReviewSurface() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let receipt = ExportReceipt(
            fingerprint: "github:fixture",
            sourceIssueID: UUID(),
            destination: .github,
            targetIdentity: "ABD-Enterprises/bug-narrator",
            state: .succeeded,
            remoteIdentifier: "#42",
            remoteURL: URL(string: "https://github.com/ABD-Enterprises/bug-narrator/issues/42"),
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        await harness.exportService.setExportReceipts([receipt])

        await harness.appState.refreshExportHistory()

        XCTAssertEqual(harness.appState.exportHistory, [receipt])
    }

    /// #1401: a provider is needed to transcribe, not to record. A keyed
    /// provider with no key records anyway, and the stop preserves the session
    /// as a retryable pending transcription instead of losing it.
    func testStartSessionWithoutAPIKeyRecordsAndDefersTranscription() async throws {
        let harness = AppStateHarness(apiKey: "")
        defer { harness.cleanup() }

        // Pinned: this test verifies the KEYED-provider path, so it must not
        // depend on whatever the global default happens to be (#1026).
        harness.settingsStore.aiProvider = .openAI
        let recordedAudio = try harness.makeRecordedAudio(fileName: "no-key-record-and-defer")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]

        var didOpenSettings = false
        harness.appState.showSettingsWindow = {
            didOpenSettings = true
        }

        await harness.appState.startSession()

        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 1, "recording must not wait for a provider")
        XCTAssertFalse(didOpenSettings, "the start must not bounce the user to Settings")

        await harness.appState.stopSession()

        XCTAssertEqual(
            harness.transcriptStore.sessions.first?.pendingTranscription?.failureReason,
            .missingAPIKey,
            "the recording is preserved until the key arrives"
        )
    }

    /// #1401: a provider in an incompatible state blocks transcription, never
    /// the recording — and the refusal to transcribe happens at the stop (and
    /// retry) boundary, before any network work, so the plaintext-endpoint
    /// protection is untouched.
    func testStartSessionWithProviderCompatibilityIssueRecordsAndDefersTranscription() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.settingsStore.aiProvider = .localCompatible
        harness.settingsStore.preferredModel = "whisper-1"
        let recordedAudio = try harness.makeRecordedAudio(fileName: "compat-issue-record-and-defer")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        var didOpenSettings = false
        harness.appState.showSettingsWindow = {
            didOpenSettings = true
        }

        await harness.appState.startSession()

        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 1, "recording must not wait for a provider")
        XCTAssertFalse(didOpenSettings, "the start must not bounce the user to Settings")

        await harness.appState.stopSession()

        XCTAssertEqual(
            harness.transcriptStore.sessions.first?.pendingTranscription?.failureReason,
            .providerSetup,
            "the recording is preserved until the provider setup is fixed"
        )
    }

    func testAppStateRegistersDistinctRecordingHotkeys() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        XCTAssertEqual(
            harness.hotkeyManager.registeredShortcuts[.startRecording],
            harness.settingsStore.startRecordingHotkeyShortcut
        )
        XCTAssertEqual(
            harness.hotkeyManager.registeredShortcuts[.stopRecording],
            harness.settingsStore.stopRecordingHotkeyShortcut
        )
        XCTAssertEqual(
            harness.hotkeyManager.registeredShortcuts[.captureScreenshot],
            harness.settingsStore.screenshotHotkeyShortcut
        )
    }

    func testAppStateUpdatesRegisteredHotkeysWhenSettingsChange() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let updatedShortcut = HotkeyShortcut(
            keyCode: 7,
            modifiers: NSEvent.ModifierFlags.command.union(.option).rawValue
        )

        harness.settingsStore.startRecordingHotkeyShortcut = updatedShortcut

        XCTAssertEqual(harness.hotkeyManager.registeredShortcuts[.startRecording], updatedShortcut)
    }

    func testApplicationTerminationUnregistersHotkeys() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        XCTAssertFalse(harness.hotkeyManager.registeredShortcuts.isEmpty)

        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)

        XCTAssertTrue(harness.hotkeyManager.registeredShortcuts.isEmpty)
    }

    func testApplicationShouldTerminateAllowsQuitWhenNotRecording() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        XCTAssertEqual(harness.appState.applicationShouldTerminate(), .terminateNow)
    }

    func testApplicationShouldTerminateCancelsQuitWhileRecording() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        var didOpenRecordingControls = false
        harness.appState.showRecordingControlWindow = {
            didOpenRecordingControls = true
        }

        await harness.appState.startSession()

        let reply = harness.appState.applicationShouldTerminate()

        XCTAssertEqual(reply, .terminateCancel)
        XCTAssertTrue(didOpenRecordingControls)
        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.appState.transientToast?.message, "Stop recording before quitting SureForge Capture.")
    }

    func testDuplicateStartWhileAlreadyRecordingDoesNotStartTwice() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        await harness.appState.startSession()
        let activeSessionID = harness.appState.activeRecordingSession?.sessionID
        await harness.appState.startSession()

        XCTAssertEqual(harness.audioRecorder.startCallCount, 1)
        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.appState.activeRecordingSession?.sessionID, activeSessionID)
        XCTAssertTrue(harness.artifactsService.removedDirectories.isEmpty)
    }

    func testActiveRecordingSessionStatusIsScopedToActiveDraftOnly() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let savedSession = makeSampleTranscriptSession(index: 1)
        try harness.transcriptStore.add(savedSession)

        await harness.appState.startSession()

        let activeSessionID = try XCTUnwrap(harness.appState.activeRecordingSession?.sessionID)
        XCTAssertTrue(harness.appState.isActiveRecordingSession(activeSessionID))
        XCTAssertFalse(harness.appState.isActiveRecordingSession(savedSession.id))
    }

    func testStartSessionWithDeniedMicrophonePermissionFailsBeforeRecorderStarts() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.audioRecorder.permissionState = .denied

        await harness.appState.startSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(harness.appState.status.detail, AppError.microphonePermissionDenied.userMessage)
        XCTAssertEqual(harness.appState.currentError, .microphonePermissionDenied)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 0)
    }

    func testStartSessionDoesNotStartWhenPermissionLooksDeniedEvenIfProbeWouldSucceed() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.audioRecorder.permissionState = .denied
        harness.audioRecorder.activationProbeBehavior = .success

        await harness.appState.startSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(harness.appState.currentError, .microphonePermissionDenied)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 0)
        XCTAssertEqual(harness.audioRecorder.activationProbeCallCount, 0)
    }

    func testStartSessionWithRestrictedMicrophonePermissionFailsBeforeRecorderStarts() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.audioRecorder.permissionState = .restricted

        await harness.appState.startSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(harness.appState.currentError, .microphonePermissionRestricted)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 0)
    }

    func testStartSessionRequestsMicrophonePermissionBeforeRecording() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.audioRecorder.permissionState = .notDetermined
        harness.audioRecorder.requestedPermissionStates = [.authorized]

        await harness.appState.startSession()

        XCTAssertEqual(harness.audioRecorder.permissionRequestCallCount, 1)
        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.audioRecorder.startCallCount, 1)
    }

    func testStartSessionShowsCaptureUnavailableErrorWhenPrerequisitesFail() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.audioRecorder.prerequisiteError = .microphoneUnavailable("The selected microphone could not be opened.")

        await harness.appState.startSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(
            harness.appState.currentError,
            .microphoneUnavailable("The selected microphone could not be opened.")
        )
        XCTAssertEqual(harness.audioRecorder.startCallCount, 0)
    }

    func testOpenMicrophoneSettingsUsesPrivacyDeepLinkFirst() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.appState.openMicrophonePrivacySettings()

        XCTAssertEqual(harness.urlHandler.openedURLs, [BugNarratorLinks.microphonePrivacySettings])
    }

    func testOpenMicrophoneSettingsFallsBackToSecuritySettings() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.urlHandler.openResults = [false, true]

        harness.appState.openMicrophonePrivacySettings()

        XCTAssertEqual(
            harness.urlHandler.openedURLs,
            [
                BugNarratorLinks.microphonePrivacySettings,
                BugNarratorLinks.securityPrivacySettings
            ]
        )
    }

    func testOpenScreenRecordingSettingsUsesPrivacyDeepLinkFirst() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.appState.openScreenRecordingPrivacySettings()

        XCTAssertEqual(harness.urlHandler.openedURLs, [BugNarratorLinks.screenRecordingPrivacySettings])
    }

    func testOpenScreenRecordingSettingsFallsBackToSecuritySettings() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.urlHandler.openResults = [false, true]

        harness.appState.openScreenRecordingPrivacySettings()

        XCTAssertEqual(
            harness.urlHandler.openedURLs,
            [
                BugNarratorLinks.screenRecordingPrivacySettings,
                BugNarratorLinks.securityPrivacySettings
            ]
        )
    }

    func testCopyDebugInfoCopiesSafeSupportMetadataToClipboard() throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        // Pinned: this test verifies the KEYED-provider path, so it must not
        // depend on whatever the global default happens to be (#1026).
        harness.settingsStore.aiProvider = .openAI

        let session = TranscriptSession(
            id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
            createdAt: Date(),
            transcript: "A saved transcript.",
            duration: 12,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil
        )
        try harness.transcriptStore.add(session)
        harness.appState.selectedTranscriptID = session.id

        harness.appState.copyDebugInfo()

        let copied = try XCTUnwrap(harness.clipboardService.copiedStrings.last)
        XCTAssertTrue(copied.contains("SureForge Capture Version"))
        XCTAssertTrue(copied.contains("Transcription Model: whisper-1"))
        XCTAssertTrue(copied.contains("Issue Extraction Model: gpt-4.1-mini"))
        XCTAssertTrue(copied.contains("Session ID: \(session.id.uuidString)"))
        XCTAssertFalse(copied.contains(harness.settingsStore.trimmedAPIKey))
    }

    func testDeleteAllLocalDataUsesInjectedPrivacyDataManager() async {
        let localPrivacyDataManager = MockLocalPrivacyDataManager()
        let harness = AppStateHarness(localPrivacyDataManager: localPrivacyDataManager)
        defer { harness.cleanup() }

        await harness.appState.deleteAllLocalData()

        XCTAssertEqual(localPrivacyDataManager.clearCallCount, 1)
        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertEqual(
            harness.appState.status.detail,
            "Cleared any unfinished recordings, local diagnostics, and export history."
        )
    }

    func testPrivacyDataExportFailureUsesStableFallbackAndPreservesUnderlyingDiagnostics() async throws {
        let privacyDataExporter = MockPrivacyDataExporter()
        privacyDataExporter.exportResult = .failure(makeFixtureError("temporary export directory is unavailable"))
        let harness = AppStateHarness(privacyDataExporter: privacyDataExporter)
        defer { harness.cleanup() }

        await harness.appState.exportPrivacyData()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(
            harness.appState.status.detail,
            AppError.exportFailure("SureForge Capture could not create the data export.").userMessage
        )

        let event = try lastAppErrorTelemetry(in: harness)
        XCTAssertEqual(event.metadata["operation"], "privacy_export")
        XCTAssertEqual(event.metadata["error_type"], "export_failure")
        XCTAssertEqual(event.metadata["underlying_error"], "<redacted>")
    }

    func testSuccessfulSessionSavesCopiesAndDeletesTemporaryAudioFile() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "success")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "The main workflow worked.", segments: []))
        )

        await harness.appState.startSession()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertEqual(harness.appState.currentTranscript?.transcript, "The main workflow worked.")
        XCTAssertEqual(harness.transcriptStore.sessions.count, 1)
        XCTAssertEqual(harness.clipboardService.copiedStrings.last, "The main workflow worked.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordedAudio.fileURL.path))
        XCTAssertNil(harness.appState.activeRecordingSession)
    }

    func testCompletedSessionStillSavesWhenAutoSavePreferenceIsDisabled() async throws {
        let harness = AppStateHarness(autoSaveTranscript: false)
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "forced-auto-save")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Forced save transcript.", segments: []))
        )

        await harness.appState.startSession()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.transcriptStore.sessions.count, 1)
        XCTAssertEqual(harness.transcriptStore.sessions.first?.transcript, "Forced save transcript.")
        XCTAssertEqual(harness.appState.status.detail, "Session saved. Transcript copied to the clipboard.")
    }

    func testAFailedRetryOfAnUnfinishedRecordingSaysWhatWentWrong() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let sessionID = UUID()
        let directory = try harness.artifactsService.createArtifactsDirectory(for: sessionID)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410))
        buffer.frameLength = 4_410
        try AVAudioFile(
            forWriting: directory.appendingPathComponent("recording.wav"),
            settings: AudioRecorderCaptureFormat.wavPCM.recordingSettings
        ).write(from: buffer)
        try harness.artifactsService.saveDraft(
            RecordingSessionDraft(sessionID: sessionID, artifactsDirectoryURL: directory)
        )
        let recovered = try XCTUnwrap(harness.appState.recoveredRecordingDrafts.first)
        await harness.transcriptionClient.enqueue(.failure(AppError.providerQuotaExhausted))

        await harness.appState.retryRecoveredRecordingDraft(recovered)

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(
            harness.appState.status.detail,
            AppError.providerQuotaExhausted.userMessage(for: harness.settingsStore.aiProvider)
                + " The unfinished recording was kept."
        )
        XCTAssertEqual(harness.artifactsService.loadDrafts().count, 1)
    }

    /// Records microphone and system audio, then stops with the given result.
    private func stop(
        _ harness: AppStateHarness,
        with result: Result<RecordedAudio, Error>,
        audioContents: [String: String]
    ) async throws -> (draft: RecordingSessionDraft, audioURLs: [URL]) {
        harness.audioRecorder.activeRecordingFileURLs = try audioContents.sorted { $0.key < $1.key }.map {
            try harness.makeRecordedAudio(fileName: $0.key, contents: $0.value).fileURL
        }
        harness.audioRecorder.stopResults = [result]
        await harness.appState.startSession()
        let draft = try XCTUnwrap(harness.appState.activeRecordingSession)
        await harness.appState.stopSession()
        return (draft, harness.audioRecorder.activeRecordingFileURLs)
    }

    func testAFailedStopKeepsTheAudioScreenshotsAndDraftAndSaysHowToRetry() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        var windowShown = false
        harness.appState.showTranscriptWindow = { windowShown = true }

        let (draft, audioURLs) = try await stop(
            harness,
            with: .failure(AppError.recordingFailure("The mix failed.")),
            audioContents: ["mic": "audio", "system": "audio"]
        )

        XCTAssertTrue(audioURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: draft.artifactsDirectoryURL.path))
        XCTAssertEqual(harness.appState.recoveredRecordingDrafts.first?.audioFileURLs, audioURLs)
        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertTrue(harness.appState.status.detail?.hasPrefix("The recording was kept.") == true)
        XCTAssertTrue(harness.appState.status.detail?.contains("Retry") == true)
        XCTAssertTrue(harness.appState.status.detail?.contains("The mix failed.") == true)
        XCTAssertTrue(windowShown)
        XCTAssertNil(harness.appState.activeRecordingSession)
    }

    func testDeletingAnUnfinishedRecordingSaysWhetherItWorked() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        _ = try await stop(
            harness, with: .failure(AppError.recordingFailure("The mix failed.")), audioContents: ["mic": "audio"]
        )
        let recovered = try XCTUnwrap(harness.appState.recoveredRecordingDrafts.first)

        harness.artifactsService.deleteDraftError = makeFixtureError("The file is locked.")
        harness.appState.deleteRecoveredRecordingDraft(recovered)
        XCTAssertEqual(
            harness.appState.status,
            .error("The unfinished recording could not be deleted completely. The file is locked.")
        )

        harness.artifactsService.deleteDraftError = nil
        harness.appState.deleteRecoveredRecordingDraft(recovered)
        XCTAssertEqual(harness.appState.status, .success("Deleted the unfinished recording."))
        XCTAssertTrue(harness.appState.recoveredRecordingDrafts.isEmpty)
    }

    func testAnUnfinishedRecordingThatWasTranscribedMeanwhileIsNotDeleted() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let (draft, _) = try await stop(
            harness, with: .failure(AppError.recordingFailure("The mix failed.")), audioContents: ["mic": "audio"]
        )
        let recovered = try XCTUnwrap(harness.appState.recoveredRecordingDrafts.first)
        try harness.transcriptStore.add(TranscriptSession(
            id: draft.sessionID, createdAt: Date(), transcript: "Done.", duration: 1,
            model: "whisper-1", languageHint: nil, prompt: nil
        ))
        let status = harness.appState.status

        harness.appState.deleteRecoveredRecordingDraft(recovered)

        XCTAssertEqual(harness.appState.status, status)
    }

    func testDeletingIsBlockedDuringARetryEvenWhenTheStatusChanges() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let sessionID = UUID()
        let audioURL = harness.rootDirectoryURL.appendingPathComponent("retry.wav")
        try writePlayableAudio(to: audioURL)
        try harness.artifactsService.saveDraft(RecordingSessionDraft(
            sessionID: sessionID,
            artifactsDirectoryURL: try harness.artifactsService.createArtifactsDirectory(for: sessionID),
            audioFileNames: ["retry.wav"]
        ))
        let other = TranscriptSession(
            createdAt: Date(), transcript: "Other.", duration: 1, model: "whisper-1", languageHint: nil, prompt: nil
        )
        try harness.transcriptStore.add(other)
        harness.appState.selectedTranscriptID = other.id
        let recovered = try XCTUnwrap(harness.appState.recoveredRecordingDrafts.first { $0.draft.sessionID == sessionID })
        await harness.transcriptionClient.enqueue(.success(TranscriptionResult(text: "Hello.", segments: [])))
        await harness.transcriptionClient.holdTranscription()
        let retry = Task { await harness.appState.retryRecoveredRecordingDraft(recovered) }
        for _ in 0..<500 {
            if await harness.transcriptionClient.callCount > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        harness.appState.copyDisplayedTranscript()
        XCTAssertEqual(harness.appState.status.phase, .success, "Copying replaces the status.")
        await harness.appState.deleteAllLocalData()
        harness.appState.deleteRecoveredRecordingDraft(recovered)

        XCTAssertEqual(harness.localPrivacyDataManager.clearCallCount, 0)
        XCTAssertTrue(harness.appState.recoveredRecordingDrafts.contains(recovered))
        await harness.transcriptionClient.resumeTranscription()
        await retry.value
        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertFalse(harness.appState.localServerControlsDisabled, "The retry has ended.")
    }

    func testAnUnfinishedRecordingWithAnUnsavedTranscriptIsNotDeleted() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let (draft, _) = try await stop(
            harness, with: .failure(AppError.recordingFailure("The mix failed.")), audioContents: ["mic": "audio"]
        )
        let recovered = try XCTUnwrap(harness.appState.recoveredRecordingDrafts.first)
        harness.appState.currentTranscript = TranscriptSession(
            id: draft.sessionID, createdAt: Date(), transcript: "Unsaved.", duration: 1,
            model: "whisper-1", languageHint: nil, prompt: nil
        )

        harness.appState.deleteRecoveredRecordingDraft(recovered)

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertTrue(harness.appState.status.detail?.contains("not saved yet") == true)
        XCTAssertEqual(harness.appState.recoveredRecordingDrafts, [recovered])
    }

    func testDeleteAllLocalDataWaitsForAStartingRecordingAndNamesWhatIsLeft() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        harness.audioRecorder.suspendStart = true
        let start = Task { await harness.appState.startSession() }
        await waitUntil { harness.audioRecorder.startCallCount > 0 }

        await harness.appState.deleteAllLocalData()
        XCTAssertEqual(harness.localPrivacyDataManager.clearCallCount, 0)
        harness.audioRecorder.resumeStart()
        await start.value
        await harness.appState.cancelSession()

        harness.localPrivacyDataManager.undeletedItems = ["recorded audio", "diagnostics"]
        await harness.appState.deleteAllLocalData()
        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertTrue(harness.appState.status.detail?.contains("recorded audio, diagnostics") == true)
    }

    func testAnUnexpectedFailureAfterTheStopKeepsTheFinishedAudio() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let finished = try harness.makeRecordedAudio(fileName: "finished")
        await harness.transcriptionClient.enqueue(.failure(CocoaError(.fileReadUnknown)))

        _ = try await stop(harness, with: .success(finished), audioContents: [:])

        XCTAssertTrue(FileManager.default.fileExists(atPath: finished.fileURL.path))
        XCTAssertEqual(harness.appState.recoveredRecordingDrafts.first?.audioFileURLs, [finished.fileURL])
    }

    /// Makes every save of the history fail until the folder is removed again.
    private func blockHistory(_ harness: AppStateHarness) throws -> URL {
        let indexURL = harness.rootDirectoryURL.appendingPathComponent("sessions.index.json")
        try? FileManager.default.removeItem(at: indexURL)
        try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)
        return indexURL
    }

    func testAnErrorOfAnotherSessionDuringTranscriptionKeepsTheAudio() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let finished = try harness.makeRecordedAudio(fileName: "finished")
        await harness.transcriptionClient.enqueue(.failure(CocoaError(.fileReadUnknown)))
        await harness.transcriptionClient.holdTranscription()
        harness.audioRecorder.stopResults = [.success(finished)]
        await harness.appState.startSession()
        let stop = Task { await harness.appState.stopSession() }
        for _ in 0..<500 {
            if await harness.transcriptionClient.callCount > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        _ = try blockHistory(harness)
        harness.appState.currentTranscript = TranscriptSession(
            createdAt: Date(), transcript: "Earlier.", duration: 1, model: "whisper-1", languageHint: nil, prompt: nil
        )

        harness.appState.saveCurrentTranscriptToHistory()

        XCTAssertEqual(harness.appState.status.phase, .error, "The save has to fail for this test.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: finished.fileURL.path))
        await harness.transcriptionClient.resumeTranscription()
        await stop.value
        XCTAssertEqual(harness.appState.recoveredRecordingDrafts.first?.audioFileURLs, [finished.fileURL])
        XCTAssertTrue(harness.appState.status.detail?.contains("The recording was kept.") == true)
    }

    func testAudioOfALowQualityTranscriptThatCouldNotBeMovedSurvivesALaterError() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let finished = try harness.makeRecordedAudio(fileName: "low-quality")
        harness.audioRecorder.stopResults = [.success(finished)]
        await harness.transcriptionClient.enqueue(.success(TranscriptionResult(
            text: "Same same same same.", segments: [],
            qualityFindings: [TranscriptQualityFinding(kind: .repeatedText, severity: .warning, message: "Repeated.")]
        )))
        await harness.appState.startSession()
        let directory = try XCTUnwrap(harness.appState.activeRecordingSession?.artifactsDirectoryURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        await harness.appState.stopSession()
        XCTAssertEqual(harness.appState.status.phase, .success)

        _ = try blockHistory(harness)
        harness.appState.currentTranscript = TranscriptSession(
            createdAt: Date(), transcript: "Other.", duration: 1, model: "whisper-1", languageHint: nil, prompt: nil
        )
        harness.appState.saveCurrentTranscriptToHistory()

        XCTAssertEqual(harness.appState.status.phase, .error, "The save has to fail for this test.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: finished.fileURL.path))
    }

    func testRetryingAPendingSessionThatWasNeverSavedKeepsItsAudioUntilItIsSaved() async throws {
        for historyWorksAgain in [true, false] {
            let harness = AppStateHarness()
            defer { harness.cleanup() }
            harness.audioRecorder.stopResults = [.success(try harness.makeRecordedAudio(fileName: "never-saved"))]
            await harness.appState.startSession()
            harness.settingsStore.removeAPIKey()
            let indexURL = try blockHistory(harness)
            await harness.appState.stopSession()
            let pending = try XCTUnwrap(harness.appState.currentTranscript)
            let audioURL = try XCTUnwrap(pending.pendingTranscriptionAudioURL)
            XCTAssertFalse(harness.appState.currentTranscriptIsPersisted)
            XCTAssertTrue(FileManager.default.fileExists(atPath: audioURL.path))
            if historyWorksAgain { try FileManager.default.removeItem(at: indexURL) }
            harness.settingsStore.apiKey = "restored-key"
            await harness.transcriptionClient.enqueue(.success(TranscriptionResult(text: "Hello.", segments: [])))

            await harness.appState.retryPendingTranscription(for: pending.id)

            XCTAssertEqual(harness.appState.currentTranscript?.transcript, "Hello.")
            XCTAssertEqual(harness.appState.status.phase, historyWorksAgain ? .success : .error)
            XCTAssertEqual(harness.appState.currentTranscriptIsPersisted, historyWorksAgain)
            XCTAssertEqual(FileManager.default.fileExists(atPath: audioURL.path), !historyWorksAgain)
            guard !historyWorksAgain else { continue }

            try FileManager.default.removeItem(at: indexURL)
            harness.appState.saveCurrentTranscriptToHistory()
            XCTAssertEqual(harness.transcriptStore.session(with: pending.id)?.transcript, "Hello.")
        }
    }

    func testRetryingAnUnfinishedRecordingDoesNotLeaveOrReplaceAnUnsavedCopy() async throws {
        for isPending in [true, false] {
            let harness = AppStateHarness()
            defer { harness.cleanup() }
            let sessionID = UUID()
            let directory = try harness.artifactsService.createArtifactsDirectory(for: sessionID)
            try writePlayableAudio(to: directory.appendingPathComponent("recording.wav"))
            try harness.artifactsService.saveDraft(
                RecordingSessionDraft(sessionID: sessionID, artifactsDirectoryURL: directory)
            )
            harness.appState.currentTranscript = TranscriptSession(
                id: sessionID, createdAt: Date(), transcript: isPending ? "" : "Unsaved.", duration: 1,
                model: "whisper-1", languageHint: nil, prompt: nil,
                pendingTranscription: isPending
                    ? PendingTranscription(audioFileName: "recording.wav", failureReason: .missingAPIKey, preservedAt: Date())
                    : nil
            )
            await harness.transcriptionClient.enqueue(.success(TranscriptionResult(text: "Hello.", segments: [])))

            await harness.appState.retryRecoveredRecordingDraft(
                try XCTUnwrap(harness.appState.recoveredRecordingDrafts.first)
            )

            let callCount = await harness.transcriptionClient.callCount
            XCTAssertEqual(callCount, isPending ? 1 : 0)
            XCTAssertEqual(harness.appState.currentTranscript?.transcript, isPending ? "Hello." : "Unsaved.")
            XCTAssertEqual(harness.appState.currentTranscriptIsPersisted, isPending)
            XCTAssertEqual(harness.appState.status.phase, isPending ? .success : .error)
            XCTAssertEqual(
                harness.appState.status.detail?.contains("Deleting that transcript also deletes the recording."),
                !isPending
            )
            XCTAssertFalse(harness.appState.localServerControlsDisabled)
        }
    }

    private func writePlayableAudio(to url: URL) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410))
        buffer.frameLength = 4_410
        try AVAudioFile(forWriting: url, settings: AudioRecorderCaptureFormat.wavPCM.recordingSettings).write(from: buffer)
    }

    func testARetryWithoutOneTrackSaysSoInItsSuccessMessage() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let sessionID = UUID()
        let microphoneURL = harness.rootDirectoryURL.appendingPathComponent("t-recording-1.wav")
        try writePlayableAudio(to: microphoneURL)
        try harness.artifactsService.saveDraft(RecordingSessionDraft(
            sessionID: sessionID,
            artifactsDirectoryURL: try harness.artifactsService.createArtifactsDirectory(for: sessionID),
            audioFileNames: ["t-recording-1.wav", "t-system-audio-1.wav"]
        ))
        await harness.transcriptionClient.enqueue(.success(TranscriptionResult(text: "Hello.", segments: [])))

        await harness.appState.retryRecoveredRecordingDraft(try XCTUnwrap(harness.appState.recoveredRecordingDrafts.first))

        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertTrue(harness.appState.status.detail?.contains("The system audio track was empty") == true)
    }

    func testAudioKeptAfterAFailedSaveGoesWithTheTranscript() async throws {
        for saves in [true, false] {
            let harness = AppStateHarness()
            defer { harness.cleanup() }
            let audio = try harness.makeRecordedAudio(fileName: "kept")
            await harness.transcriptionClient.enqueue(.success(TranscriptionResult(text: "Hello.", segments: [])))
            let indexURL = harness.rootDirectoryURL.appendingPathComponent("sessions.index.json")
            try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)
            let (draft, _) = try await stop(harness, with: .success(audio), audioContents: [:])
            XCTAssertTrue(FileManager.default.fileExists(atPath: audio.fileURL.path))
            try FileManager.default.removeItem(at: indexURL)

            if saves {
                harness.appState.saveCurrentTranscriptToHistory()
            } else {
                harness.appState.deleteSessions(withIDs: [draft.sessionID])
            }

            XCTAssertEqual(harness.appState.status.phase, .success)
            XCTAssertFalse(FileManager.default.fileExists(atPath: audio.fileURL.path))
            let movedURL = draft.artifactsDirectoryURL.appendingPathComponent(audio.fileURL.lastPathComponent)
            XCTAssertEqual(FileManager.default.fileExists(atPath: movedURL.path), saves)
        }
    }

    func testAFailedDraftUpdateAndAFailedSaveLeaveNoUnlistedAudio() async throws {
        for saves in [true, false] {
            let harness = AppStateHarness()
            defer { harness.cleanup() }
            let source = try harness.makeRecordedAudio(fileName: "source")
            var mixed = try harness.makeRecordedAudio(fileName: "mixed")
            mixed.replacedFileURLs = [source.fileURL]
            harness.audioRecorder.activeRecordingFileURLs = [source.fileURL]
            harness.audioRecorder.stopResults = [.success(mixed)]
            await harness.transcriptionClient.enqueue(.success(TranscriptionResult(text: "Hello.", segments: [])))
            await harness.appState.startSession()
            let draft = try XCTUnwrap(harness.appState.activeRecordingSession)
            harness.artifactsService.onSaveDraft = { throw CocoaError(.fileWriteOutOfSpace) }
            let indexURL = harness.rootDirectoryURL.appendingPathComponent("sessions.index.json")
            try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)

            await harness.appState.stopSession()

            XCTAssertFalse(FileManager.default.fileExists(atPath: mixed.fileURL.path))
            XCTAssertEqual(harness.appState.recoveredRecordingDrafts.first?.audioFileURLs, [source.fileURL])
            try FileManager.default.removeItem(at: indexURL)
            if saves {
                harness.appState.saveCurrentTranscriptToHistory()
            } else {
                harness.appState.deleteSessions(withIDs: [draft.sessionID])
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: source.fileURL.path))
        }
    }

    func testSourceTracksStayWhenTheCombinedFileHoldsNoAudio() async throws {
        // The first error ends the session as unfinished, the second one would normally
        // keep the combined file for a retry.
        for error in [AppError.recordingFailure("Unreadable."), .networkTimeout] {
            for combinedFileExists in [true, false] {
                let harness = AppStateHarness()
                defer { harness.cleanup() }
                let source = try harness.makeRecordedAudio(fileName: "source")
                var mixed = try harness.makeRecordedAudio(fileName: "mixed", contents: "")
                mixed.replacedFileURLs = [source.fileURL]
                if !combinedFileExists { try FileManager.default.removeItem(at: mixed.fileURL) }
                harness.audioRecorder.activeRecordingFileURLs = [source.fileURL]
                harness.audioRecorder.stopResults = [.success(mixed)]
                await harness.transcriptionClient.enqueue(.failure(error))
                await harness.appState.startSession()
                harness.artifactsService.onSaveDraft = { throw CocoaError(.fileWriteOutOfSpace) }

                await harness.appState.stopSession()

                XCTAssertTrue(FileManager.default.fileExists(atPath: source.fileURL.path), "\(error)")
                XCTAssertEqual(harness.appState.recoveredRecordingDrafts.first?.audioFileURLs, [source.fileURL])
                XCTAssertTrue(harness.appState.status.detail?.hasPrefix("The recording was kept.") == true)
            }
        }
    }

    func testAudioThatCouldNotBeMovedToItsSessionIsDeletedWithIt() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let audio = try harness.makeRecordedAudio(fileName: "stuck")
        let sessionID = UUID()
        let folder = try harness.artifactsService.createArtifactsDirectory(for: sessionID)
        // The name is taken, so the move fails. A move never replaces a file.
        try Data("x".utf8).write(to: folder.appendingPathComponent("stuck.m4a"))
        try harness.artifactsService.saveDraft(RecordingSessionDraft(
            sessionID: sessionID, artifactsDirectoryURL: folder, audioFileNames: ["stuck.m4a"]
        ))
        harness.appState.currentTranscript = TranscriptSession(
            id: sessionID, createdAt: Date(), transcript: "Hello.", duration: 1, model: "whisper-1",
            languageHint: nil, prompt: nil, artifactsDirectoryPath: folder.path
        )
        harness.appState.saveCurrentTranscriptToHistory()
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.fileURL.path))
        XCTAssertTrue(harness.appState.recoveredRecordingDrafts.isEmpty, "A saved session is not unfinished.")

        // Audio that cannot be deleted keeps the draft that names it.
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: audio.fileURL.path)
        harness.appState.deleteSessions(withIDs: [sessionID])
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: audio.fileURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "The folder holds the draft.")
        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertTrue(harness.appState.status.detail?.contains("Some audio could not be deleted") == true)
        XCTAssertEqual(harness.appState.recoveredRecordingDrafts.map(\.draft.sessionID), [sessionID])
    }

    func testDeletingASessionSaysWhenItsFileStays() throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        let session = makeSampleTranscriptSession(index: 1)
        try harness.transcriptStore.add(session)
        let fileURL = harness.rootDirectoryURL.appendingPathComponent("Sessions/\(session.id.uuidString).json")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: fileURL.path)

        harness.appState.deleteSessions(withIDs: [session.id])
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: fileURL.path)

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertTrue(harness.appState.status.detail?.contains("its file could not be deleted") == true)
        XCTAssertNil(harness.appState.storageRecoveryMessage)
    }

    func testDroppingAnOldSessionDeletesItsAudioOutsideItsFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Evict-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let artifacts = SessionArtifactsService(rootDirectoryURL: root.appendingPathComponent("SessionAssets"))
        let recordings = root.appendingPathComponent("RecoveredRecordings")
        try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        let audioURL = recordings.appendingPathComponent("stuck.m4a")
        try Data("x".utf8).write(to: audioURL)
        let sessionID = UUID()
        let folder = try artifacts.createArtifactsDirectory(for: sessionID)
        try artifacts.saveDraft(RecordingSessionDraft(
            sessionID: sessionID, artifactsDirectoryURL: folder, audioFileNames: ["stuck.m4a"]
        ))
        let remove = AppBootstrap.makeArtifactsRemover(artifactsService: artifacts)

        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: audioURL.path)
        XCTAssertNotEqual(remove(folder), .removed)
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: audioURL.path)
        XCTAssertEqual(artifacts.loadDrafts().map(\.sessionID), [sessionID])

        XCTAssertEqual(remove(folder), .removed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func testTheStatusDoesNotSayRecordingWhileTheRecordingIsFinished() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        harness.audioRecorder.suspendStop = true
        await harness.appState.startSession()
        let stopping = Task { await harness.appState.stopSession() }
        await waitUntil { harness.audioRecorder.stopCallCount > 0 }

        XCTAssertEqual(harness.appState.status, .transcribing("Finishing the recording..."))

        harness.audioRecorder.resumeStop(with: .failure(AppError.recordingFailure("The mix failed.")))
        await stopping.value
        XCTAssertEqual(harness.appState.status.phase, .error)
    }

    func testAFailedStopThatCapturedNothingLeavesNoUnfinishedRecording() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let (draft, _) = try await stop(
            harness,
            with: .failure(AppError.recordingFailure("No audio.")),
            audioContents: ["mic": ""]
        )

        XCTAssertEqual(harness.artifactsService.removedDirectories, [draft.artifactsDirectoryURL])
        XCTAssertEqual(harness.appState.status.detail, AppError.recordingFailure("No audio.").userMessage)
    }

    func testTransientTranscriptionFailurePreservesRetryableSession() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "failure")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(.failure(AppError.networkTimeout))

        await harness.appState.startSession()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        let session = try XCTUnwrap(harness.transcriptStore.sessions.first)
        XCTAssertEqual(session.pendingTranscription?.failureReason, .networkTimeout)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(session.pendingTranscriptionAudioURL).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordedAudio.fileURL.path))
        XCTAssertNil(harness.appState.activeRecordingSession)
    }

    func testTranscriptionFailureTelemetryIncludesOperationAndUnderlyingError() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "transcription-underlying-error")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(
            .failure(makeFixtureError("provider stream closed before returning text"))
        )

        await harness.appState.startSession()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(
            harness.appState.status.detail,
            "The recording was kept. To transcribe it, open the session library and choose Retry under the unfinished recording. "
                + AppError.transcriptionFailure("provider stream closed before returning text").userMessage
        )

        let event = try lastAppErrorTelemetry(in: harness)
        XCTAssertEqual(event.metadata["operation"], "transcription")
        XCTAssertEqual(event.metadata["error_type"], "transcription_failure")
        XCTAssertEqual(event.metadata["underlying_error"], "<redacted>")
    }

    func testSuccessfulTranscriptionWithStorageFailureKeepsTranscriptAvailableForManualSave() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "storage-failure")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Transcript survived local save failure.", segments: []))
        )

        var didOpenTranscriptWindow = false
        harness.appState.showTranscriptWindow = {
            didOpenTranscriptWindow = true
        }

        await harness.appState.startSession()
        await harness.appState.captureScreenshot()

        let storageURL = harness.rootDirectoryURL.appendingPathComponent("sessions.index.json")
        try? FileManager.default.removeItem(at: storageURL)
        try FileManager.default.createDirectory(at: storageURL, withIntermediateDirectories: true)

        await harness.appState.stopSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertTrue(
            harness.appState.status.detail?.hasPrefix("Transcript ready, but Could not save local session history. The transcript is still in memory") == true
        )
        XCTAssertEqual(harness.appState.currentTranscript?.transcript, "Transcript survived local save failure.")
        XCTAssertFalse(harness.appState.currentTranscriptIsPersisted)
        XCTAssertEqual(harness.transcriptStore.sessions.count, 0)
        XCTAssertEqual(harness.clipboardService.copiedStrings.last, "Transcript survived local save failure.")
        XCTAssertTrue(didOpenTranscriptWindow)
        XCTAssertNil(harness.appState.activeRecordingSession)
        XCTAssertTrue(FileManager.default.fileExists(atPath: recordedAudio.fileURL.path))
        XCTAssertEqual(harness.appState.recoveredRecordingDrafts.first?.audioFileURLs, [recordedAudio.fileURL])
        XCTAssertTrue(harness.appState.status.detail?.contains("choose Retry under the unfinished recording") == true)

        let screenshotPath = try XCTUnwrap(harness.appState.currentTranscript?.screenshots.first?.filePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: screenshotPath))
        XCTAssertTrue(harness.artifactsService.removedDirectories.isEmpty)
    }

    func testStopSessionIgnoresDuplicateStopsWhileStopping() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "duplicate-stop")
        harness.audioRecorder.suspendStop = true
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Finished once.", segments: []))
        )

        await harness.appState.startSession()

        let firstStop = Task { @MainActor in
            await harness.appState.stopSession()
        }

        await waitUntil {
            harness.audioRecorder.stopCallCount == 1
        }

        let secondStop = Task { @MainActor in
            await harness.appState.stopSession()
        }

        await Task.yield()

        XCTAssertEqual(harness.audioRecorder.stopCallCount, 1)
        XCTAssertEqual(harness.appState.status.phase, .transcribing)

        harness.audioRecorder.resumeStop(with: .success(recordedAudio))

        await firstStop.value
        await secondStop.value

        let transcriptionCallCount = await harness.transcriptionClient.callCount
        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertEqual(transcriptionCallCount, 1)
    }

    func testCancelSessionResetsToIdleStopsTimerAndRemovesArtifacts() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        await harness.appState.startSession()
        // The recording timer ticks once a second, so the test waits for the
        // tick rather than sleeping for a fixed span: a loaded runner can take
        // longer than a fixed sleep to reach it, and a fixed wait is longer
        // than the test needs when the tick arrives on time. The repository's
        // own wait helper is used, so the deadline is monotonic.
        await waitUntil(timeoutNanoseconds: 10_000_000_000) {
            harness.appState.elapsedDuration >= 1
        }

        XCTAssertGreaterThanOrEqual(harness.appState.elapsedDuration, 1)

        await harness.appState.cancelSession()

        XCTAssertEqual(harness.appState.status.phase, .idle)
        XCTAssertEqual(harness.appState.elapsedDuration, 0)
        XCTAssertEqual(harness.audioRecorder.cancelPreserveArguments, [false])
        XCTAssertEqual(harness.artifactsService.removedDirectories.count, 1)
        XCTAssertNil(harness.appState.activeRecordingSession)
    }

    func testDebugModePreservesTemporaryAudioFileAfterSuccessfulStop() async throws {
        let harness = AppStateHarness(debugMode: true)
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "debug-success")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Keep this file.", segments: []))
        )

        await harness.appState.startSession()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertTrue(FileManager.default.fileExists(atPath: recordedAudio.fileURL.path))
    }

    func testStopSessionWithoutAPIKeyAfterRecordingPreservesRetryableSession() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        // Pinned: this test verifies the KEYED-provider path, so it must not
        // depend on whatever the global default happens to be (#1026).
        harness.settingsStore.aiProvider = .openAI

        let recordedAudio = try harness.makeRecordedAudio(fileName: "missing-key-on-stop")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]

        await harness.appState.startSession()
        harness.settingsStore.removeAPIKey()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(
            harness.appState.status.detail,
            "Recording saved locally. Add your OpenAI API key in Settings, then retry transcription from this session."
        )
        XCTAssertFalse(FileManager.default.fileExists(atPath: recordedAudio.fileURL.path))
        XCTAssertEqual(harness.transcriptStore.sessions.count, 1)

        let session = try XCTUnwrap(harness.transcriptStore.sessions.first)
        XCTAssertTrue(session.requiresTranscriptionRetry)
        XCTAssertEqual(session.pendingTranscription?.failureReason, .missingAPIKey)
        XCTAssertEqual(session.screenshotCount, 0)
        XCTAssertEqual(session.markerCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(session.pendingTranscriptionAudioURL).path))
    }

    func testStopSessionWithParakeetSetupIssuePreservesRetryableSessionWithProviderMessage() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "parakeet-setup-on-stop")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        harness.settingsStore.aiProvider = .parakeetLocal
        harness.settingsStore.autoExtractIssues = false

        await harness.appState.startSession()
        harness.settingsStore.autoExtractIssues = true
        await harness.appState.stopSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(
            harness.appState.status.detail,
            "Recording saved locally. Finish the Local (Parakeet) setup in Settings, then retry transcription from this session."
        )
        XCTAssertTrue(harness.appState.needsAPIKeySetup)
        XCTAssertEqual(harness.transcriptStore.sessions.first?.pendingTranscription?.failureReason, .providerSetup)
    }

    /// The provider's reason must survive the saving of the recording, on the
    /// first failure and on a retry; only the kind of failure is saved (#1504).
    func testARefusedTranscriptionKeepsTheReasonOnTheLiveSurfacesAndOpensSettings() async throws {
        let harness = AppStateHarness(apiKey: "fixture-openai-key")
        defer { harness.cleanup() }

        var settingsWindowCount = 0
        harness.appState.showSettingsWindow = {
            settingsWindowCount += 1
        }
        let refusal = AppError.providerRefusedRequest("Unsupported country, region, or territory.")
        let recordedAudio = try harness.makeRecordedAudio(fileName: "refused-on-stop")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        harness.settingsStore.aiProvider = .openAI
        await harness.transcriptionClient.enqueue(.failure(refusal))
        await harness.transcriptionClient.enqueue(.failure(refusal))

        await harness.appState.startSession()
        await harness.appState.stopSession()

        func assertTheRefusalIsShown(_ moment: String) {
            XCTAssertEqual(harness.appState.currentError, refusal, moment)
            let message = harness.appState.userFacingStatusMessage ?? ""
            XCTAssertTrue(message.contains("Unsupported country, region, or territory."), "\(moment): \(message)")
            XCTAssertTrue(message.contains("Recording saved locally."), "\(moment): \(message)")
            XCTAssertFalse(message.contains("is ready"), "\(moment): \(message)")
            XCTAssertEqual(harness.appState.providerFailureSettingsPane, .aiEngines, moment)
            XCTAssertEqual(harness.appState.statusBadgeTitle, "OpenAI Request Refused", moment)
            XCTAssertTrue(harness.appState.errorHeadline.hasPrefix("OpenAI refused the request."), moment)
            XCTAssertFalse(harness.appState.pendingRecordingIsReadyToRetry, moment)
        }

        assertTheRefusalIsShown("After the stop")
        XCTAssertEqual(settingsWindowCount, 1)
        let session = try XCTUnwrap(harness.transcriptStore.sessions.first)
        XCTAssertEqual(session.pendingTranscription?.failureReason, .providerSetup)

        await harness.appState.retryPendingTranscription(for: session.id)

        assertTheRefusalIsShown("After the retry")
        XCTAssertEqual(settingsWindowCount, 2)
    }

    /// An account without credits is not ready to retry, and Settings cannot
    /// fix it (#1504).
    func testASpentAccountIsNotCalledReadyToRetry() async throws {
        let harness = AppStateHarness(apiKey: "fixture-openai-key")
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "spent-account")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        harness.settingsStore.aiProvider = .openAI
        await harness.transcriptionClient.enqueue(.failure(AppError.providerQuotaExhausted))

        await harness.appState.startSession()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.transcriptStore.sessions.first?.pendingTranscription?.failureReason, .providerQuotaExhausted)
        XCTAssertEqual(harness.appState.statusBadgeTitle, "Account Out of Credits")
        XCTAssertFalse(harness.appState.pendingRecordingIsReadyToRetry)
        XCTAssertFalse(harness.appState.userFacingStatusMessage?.contains("is ready") ?? true)
        XCTAssertNil(harness.appState.providerFailureSettingsPane)

        // An unrelated failure keeps its own badge; a lost connection may be
        // retried.
        harness.appState.presentationState.setStatus(.error("Not saved."), error: .storageFailure("Disk full"))
        XCTAssertEqual(harness.appState.statusBadgeTitle, "Local Save Failed")
        XCTAssertEqual(harness.appState.userFacingStatusMessage, "Not saved.")
        XCTAssertFalse(harness.appState.errorHeadline.contains("Ready to retry"))
        harness.appState.presentationState.setStatus(.error("No connection."), error: .networkFailure)
        XCTAssertEqual(harness.appState.statusBadgeTitle, "Ready to Retry")
        XCTAssertTrue(harness.appState.userFacingStatusMessage?.contains("is ready; retry") == true)
    }

    func testStopSessionWithParakeetUsesLocalProviderRequest() async throws {
        let harness = AppStateHarness(apiKey: "fixture-openai-key")
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "parakeet-stop-session")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        harness.settingsStore.openAIBaseURL = "https://api.openai.com"
        harness.settingsStore.aiProvider = .parakeetLocal
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Local transcript", segments: []))
        )

        await harness.appState.startSession()
        await harness.appState.stopSession()

        let requestedAPIKeys = await harness.transcriptionClient.requestedAPIKeys
        let requestedModels = await harness.transcriptionClient.requestedModels
        let requestedBaseURLs = await harness.transcriptionClient.requestedBaseURLs
        // The local server checks a bearer token on every route except the
        // health check's proof challenge, so the credential the app presents
        // is that token rather than an empty string (#1270).
        XCTAssertEqual(
            requestedAPIKeys,
            [LocalServerTokenStore.storedToken(installDirectory: harness.localServerInstallDirectory) ?? ""]
        )
        XCTAssertEqual(requestedModels, ["parakeet-tdt-0.6b-v3"])
        XCTAssertEqual(requestedBaseURLs.map(\.absoluteString), ["http://127.0.0.1:8422"])
        XCTAssertEqual(harness.transcriptStore.sessions.first?.transcript, "Local transcript")
    }

    func testStopSessionWithRejectedAPIKeyPreservesRetryableSession() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        // Pinned: this test verifies the KEYED-provider path, so it must not
        // depend on whatever the global default happens to be (#1026).
        harness.settingsStore.aiProvider = .openAI

        let recordedAudio = try harness.makeRecordedAudio(fileName: "invalid-key-on-stop")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(.failure(AppError.invalidAPIKey))

        await harness.appState.startSession()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(
            harness.appState.status.detail,
            "Recording saved locally. Replace the rejected OpenAI API key in Settings, then retry transcription from this session."
        )

        let session = try XCTUnwrap(harness.transcriptStore.sessions.first)
        XCTAssertEqual(session.pendingTranscription?.failureReason, .invalidAPIKey)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(session.pendingTranscriptionAudioURL).path))
    }

    func testRetryPendingTranscriptionCompletesPreservedSession() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "retry-pending-session")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]

        await harness.appState.startSession()
        harness.settingsStore.removeAPIKey()
        await harness.appState.stopSession()

        let preservedSession = try XCTUnwrap(harness.transcriptStore.sessions.first)
        XCTAssertTrue(preservedSession.requiresTranscriptionRetry)

        harness.settingsStore.apiKey = "restored-key"
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Recovered transcript", segments: []))
        )

        await harness.appState.retryPendingTranscription(for: preservedSession.id)

        let completedSession = try XCTUnwrap(harness.transcriptStore.session(with: preservedSession.id))
        XCTAssertFalse(completedSession.requiresTranscriptionRetry)
        XCTAssertEqual(completedSession.transcript, "Recovered transcript")
        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(preservedSession.pendingTranscriptionAudioURL).path))
    }

    func testPendingTranscriptionStatusRefreshesWhenProviderSettingsChange() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI
        harness.audioRecorder.stopResults = [.success(try harness.makeRecordedAudio(fileName: "retry-status-refresh"))]

        await harness.appState.startSession()
        harness.settingsStore.removeAPIKey()
        await harness.appState.stopSession()

        let pendingSession = try XCTUnwrap(harness.transcriptStore.latestPendingTranscriptionSession)
        XCTAssertTrue(harness.appState.needsAPIKeySetup)
        XCTAssertTrue(harness.appState.userFacingStatusMessage?.contains("API key") == true)

        harness.settingsStore.apiKey = "restored-key"

        XCTAssertFalse(harness.appState.needsAPIKeySetup)
        XCTAssertTrue(harness.appState.userFacingStatusMessage?.contains("ready; retry transcription") == true)
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Recovered transcript", segments: []))
        )
        await harness.appState.retryPendingTranscription(for: pendingSession.id)
        XCTAssertFalse(try XCTUnwrap(harness.transcriptStore.session(with: pendingSession.id)).requiresTranscriptionRetry)
    }

    func testRetryPendingTranscriptionHonorsAutoIssueExtraction() async throws {
        let harness = AppStateHarness(autoExtractIssues: true)
        defer { harness.cleanup() }

        // Pinned: this test verifies the KEYED-provider path, so it must not
        // depend on whatever the global default happens to be (#1026).
        harness.settingsStore.aiProvider = .openAI

        let recordedAudio = try harness.makeRecordedAudio(fileName: "retry-pending-session-auto-extract")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]

        await harness.appState.startSession()
        harness.settingsStore.removeAPIKey()
        await harness.appState.stopSession()

        let preservedSession = try XCTUnwrap(harness.transcriptStore.sessions.first)
        harness.settingsStore.apiKey = "restored-key"
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Recovered transcript", segments: []))
        )
        await harness.issueExtractionService.setResult(
            IssueExtractionResult(summary: "Recovered summary", issues: [])
        )

        await harness.appState.retryPendingTranscription(for: preservedSession.id)

        let completedSession = try XCTUnwrap(harness.transcriptStore.session(with: preservedSession.id))
        XCTAssertEqual(completedSession.issueExtraction?.summary, "Recovered summary")
        XCTAssertEqual(harness.appState.status.detail, "Session saved. Transcript and extracted issues are ready.")
    }

    func testCredentialTokenFieldMasksAtRestAndDisablesPasswordAutofillTraits() {
        let field = CredentialTokenTextField()

        field.configureCredentialInput()

        XCTAssertFalse(field.cell is NSSecureTextFieldCell)
        XCTAssertFalse(field.isAutomaticTextCompletionEnabled)
        if #available(macOS 11.0, *) {
            XCTAssertNil(field.contentType)
        }
        XCTAssertEqual(CredentialTokenField.maskedDisplayValue(for: "github_pat_fixture_1234"), "••••••••1234")
        XCTAssertEqual(CredentialTokenField.maskedDisplayValue(for: ""), "")
    }

    func testAboutChangelogAndSupportActionsTriggerWindowCallbacks() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        var didOpenAbout = false
        var didOpenChangelog = false
        var didOpenSupport = false
        harness.appState.showAboutWindow = {
            didOpenAbout = true
        }
        harness.appState.showChangelogWindow = {
            didOpenChangelog = true
        }
        harness.appState.showSupportWindow = {
            didOpenSupport = true
        }

        harness.appState.openAbout()
        harness.appState.openChangelog()
        harness.appState.openSupportDevelopment()

        XCTAssertTrue(didOpenAbout)
        XCTAssertTrue(didOpenChangelog)
        XCTAssertTrue(didOpenSupport)
    }

    func testProjectInfoActionsOpenExpectedURLs() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.appState.openGitHubRepository()
        harness.appState.openDocumentation()
        harness.appState.openIssueReporter()

        // checkForUpdates() is deliberately absent here. Since #961 it queries
        // the releases feed before deciding what to open, so asserting a URL
        // synchronously would either assert removed behavior or make this a
        // network test. Its behavior is covered against a stubbed feed in
        // ReleaseUpdateCheckTests, including the fallback that keeps the
        // button from dead-ending.
        XCTAssertEqual(
            harness.urlHandler.openedURLs,
            [
                BugNarratorLinks.repository,
                BugNarratorLinks.documentation,
                BugNarratorLinks.issues
            ]
        )
    }

    func testSupportDonationActionOpensExpectedURL() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.appState.openSupportDonationPage()

        XCTAssertEqual(
            harness.urlHandler.openedURLs,
            [BugNarratorLinks.supportDevelopment]
        )
    }

    func testProjectInfoActionFailureShowsHelpfulError() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.urlHandler.shouldSucceed = false

        harness.appState.openDocumentation()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(harness.appState.status.detail, "SureForge Capture could not open the documentation.")
    }

    func testProjectInfoActionFailureDuringRecordingPreservesRecordingState() async {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        harness.urlHandler.shouldSucceed = false
        await harness.appState.startSession()

        harness.appState.openDocumentation()

        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(
            harness.appState.status.detail,
            "SureForge Capture could not open the documentation. Recording is still active."
        )
    }

    func testOpenScreenshotMissingFileShowsHelpfulError() {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let missingScreenshot = SessionScreenshot(
            elapsedTime: 12,
            filePath: harness.rootDirectoryURL.appendingPathComponent("missing.png").path
        )

        harness.appState.openScreenshot(missingScreenshot)

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(
            harness.appState.status.detail,
            "The selected screenshot file is no longer available on this Mac."
        )
    }

    func testDeleteDisplayedTranscriptRemovesStoredSessionAndSelectsNextSession() throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let artifactsDirectoryURL = harness.rootDirectoryURL.appendingPathComponent("stored-session-artifacts", isDirectory: true)
        try FileManager.default.createDirectory(at: artifactsDirectoryURL, withIntermediateDirectories: true)

        let screenshotURL = artifactsDirectoryURL.appendingPathComponent("capture.png")
        try Data("screenshot".utf8).write(to: screenshotURL)

        let olderSession = TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 10),
            transcript: "Older session transcript",
            duration: 12,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            screenshots: [
                SessionScreenshot(elapsedTime: 2, filePath: screenshotURL.path)
            ],
            artifactsDirectoryPath: artifactsDirectoryURL.path
        )
        let newerSession = TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 20),
            transcript: "Newer session transcript",
            duration: 18,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil
        )

        try harness.transcriptStore.add(olderSession)
        try harness.transcriptStore.add(newerSession)
        harness.appState.selectedTranscriptID = olderSession.id

        harness.appState.deleteDisplayedTranscript()

        XCTAssertEqual(harness.transcriptStore.sessions.map(\.id), [newerSession.id])
        XCTAssertEqual(harness.appState.selectedTranscriptID, newerSession.id)
        XCTAssertEqual(harness.artifactsService.removedDirectories, [artifactsDirectoryURL])
        XCTAssertEqual(harness.appState.status.phase, .success)
    }

    func testCaptureScreenshotStoresMetadataAndCreatesAutoMarker() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        await harness.appState.startSession()
        harness.audioRecorder.currentDuration = 12

        await harness.appState.captureScreenshot()

        let recordingSession = try XCTUnwrap(harness.appState.activeRecordingSession)
        let screenshot = try XCTUnwrap(recordingSession.screenshots.first)
        let autoMarker = try XCTUnwrap(recordingSession.markers.last)

        XCTAssertEqual(recordingSession.screenshots.count, 1)
        XCTAssertEqual(recordingSession.markers.count, 1)
        XCTAssertEqual(screenshot.elapsedTime, 12)
        XCTAssertEqual(screenshot.associatedMarkerID, autoMarker.id)
        XCTAssertEqual(autoMarker.title, "Screenshot 1")
        XCTAssertNil(autoMarker.note)
        XCTAssertEqual(autoMarker.screenshotID, screenshot.id)
        XCTAssertTrue(FileManager.default.fileExists(atPath: screenshot.filePath))
        XCTAssertEqual(harness.screenshotSelectionService.selectRegionCallCount, 1)
        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.appState.status.detail, "Captured Screenshot 1.")
        XCTAssertEqual(harness.appState.transientToast?.message, "Screenshot captured")
    }

    func testCaptureScreenshotCancellationKeepsRecordingWithoutCreatingMarkerOrScreenshot() async {
        let selectionService = MockScreenshotSelectionService()
        selectionService.nextResult = .cancelled
        let harness = AppStateHarness(screenshotSelectionService: selectionService)
        defer { harness.cleanup() }

        await harness.appState.startSession()
        await harness.appState.captureScreenshot()

        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.appState.status.detail, "Recording in progress.")
        XCTAssertNil(harness.appState.currentError)
        XCTAssertEqual(harness.appState.activeRecordingSession?.screenshots.count, 0)
        XCTAssertEqual(harness.appState.activeRecordingSession?.markers.count, 0)
        XCTAssertEqual(harness.appState.transientToast?.message, "Screenshot canceled")
    }

    func testCancelSessionCancelsPendingScreenshotSelectionAndClearsBusyState() async {
        let selectionStarted = expectation(description: "screenshot selection started")
        let selectionService = MockScreenshotSelectionService()
        selectionService.suspendUntilCancelled = true
        selectionService.onSelectRegionStart = {
            selectionStarted.fulfill()
        }
        let harness = AppStateHarness(screenshotSelectionService: selectionService)
        defer { harness.cleanup() }

        await harness.appState.startSession()

        async let capture: Void = harness.appState.captureScreenshot()
        await fulfillment(of: [selectionStarted], timeout: 1.0)

        XCTAssertTrue(harness.appState.isScreenshotCaptureInProgress)

        await harness.appState.cancelSession()
        _ = await capture

        XCTAssertEqual(selectionService.cancelActiveSelectionCallCount, 1)
        XCTAssertFalse(harness.appState.isScreenshotCaptureInProgress)
        XCTAssertEqual(harness.appState.status.phase, .idle)
        XCTAssertNil(harness.appState.activeRecordingSession)
    }

    func testStopSessionCancelsPendingScreenshotSelectionAndClearsBusyState() async throws {
        let selectionStarted = expectation(description: "screenshot selection started")
        let selectionService = MockScreenshotSelectionService()
        selectionService.suspendUntilCancelled = true
        selectionService.onSelectRegionStart = {
            selectionStarted.fulfill()
        }
        let harness = AppStateHarness(screenshotSelectionService: selectionService)
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "stopped-with-pending-screenshot")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Stopped while screenshot selection was open.", segments: []))
        )

        await harness.appState.startSession()

        async let capture: Void = harness.appState.captureScreenshot()
        await fulfillment(of: [selectionStarted], timeout: 1.0)

        XCTAssertTrue(harness.appState.isScreenshotCaptureInProgress)

        await harness.appState.stopSession()
        _ = await capture

        XCTAssertEqual(selectionService.cancelActiveSelectionCallCount, 1)
        XCTAssertFalse(harness.appState.isScreenshotCaptureInProgress)
        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertNil(harness.appState.activeRecordingSession)
    }

    func testCaptureScreenshotFailureKeepsRecordingAndShowsMessage() async throws {
        let harness = AppStateHarness(
            screenshotCaptureService: MockScreenshotCaptureService(
                error: AppError.screenshotCaptureFailure("The screenshot file could not be written to disk.")
            )
        )
        defer { harness.cleanup() }

        await harness.appState.startSession()
        await harness.appState.captureScreenshot()

        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(
            harness.appState.status.detail,
            AppError.screenshotCaptureFailure("The screenshot file could not be written to disk.").userMessage
        )
        XCTAssertEqual(
            harness.appState.currentError,
            AppError.screenshotCaptureFailure("The screenshot file could not be written to disk.")
        )
        XCTAssertEqual(harness.appState.activeRecordingSession?.screenshots.count, 0)
        XCTAssertEqual(harness.appState.activeRecordingSession?.markers.count, 0)

        let event = try lastAppErrorTelemetry(in: harness)
        XCTAssertEqual(event.metadata["operation"], "screenshot_capture")
        XCTAssertEqual(event.metadata["error_type"], "screenshot_capture_failure")
        XCTAssertNil(event.metadata["underlying_error"])
    }

    func testCaptureScreenshotWithDeniedScreenRecordingKeepsRecordingAndShowsRecoveryContext() async {
        var didAttemptCapture = false
        let screenshotService = MockScreenshotCaptureService(onCaptureStart: {
            didAttemptCapture = true
        })
        let harness = AppStateHarness(screenshotCaptureService: screenshotService)
        defer { harness.cleanup() }

        harness.screenCapturePermissionAccess.permissionState = .denied
        await harness.appState.startSession()
        await harness.appState.captureScreenshot()

        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.appState.status.detail, AppError.screenRecordingPermissionDenied.userMessage)
        XCTAssertEqual(harness.appState.currentError, .screenRecordingPermissionDenied)
        XCTAssertEqual(harness.appState.activeRecordingSession?.screenshots.count, 0)
        XCTAssertEqual(harness.appState.activeRecordingSession?.markers.count, 0)
        XCTAssertFalse(didAttemptCapture)
    }

    func testRapidRepeatedScreenshotRequestsOnlyPersistOneCaptureAtATime() async throws {
        let firstCaptureStarted = expectation(description: "first screenshot capture started")
        let screenshotService = MockScreenshotCaptureService(delayNanoseconds: 200_000_000)
        screenshotService.onCaptureStart = {
            firstCaptureStarted.fulfill()
        }

        let harness = AppStateHarness(screenshotCaptureService: screenshotService)
        defer { harness.cleanup() }

        await harness.appState.startSession()

        async let firstCapture: Void = harness.appState.captureScreenshot()
        await fulfillment(of: [firstCaptureStarted], timeout: 1.0)
        async let secondCapture: Void = harness.appState.captureScreenshot()
        _ = await (firstCapture, secondCapture)

        let recordingSession = try XCTUnwrap(harness.appState.activeRecordingSession)
        XCTAssertEqual(recordingSession.screenshots.count, 1)
        XCTAssertEqual(recordingSession.markers.count, 1)
        XCTAssertEqual(harness.appState.status.phase, .recording)
        XCTAssertEqual(harness.appState.status.detail, "Captured Screenshot 1.")
        XCTAssertNil(harness.appState.currentError)
    }

    func testAutomaticIssueExtractionPersistsDraftIssuesAfterTranscription() async throws {
        let harness = AppStateHarness(autoExtractIssues: true)
        defer { harness.cleanup() }

        // Pinned: this test verifies the KEYED-provider path, so it must not
        // depend on whatever the global default happens to be (#1026).
        harness.settingsStore.aiProvider = .openAI

        let recordedAudio = try harness.makeRecordedAudio(fileName: "auto-extract")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "The submit button clips on small windows.", segments: []))
        )
        await harness.issueExtractionService.setResult(
            IssueExtractionResult(
                summary: "One likely UX issue.",
                issues: [
                    ExtractedIssue(
                        title: "Submit button clips",
                        category: .uxIssue,
                    summary: "The submit button clips in smaller windows.",
                    evidenceExcerpt: "The submit button clips on small windows.",
                    timestamp: 4,
                        requiresReview: true
                    )
                ]
            )
        )

        await harness.appState.startSession()
        await harness.appState.stopSession()

        let session = try XCTUnwrap(harness.appState.currentTranscript)
        XCTAssertEqual(session.issueExtraction?.issues.count, 1)
        XCTAssertEqual(session.issueExtraction?.issues.first?.title, "Submit button clips")
        XCTAssertEqual(harness.appState.status.phase, .success)
    }

    /// What the session shows after the app is closed and opened again.
    private func reopenedSession(_ harness: AppStateHarness, id: UUID) throws -> TranscriptSession {
        let store = TranscriptStore(storageURL: harness.rootDirectoryURL.appendingPathComponent("sessions.json"))
        return try XCTUnwrap(store.session(with: id))
    }

    func testAFailedIssueExtractionStaysWithTheSessionUntilARetrySucceeds() async throws {
        let harness = AppStateHarness(autoExtractIssues: true)
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI
        harness.audioRecorder.stopResults = [.success(try harness.makeRecordedAudio(fileName: "failed-extraction"))]
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "The submit button clips.", segments: []))
        )
        await harness.issueExtractionService.setError(AppError.openAIRequestRejected("private-detail"))

        await harness.appState.startSession()
        await harness.appState.stopSession()

        let sessionID = try XCTUnwrap(harness.appState.currentTranscript?.id)
        let failed = try reopenedSession(harness, id: sessionID)
        XCTAssertEqual(failed.transcript, "The submit button clips.")
        XCTAssertFalse(failed.requiresTranscriptionRetry)
        XCTAssertEqual(
            failed.issueExtractionFailure?.statusMessage,
            "The transcript is ready, but issue extraction failed. You can retry it."
        )
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(failed), as: UTF8.self).contains("private-detail"))
        XCTAssertEqual(harness.appState.displayedTranscript?.issueExtractionFailure, failed.issueExtractionFailure)
        XCTAssertFalse(harness.appState.isUnsaved(sessionID))

        await harness.issueExtractionService.setError(AppError.rateLimited(retryAfter: nil))
        await harness.appState.extractIssuesForDisplayedTranscript()
        XCTAssertEqual(try reopenedSession(harness, id: sessionID).issueExtractionFailure?.reason, .rateLimited)

        await harness.issueExtractionService.setResult(IssueExtractionResult(summary: "One issue.", issues: []))
        await harness.appState.extractIssuesForDisplayedTranscript()

        let retried = try reopenedSession(harness, id: sessionID)
        XCTAssertNil(retried.issueExtractionFailure)
        XCTAssertEqual(retried.issueExtraction?.summary, "One issue.")
        XCTAssertNil(harness.appState.displayedTranscript?.issueExtractionFailure)

        await harness.issueExtractionService.setError(AppError.networkFailure)
        await harness.appState.extractIssuesForDisplayedTranscript()
        let kept = try reopenedSession(harness, id: sessionID)
        XCTAssertEqual(kept.issueExtraction?.summary, "One issue.", "Earlier issues are still valid.")
        XCTAssertNil(kept.issueExtractionFailure)
    }

    func testIssuesThatCouldNotBeSavedAreNotReplacedByAFailure() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "The submit button clips.",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil
        )
        try harness.transcriptStore.add(session)
        harness.appState.selectedTranscriptID = session.id
        await harness.issueExtractionService.setResult(IssueExtractionResult(summary: "One issue.", issues: []))

        // The session file can be written, the index cannot.
        let indexURL = harness.rootDirectoryURL.appendingPathComponent("sessions.index.json")
        let index = try Data(contentsOf: indexURL)
        _ = try blockHistory(harness)
        await harness.appState.extractIssuesForDisplayedTranscript(expecting: session.id)
        try FileManager.default.removeItem(at: indexURL)
        try index.write(to: indexURL)

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(harness.appState.displayedTranscript?.issueExtraction?.summary, "One issue.")
        XCTAssertNil(harness.appState.displayedTranscript?.issueExtractionFailure)
        let reopened = try reopenedSession(harness, id: session.id)
        XCTAssertEqual(reopened.issueExtraction?.summary, "One issue.")
        XCTAssertNil(reopened.issueExtractionFailure)
    }

    func testExtractionIsNotSentWhenAnotherSessionWasOpenedMeanwhile() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Another session.",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil
        )
        try harness.transcriptStore.add(session)
        harness.appState.selectedTranscriptID = session.id
        await harness.issueExtractionService.setResult(IssueExtractionResult(summary: "Unwanted.", issues: []))

        await harness.appState.extractIssuesForDisplayedTranscript(expecting: UUID())
        XCTAssertNil(harness.appState.displayedTranscript?.issueExtraction)

        await harness.appState.extractIssuesForDisplayedTranscript(expecting: session.id)
        XCTAssertEqual(harness.appState.displayedTranscript?.issueExtraction?.summary, "Unwanted.")
    }

    func testAFailedTranscriptionStillShowsItsKeptAudioAfterReopeningUntilARetrySucceeds() async throws {
        let harness = AppStateHarness(autoExtractIssues: true)
        defer { harness.cleanup() }
        harness.settingsStore.aiProvider = .openAI
        harness.audioRecorder.stopResults = [.success(try harness.makeRecordedAudio(fileName: "failed-transcription"))]
        await harness.transcriptionClient.enqueue(.failure(AppError.networkFailure))

        await harness.appState.startSession()
        await harness.appState.stopSession()

        let sessionID = try XCTUnwrap(harness.transcriptStore.sessions.first?.id)
        let failed = try reopenedSession(harness, id: sessionID)
        XCTAssertTrue(failed.requiresTranscriptionRetry)
        XCTAssertTrue(failed.transcriptionRetryMessage(for: .openAI)?.hasPrefix("Recording saved locally.") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(failed.pendingTranscriptionAudioURL).path))
        XCTAssertNil(failed.issueExtractionFailure)

        await harness.transcriptionClient.enqueue(.success(TranscriptionResult(text: "Recovered.", segments: [])))
        await harness.issueExtractionService.setError(AppError.networkTimeout)
        await harness.appState.retryPendingTranscription(for: sessionID)

        let retried = try reopenedSession(harness, id: sessionID)
        XCTAssertFalse(retried.requiresTranscriptionRetry)
        XCTAssertEqual(retried.transcript, "Recovered.")
        XCTAssertEqual(retried.issueExtractionFailure?.reason, .connection)
    }

    func testExtractIssuesWithoutAPIKeyFailsAndOpensSettings() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        // Pinned: this test verifies the KEYED-provider path, so it must not
        // depend on whatever the global default happens to be (#1026).
        harness.settingsStore.aiProvider = .openAI

        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil
        )
        try harness.transcriptStore.add(session)
        harness.appState.selectedTranscriptID = session.id
        harness.settingsStore.removeAPIKey()

        var didOpenSettings = false
        harness.appState.showSettingsWindow = {
            didOpenSettings = true
        }

        await harness.appState.extractIssuesForDisplayedTranscript()

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertEqual(harness.appState.status.detail, AppError.missingAPIKey.userMessage)
        XCTAssertTrue(didOpenSettings)
    }

    func testPersistUpdatedSessionFailureKeepsEditedIssueVisibleAsUnsavedOverlay() throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let originalIssue = ExtractedIssue(
            title: "Original title",
            category: .bug,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: 5,
            requiresReview: true,
            isSelectedForExport: true
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [originalIssue])
        )
        try harness.transcriptStore.add(session)
        harness.appState.selectedTranscriptID = session.id

        let storageURL = harness.rootDirectoryURL.appendingPathComponent("sessions.index.json")
        try FileManager.default.removeItem(at: storageURL)
        try FileManager.default.createDirectory(at: storageURL, withIntermediateDirectories: true)

        var updatedIssue = originalIssue
        updatedIssue.title = "Updated visible title"

        harness.appState.updateExtractedIssue(updatedIssue, in: session.id)

        XCTAssertEqual(harness.appState.status.phase, .error)
        XCTAssertTrue(
            harness.appState.status.detail?.hasPrefix("Could not save local session history. The transcript is still in memory") == true
        )
        XCTAssertEqual(
            harness.appState.currentTranscript?.issueExtraction?.issues.first?.title,
            "Updated visible title"
        )
        XCTAssertEqual(
            harness.appState.displayedTranscript?.issueExtraction?.issues.first?.title,
            "Updated visible title"
        )
        XCTAssertFalse(harness.appState.currentTranscriptIsPersisted)
        XCTAssertEqual(
            harness.transcriptStore.session(with: session.id)?.issueExtraction?.issues.first?.title,
            "Original title"
        )
    }

    func testConsecutiveSessionsWorkBackToBackWithoutRestart() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let firstAudio = try harness.makeRecordedAudio(fileName: "first")
        let secondAudio = try harness.makeRecordedAudio(fileName: "second")
        harness.audioRecorder.stopResults = [.success(firstAudio), .success(secondAudio)]
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "First transcript", segments: []))
        )
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Second transcript", segments: []))
        )

        await harness.appState.startSession()
        await harness.appState.stopSession()
        await harness.appState.startSession()
        await harness.appState.stopSession()

        XCTAssertEqual(harness.audioRecorder.startCallCount, 2)
        XCTAssertEqual(harness.audioRecorder.stopCallCount, 2)
        XCTAssertEqual(harness.transcriptStore.sessions.count, 2)
        XCTAssertEqual(harness.transcriptStore.sessions.first?.transcript, "Second transcript")
        XCTAssertEqual(harness.appState.status.phase, .success)
        XCTAssertNil(harness.appState.activeRecordingSession)
    }

    // MARK: - Concurrent Retry Guard

    func testRetryPendingTranscriptionClearsRetryingSessionIDOnSuccess() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "retry-guard-success")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]

        await harness.appState.startSession()
        harness.settingsStore.removeAPIKey()
        await harness.appState.stopSession()

        let preservedSession = try XCTUnwrap(harness.transcriptStore.sessions.first)

        harness.settingsStore.apiKey = "restored-key"
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: "Recovered", segments: []))
        )

        XCTAssertNil(harness.appState.retryingSessionID)
        await harness.appState.retryPendingTranscription(for: preservedSession.id)
        XCTAssertNil(harness.appState.retryingSessionID)
    }

    func testRetryPendingTranscriptionClearsRetryingSessionIDOnFailure() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "retry-guard-failure")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]

        await harness.appState.startSession()
        harness.settingsStore.removeAPIKey()
        await harness.appState.stopSession()

        let preservedSession = try XCTUnwrap(harness.transcriptStore.sessions.first)

        harness.settingsStore.apiKey = "restored-key"
        await harness.transcriptionClient.enqueue(
            .failure(AppError.invalidAPIKey)
        )

        await harness.appState.retryPendingTranscription(for: preservedSession.id)
        XCTAssertNil(harness.appState.retryingSessionID)
    }

    // MARK: - Attempt Counting

    func testRetryPendingTranscriptionIncrementsAttemptCount() async throws {
        let harness = AppStateHarness()
        defer { harness.cleanup() }

        let recordedAudio = try harness.makeRecordedAudio(fileName: "retry-attempt-count")
        harness.audioRecorder.stopResults = [.success(recordedAudio)]

        await harness.appState.startSession()
        harness.settingsStore.removeAPIKey()
        await harness.appState.stopSession()

        let preservedSession = try XCTUnwrap(harness.transcriptStore.sessions.first)
        XCTAssertEqual(preservedSession.pendingTranscription?.attemptCount, 0)

        harness.settingsStore.apiKey = "restored-key"
        await harness.transcriptionClient.enqueue(
            .failure(AppError.invalidAPIKey)
        )

        await harness.appState.retryPendingTranscription(for: preservedSession.id)

        let updatedSession = try XCTUnwrap(harness.transcriptStore.session(with: preservedSession.id))
        XCTAssertEqual(updatedSession.pendingTranscription?.attemptCount, 1)
    }

    func testPendingTranscriptionAttemptCountDefaultsToZeroForLegacyData() throws {
        let json = """
        {
            "audioFileName": "test.m4a",
            "failureReason": "missingAPIKey",
            "preservedAt": 0
        }
        """
        let data = Data(json.utf8)
        let decoded = try JSONDecoder().decode(PendingTranscription.self, from: data)
        XCTAssertEqual(decoded.attemptCount, 0)
    }

    private func makeFixtureError(_ message: String) -> NSError {
        NSError(
            domain: "BugNarratorTests",
            code: 42,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }

    private func lastAppErrorTelemetry(
        in harness: AppStateHarness,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> (name: String, metadata: [String: String]) {
        try XCTUnwrap(
            harness.telemetryRecorder.recordedEvents.last { $0.name == TelemetryEvent.appError.rawValue },
            file: file,
            line: line
        )
    }
}
