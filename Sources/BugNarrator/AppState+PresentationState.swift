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

        return ProviderFailureGuidance.guidance(for: error, facts: providerFailureFacts)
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
        providerFailureFacts(for: currentError.flatMap { ProviderFailureGuidance.failure(for: $0) })
    }

    /// The facts for a failure that was saved with a session or a recording.
    func providerFailureFacts(for failure: ProviderFailureGuidance.Failure?) -> ProviderFailureGuidance.Facts {
        ProviderFailureGuidance.Facts(
            provider: settingsStore.aiProvider,
            credentialSavedNow: !needsAPIKeySetup,
            settingsChangedSinceFailure: failure?.isCredentialFailure == true && !needsAPIKeySetup
        )
    }

    /// Whether the provider settings changed since the current failure
    /// happened.
    ///
    /// A credential failure with a usable credential saved now means the
    /// person changed the credential: the failure said the credential did not
    /// work. A refusal is never counted as changed, because the provider's
    /// reason stays the answer until the person tries again (#1504).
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
