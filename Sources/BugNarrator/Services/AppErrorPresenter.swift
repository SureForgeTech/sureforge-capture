import Foundation

@MainActor
final class AppErrorPresenter {
    private let presentationState: AppPresentationState
    private let telemetryRecorder: any OperationalTelemetryRecording
    private let provider: () -> AIProvider
    private let recordingLogger = DiagnosticsLogger(category: .recording)
    private let transcriptionLogger = DiagnosticsLogger(category: .transcription)
    private let sessionLibraryLogger = DiagnosticsLogger(category: .sessionLibrary)
    private let exportLogger = DiagnosticsLogger(category: .export)
    private let permissionsLogger = DiagnosticsLogger(category: .permissions)
    private let screenshotLogger = DiagnosticsLogger(category: .screenshots)
    private let settingsLogger = DiagnosticsLogger(category: .settings)

    init(
        presentationState: AppPresentationState,
        telemetryRecorder: any OperationalTelemetryRecording,
        provider: @escaping () -> AIProvider = { .openAI }
    ) {
        self.presentationState = presentationState
        self.telemetryRecorder = telemetryRecorder
        self.provider = provider
    }

    var activeProvider: AIProvider {
        provider()
    }

    func setStatus(_ status: AppStatus, error: AppError? = nil) {
        presentationState.setStatus(status, error: error)
        // The provider failure decides the pane Settings opens on (#1504).
        presentationState.requestedSettingsSection = error.flatMap { settingsPane(for: $0) }
    }

    /// Opens Settings on the pane of a failure that is not the current error:
    /// the recording could not be saved either, but the provider still has to
    /// be fixed (#1504).
    func requestSettingsPane(for error: AppError) {
        presentationState.requestedSettingsSection = settingsPane(for: error)
    }

    func presentError(
        _ error: Error,
        operation: AppErrorOperation = .generic,
        keptNotice: String? = nil,
        fallback: (String) -> AppError = { .transcriptionFailure($0) }
    ) -> AppErrorPresentationResult {
        let normalizedError = normalizeError(error, operation: operation, fallback: fallback)
        let appError = normalizedError.appError
        let currentProvider = provider()
        logAppError(normalizedError, context: "present_error")
        let message = [keptNotice, appError.userMessage(for: currentProvider)].compactMap { $0 }.joined(separator: " ")
        setStatus(.error(message), error: appError)
        return AppErrorPresentationResult(
            appError: appError,
            shouldOpenSettingsWindow: shouldOpenSettingsWindowAfterPresenting(appError)
        )
    }

    func presentPostTranscriptionError(
        _ error: Error,
        operation: AppErrorOperation = .postTranscription
    ) -> AppErrorPresentationResult {
        let normalizedError = normalizeError(
            error,
            operation: operation,
            fallback: { .issueExtractionFailure($0) }
        )
        let appError = normalizedError.appError
        let currentProvider = provider()
        logAppError(normalizedError, context: "present_post_transcription_error")
        setStatus(
            .error("Transcript ready, but \(appError.userMessage(for: currentProvider))"),
            error: appError
        )
        return AppErrorPresentationResult(
            appError: appError,
            shouldOpenSettingsWindow: ProviderFailureGuidance.failure(forError: appError)?.needsProviderSetup == true
        )
    }

    func normalizeError(
        _ error: Error,
        operation: AppErrorOperation,
        fallback: (String) -> AppError
    ) -> AppErrorNormalization {
        if let appError = error as? AppError {
            return AppErrorNormalization(
                appError: appError,
                operation: operation,
                underlyingErrorDescription: nil
            )
        }

        let underlyingDescription = error.localizedDescription
        return AppErrorNormalization(
            appError: fallback(underlyingDescription),
            operation: operation,
            underlyingErrorDescription: underlyingDescription
        )
    }

    func logAppError(
        _ error: AppError,
        context: String,
        operation: AppErrorOperation = .generic
    ) {
        logAppError(
            AppErrorNormalization(
                appError: error,
                operation: operation,
                underlyingErrorDescription: nil
            ),
            context: context
        )
    }

