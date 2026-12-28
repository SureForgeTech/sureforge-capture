import Foundation

extension AppState {
    var status: AppStatus {
        presentationState.status
    }

    var currentError: AppError? {
        presentationState.currentError
    }

    var transientToast: TransientToast? {
        presentationState.transientToast
    }

    var userFacingStatusMessage: String? {
        if status.phase == .error || status.phase == .idle,
           let pendingSession = transcriptStore.latestPendingTranscriptionSession {
            let provider = settingsStore.aiProvider
            if status.phase == .error, providerFailureStillStands || !currentErrorIsAboutTranscription {
                return status.detail
            }
            if needsAPIKeySetup {
                return settingsStore.aiProviderCompatibilityIssue
                    ?? currentError?.userMessage(for: provider)
                    ?? pendingSession.transcriptionRetryMessage(for: provider)
                    ?? "Update your \(provider.displayName) settings, then retry transcription."
            }
            return "Your recording \(pendingSession.title) is saved. \(provider.displayName) is ready; retry transcription when you are ready."
        }

        if status.phase == .error,
           let guidance = currentProviderFailureGuidance,
           guidance.title == ProviderFailureGuidance.settingsUpdatedTitle {
            return guidance.text
        }

        return status.detail
    }

    /// The provider refused the request, rejected the key that is still saved,
    /// or has no credits left, so the app must not call it ready (#1504).
    var providerFailureStillStands: Bool {
        switch currentError.flatMap({ ProviderFailureGuidance.failure(forError: $0) }) {
        case .refusal, .quotaExhausted:
            return true
        case .rejectedCredential:
            return !providerSettingsChangedSinceFailure
        case .missingCredential, .transient, nil:
            return false
        }
    }

    /// Whether the app may say that a saved recording is ready to retry.
    var pendingRecordingIsReadyToRetry: Bool {
        transcriptStore.latestPendingTranscriptionSession != nil
            && !needsAPIKeySetup
            && !providerFailureStillStands
            && currentErrorIsAboutTranscription
    }

    /// Another failure, such as a failed save or a missing permission, must
    /// not hide behind a recording that waits for a retry (#1504).
    private var currentErrorIsAboutTranscription: Bool {
        guard let currentError else { return true }
        switch currentError {
        case .transcriptionFailure, .openAIRequestRejected, .emptyTranscript:
            return true
        default:
            return ProviderFailureGuidance.failure(forError: currentError) != nil
        }
    }

    /// The badge of the recording panel and of the menu bar: one text for one
    /// state (#1504).
    var statusBadgeTitle: String {
        guard status.phase == .error, let currentError else {
            return status.title
        }
        if pendingRecordingIsReadyToRetry {
            return "Ready to Retry"
        }
        return currentProviderFailureGuidance?.title
            ?? currentError.statusTitle(for: settingsStore.aiProvider)
    }

    /// The headline of the recording panel after a failure.
    var errorHeadline: String {
        if pendingRecordingIsReadyToRetry {
            return "Recording saved. Ready to retry transcription."
        }
        // The one table decides the words (#1504). A refused request keeps
        // the provider's reason; it never says that the provider is
        // configured now.
        return currentProviderFailureGuidance?.headline
            ?? currentError?.recoveryHeadline(for: settingsStore.aiProvider)
            ?? "Action needed before you continue."
    }
}

extension AppState {
    /// Whether the provider settings are locked because work is in progress.
    ///
    /// This is the same rule the Settings pane uses for its own provider
    /// picker, so the welcome tour cannot change the provider while a
    /// recording is running (#1504).
    var providerSettingsControlsDisabled: Bool {
        ProviderSettingsBusyRule.controlsDisabled(
            isRecordingOrTranscribing: localServerControlsDisabled,
            isExtractingIssues: issueExtractionController.issueExtractionSessionID != nil,
            isExporting: exportDestinationInProgress != nil
        )
    }

    /// Changes the provider, unless work is in progress.
    ///
    /// The mutation itself is guarded, not only the button that starts it: a
    /// recording that is running must go to the provider it was started with,
    /// so a recording cannot be sent to another service mid-recording (#1504).
    @discardableResult
    func selectAIProvider(_ provider: AIProvider) -> Bool {
        guard !providerSettingsControlsDisabled else {
            return false
        }

        settingsStore.aiProvider = provider
        return true
    }

    /// The guidance for the current failure, when it is a provider failure.
    var currentProviderFailureGuidance: ProviderFailureGuidance.Guidance? {
        guard let error = currentError else {
            return nil
        }

        return ProviderFailureGuidance.guidance(forError: error, facts: providerFailureFacts)
    }

    /// The Settings pane a provider failure sends the person to, when it
    /// sends them anywhere.
    var providerFailureSettingsPane: SettingsPaneRequest? {
        guard let action = currentProviderFailureGuidance?.mainAction else {
            return nil
        }

        if case .openSettings(let pane) = action {
            return pane
        }

        return nil
    }

    /// The facts every provider-failure surface reads.
    var providerFailureFacts: ProviderFailureGuidance.Facts {
        failureFacts(for: currentError.flatMap { ProviderFailureGuidance.failure(forError: $0) })
    }

    /// The facts for a failure that was saved with a session or a recording.
    func failureFacts(for failure: ProviderFailureGuidance.Failure?) -> ProviderFailureGuidance.Facts {
        ProviderFailureGuidance.Facts(
            provider: settingsStore.aiProvider,
            credentialSavedNow: !needsAPIKeySetup,
            settingsChangedSinceFailure: settingsChanged(since: failure)
        )
    }

    /// A missing credential was fixed as soon as one is usable. A rejected one
    /// was not: it is still saved, so only a real change of the provider
    /// settings since the failure counts (#1504).
    private func settingsChanged(since failure: ProviderFailureGuidance.Failure?) -> Bool {
        guard !needsAPIKeySetup else { return false }

        switch failure {
        case .missingCredential:
            return true
        case .rejectedCredential:
            guard let atFailure = presentationState.providerSettingsAtError else { return false }
            return atFailure != settingsStore.providerSettingsFingerprint
        case .refusal, .quotaExhausted, .transient, nil:
            return false
        }
    }

    /// Whether the provider settings changed since the current failure
    /// happened.
    ///
    /// A refusal is never counted as changed, because the provider's reason
    /// stays the answer until the person tries again (#1504).
    var providerSettingsChangedSinceFailure: Bool {
        providerFailureFacts.settingsChangedSinceFailure
    }
}

/// When the provider settings are locked because work is in progress.
///
/// The rule is pure so the welcome tour and the Settings pane can share it:
/// the tour's provider choice must be disabled exactly when the Settings
/// picker is (#1504).
enum ProviderSettingsBusyRule {
    /// Whether the provider settings are locked.
    ///
    /// A recording that is running must go to the provider it was started
    /// with, so the provider, the model and the endpoint are locked until
    /// the recording, the transcription, the issue extraction and the export
    /// are done.
    static func controlsDisabled(
        isRecordingOrTranscribing: Bool,
        isExtractingIssues: Bool,
        isExporting: Bool
    ) -> Bool {
        isRecordingOrTranscribing || isExtractingIssues || isExporting
    }
}
