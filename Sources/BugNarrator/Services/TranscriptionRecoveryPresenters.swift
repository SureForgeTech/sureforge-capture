import Foundation

@MainActor
final class RetryTranscriptionStatusPresenter {
    private let errorPresenter: AppErrorPresenter
    private let showSettingsWindow: () -> Void
    private let showTranscriptWindow: () -> Void

    init(
        errorPresenter: AppErrorPresenter,
        showSettingsWindow: @escaping () -> Void,
        showTranscriptWindow: @escaping () -> Void
    ) {
        self.errorPresenter = errorPresenter
        self.showSettingsWindow = showSettingsWindow
        self.showTranscriptWindow = showTranscriptWindow
    }

    func presentRetryStarted(progressMessage: String) {
        errorPresenter.setStatus(.transcribing(progressMessage))
    }

    func presentRetryContextFailure(
        appError: AppError,
        opensSettings: Bool,
        statusMessage: String?
    ) {
        if let statusMessage {
            errorPresenter.setStatus(.error(statusMessage), error: appError)
        } else {
            let result = errorPresenter.presentError(appError, operation: .retryTranscription)
            if result.shouldOpenSettingsWindow {
                showSettingsWindow()
            }
        }

        if opensSettings {
            showSettingsWindow()
        }
    }

    /// Says what went wrong and what to do, as a normal retry does, and that the
    /// unfinished recording is still there to retry.
    func presentRecoveredDraftFailure(_ error: Error, provider: AIProvider) {
        let normalizedError = errorPresenter.normalizeError(
            error,
            operation: .retryTranscription,
            fallback: { .transcriptionFailure($0) }
        )
        let appError = normalizedError.appError
        errorPresenter.logAppError(normalizedError, context: "retry_recovered_draft")
        errorPresenter.setStatus(
            .error("\(appError.userMessage(for: provider)) The unfinished recording was kept."),
            error: appError
        )
        if appError.suggestsProviderSettings(for: provider) {
            showSettingsWindow()
        }
    }

    func presentRetryableFailure(_ failure: PendingTranscriptionRetryFailure) {
        errorPresenter.logAppError(
            failure.appError,
            context: "retry_pending_transcription",
            operation: .retryTranscription
        )
        errorPresenter.setStatus(.error(failure.statusMessage), error: failure.appError)
        showTranscriptWindow()
        showSettingsWindow()
    }

    func presentFailure(_ error: Error) {
        let result = errorPresenter.presentError(error, operation: .retryTranscription)
        if result.shouldOpenSettingsWindow {
            showSettingsWindow()
        }
    }
}

@MainActor
final class PendingTranscriptionRetryFailureHandler {
    private let transcriptionRecovery: TranscriptionRecoveryController
    private let recordingSessionController: RecordingSessionController
    private let retryStatusPresenter: RetryTranscriptionStatusPresenter
    private let provider: () -> AIProvider

    init(
        transcriptionRecovery: TranscriptionRecoveryController,
        recordingSessionController: RecordingSessionController,
        retryStatusPresenter: RetryTranscriptionStatusPresenter,
        provider: @escaping () -> AIProvider
    ) {
        self.transcriptionRecovery = transcriptionRecovery
        self.recordingSessionController = recordingSessionController
        self.retryStatusPresenter = retryStatusPresenter
        self.provider = provider
    }

    func handle(_ error: Error, context: PendingTranscriptionRetryContext) {
        recordingSessionController.endActivity()

        guard let retryFailure = transcriptionRecovery.recordRetryableFailure(
            error,
            context: context,
            provider: provider()
        ) else {
            transcriptionRecovery.finishRetry()
            retryStatusPresenter.presentFailure(error)
            return
        }

        retryStatusPresenter.presentRetryableFailure(retryFailure)
    }
}

@MainActor
final class RetryableSessionPreservationPresenter {
    private let errorPresenter: AppErrorPresenter
    private let showTranscriptWindow: () -> Void
    private let showSettingsWindow: () -> Void
    private let provider: () -> AIProvider
    private let sessionLibraryLogger: DiagnosticsLogger

    init(
        errorPresenter: AppErrorPresenter,
        showTranscriptWindow: @escaping () -> Void,
        showSettingsWindow: @escaping () -> Void,
        provider: @escaping () -> AIProvider,
        sessionLibraryLogger: DiagnosticsLogger = DiagnosticsLogger(category: .sessionLibrary)
    ) {
        self.errorPresenter = errorPresenter
        self.showTranscriptWindow = showTranscriptWindow
        self.showSettingsWindow = showSettingsWindow
        self.provider = provider
        self.sessionLibraryLogger = sessionLibraryLogger
    }

    func presentPreservedSession(_ retryableSession: TranscriptSession, appError: AppError) {
        let currentProvider = provider()
        errorPresenter.logAppError(appError, context: "preserve_retryable_session", operation: .transcription)
        errorPresenter.setStatus(
            .error(
                retryableSession.pendingTranscription?.failureReason
                    .liveStatusMessage(for: appError, provider: currentProvider)
                    ?? appError.userMessage(for: currentProvider)
            ),
            error: appError
        )
        showTranscriptWindow()
        if appError.suggestsProviderSettings(for: currentProvider) {
            showSettingsWindow()
        }
    }

    func presentPersistenceFailure(
        _ error: Error,
        retryableSession: TranscriptSession,
        recoveryAppError: AppError
    ) {
        let currentProvider = provider()
        let normalizedError = errorPresenter.normalizeError(
            error,
            operation: .sessionLibrary,
            fallback: { .storageFailure($0) }
        )
        let persistenceError = normalizedError.appError
        errorPresenter.logAppError(normalizedError, context: "retryable_session_persist_failed")
        var metadata = errorPresenter.appErrorMetadata(for: normalizedError, context: "retryable_session_persist_failed")
        metadata["session_id"] = retryableSession.id.uuidString
        sessionLibraryLogger.error(
            "retryable_session_persist_failed",
            "The preserved recording could not be saved into local session history.",
            metadata: metadata
        )
        var message = "Recording preserved, but \(persistenceError.userMessage(for: currentProvider))"
        if case .providerRefusedRequest = recoveryAppError {
            message += " \(recoveryAppError.userMessage(for: currentProvider))"
        }
        errorPresenter.setStatus(.error(message), error: persistenceError)
        showTranscriptWindow()
        if recoveryAppError.suggestsProviderSettings(for: currentProvider) {
            errorPresenter.requestSettingsPane(for: recoveryAppError)
            showSettingsWindow()
        }
    }
}