    func logAppError(_ normalizedError: AppErrorNormalization, context: String) {
        let error = normalizedError.appError
        let metadata = appErrorMetadata(for: normalizedError, context: context)
        let message = error.diagnosticMessage(for: provider())

        telemetryRecorder.record(.appError, metadata: metadata)

        switch error {
        case .microphonePermissionDenied,
             .microphonePermissionRestricted,
             .microphoneUnavailable,
             .systemAudioFeatureDisabled,
             .systemAudioConsentRequired,
             .systemAudioUnavailable,
             .screenRecordingPermissionDenied:
            permissionsLogger.warning(.appError, message, metadata: metadata)
        case .missingAPIKey, .invalidAPIKey, .revokedAPIKey:
            settingsLogger.warning(.appError, message, metadata: metadata)
        case .recordingFailure:
            recordingLogger.error(.appError, message, metadata: metadata)
        case .transcriptionFailure, .openAIRequestRejected, .providerRefusedRequest, .issueExtractionFailure, .emptyTranscript, .networkTimeout, .networkFailure, .rateLimited, .providerQuotaExhausted:
            transcriptionLogger.error(.appError, message, metadata: metadata)
        case .screenshotCaptureFailure:
            screenshotLogger.error(.appError, message, metadata: metadata)
        case .exportConfigurationMissing, .exportConfigurationIncompatible, .exportFailure:
            exportLogger.error(.appError, message, metadata: metadata)
        case .storageFailure:
            sessionLibraryLogger.error(.appError, message, metadata: metadata)
        case .noActiveSession:
            recordingLogger.warning(.appError, message, metadata: metadata)
        case .diagnosticsFailure:
            settingsLogger.error(.appError, message, metadata: metadata)
        }
    }

    func appErrorMetadata(
        for normalizedError: AppErrorNormalization,
        context: String
    ) -> [String: String] {
        var metadata = [
            "context": context,
            "operation": normalizedError.operation.rawValue,
            "error_type": telemetryErrorType(for: normalizedError.appError)
        ]

        if normalizedError.underlyingErrorDescription != nil {
            metadata["underlying_error"] = "<redacted>"
        }

        return metadata
    }

    private func shouldOpenSettingsWindowAfterPresenting(_ error: AppError) -> Bool {
        switch error {
        case .exportConfigurationMissing, .exportConfigurationIncompatible:
            return true
        default:
            break
        }

        return ProviderFailureGuidance.failure(forError: error)?.needsProviderSetup == true
    }

    /// The pane Settings must open on for this failure, when it must open at
    /// all (#1504).
    ///
    /// A refused request opens the AI Engines pane, where the model, the
    /// credential and the endpoint are. The landing pane holds none of them,
    /// so a refusal must never land there.
    private func settingsPane(for error: AppError) -> SettingsPaneRequest? {
        ProviderFailureGuidance.settingsPane(forFailure: ProviderFailureGuidance.failure(forError: error))
    }

    private func telemetryErrorType(for error: AppError) -> String {
        switch error {
        case .microphonePermissionDenied:
            return "microphone_permission_denied"
        case .microphonePermissionRestricted:
            return "microphone_permission_restricted"
        case .microphoneUnavailable:
            return "microphone_unavailable"
        case .systemAudioFeatureDisabled:
            return "system_audio_feature_disabled"
        case .systemAudioConsentRequired:
            return "system_audio_consent_required"
        case .systemAudioUnavailable:
            return "system_audio_unavailable"
        case .screenRecordingPermissionDenied:
            return "screen_recording_permission_denied"
        case .missingAPIKey:
            return "missing_api_key"
        case .invalidAPIKey:
            return "invalid_api_key"
        case .revokedAPIKey:
            return "revoked_api_key"
        case .recordingFailure:
            return "recording_failure"
        case .transcriptionFailure:
            return "transcription_failure"
        case .openAIRequestRejected:
            return "openai_request_rejected"
        case .providerRefusedRequest:
            return "provider_refused_request"
        case .issueExtractionFailure:
            return "issue_extraction_failure"
        case .emptyTranscript:
            return "empty_transcript"
        case .networkTimeout:
            return "network_timeout"
        case .networkFailure:
            return "network_failure"
        case .rateLimited:
            return "rate_limited"
        case .providerQuotaExhausted:
            return "provider_quota_exhausted"
        case .screenshotCaptureFailure:
            return "screenshot_capture_failure"
        case .exportConfigurationMissing:
            return "export_configuration_missing"
        case .exportConfigurationIncompatible:
            return "export_configuration_incompatible"
        case .exportFailure:
            return "export_failure"
        case .storageFailure:
            return "storage_failure"
        case .noActiveSession:
            return "no_active_session"
        case .diagnosticsFailure:
            return "diagnostics_failure"
        }
    }
}
