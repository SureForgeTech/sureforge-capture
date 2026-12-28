import Foundation

enum AppError: LocalizedError, Equatable {
    case missingAPIKey
    case invalidAPIKey
    case revokedAPIKey
    case microphonePermissionDenied
    case microphonePermissionRestricted
    case microphoneUnavailable(String)
    case systemAudioFeatureDisabled
    case systemAudioConsentRequired
    case systemAudioUnavailable(String)
    case screenRecordingPermissionDenied
    case noActiveSession(String)
    case recordingFailure(String)
    case transcriptionFailure(String)
    case openAIRequestRejected(String)
    case providerRefusedRequest(String)
    case screenshotCaptureFailure(String)
    case issueExtractionFailure(String)
    case emptyTranscript
    case networkTimeout
    case networkFailure
    case rateLimited(retryAfter: TimeInterval?)
    case providerQuotaExhausted
    case exportConfigurationMissing(String)
    case exportConfigurationIncompatible(String)
    case exportFailure(String)
    case storageFailure(String)
    case diagnosticsFailure(String)

    func userMessage(for provider: AIProvider) -> String {
        let providerName = provider.displayName

        switch self {
        case .missingAPIKey:
            if provider.requiresAPIKey {
                return "SureForge Capture requires your own \(providerName) API key for transcription and issue extraction. Add it in Settings, then retry transcription."
            }
            return "SureForge Capture requires a working \(providerName) setup for transcription and issue extraction. Open Settings, confirm the server connection, then retry transcription."
        case .invalidAPIKey:
            if provider.requiresAPIKey {
                return "The \(providerName) API key was rejected. Open Settings, replace it, and try again."
            }
            return "SureForge Capture could not validate the \(providerName) setup. Open Settings, check the server and base URL, and try again."
        case .revokedAPIKey:
            if provider.requiresAPIKey {
                return "The \(providerName) API key is no longer valid. Open Settings, remove it, and add a new key."
            }
            return "The saved \(providerName) setup is no longer valid. Open Settings, refresh the connection details, and try again."
        case .microphonePermissionDenied:
            return "Microphone permission was denied. Open System Settings > Privacy & Security > Microphone, turn on BugNarrator (SureForge Capture), then try again."
        case .microphonePermissionRestricted:
            return "Microphone access is restricted on this Mac. Check System Settings > Privacy & Security > Microphone and any device-management or parental-control restrictions, then try again."
        case .microphoneUnavailable(let message):
            return "SureForge Capture could not start audio capture. \(message)"
        case .systemAudioFeatureDisabled:
            return "System audio capture is behind an experimental flag. Enable it in Settings before choosing a system audio mode."
        case .systemAudioConsentRequired:
            return "System audio capture can include meeting audio and other people's voices. Open Settings and acknowledge the recording notice before starting."
        case .systemAudioUnavailable(let message):
            return "SureForge Capture could not start system audio capture. \(message)"
        case .screenRecordingPermissionDenied:
            return "Screenshot capture requires Screen Recording permission. Recording can continue without screenshots. Open System Settings > Privacy & Security > Screen & System Audio Recording, turn on BugNarrator (SureForge Capture), then try again."
        case .noActiveSession(let message):
            return message
        case .recordingFailure(let message):
            return "Recording failed: \(message)"
        case .transcriptionFailure(let message):
            return "Transcription failed: \(message)"
        case .openAIRequestRejected(let message):
            return "\(providerName) rejected the request: \(message)"
        case .providerRefusedRequest(let message):
            // The provider refused the request. That is often not the key:
            // the region may be unsupported, the organisation may not have
            // access to the model, or the organisation may forbid the
            // request. So the message says what happened and what to check,
            // and never says that the key itself is wrong (#1504).
            return "\(providerName) refused the request: \(message) Check that the region is supported, that the selected model is available to your organisation, and that the organisation allows the request."
        case .screenshotCaptureFailure(let message):
            return "Screenshot capture failed: \(message)"
        case .issueExtractionFailure(let message):
            return "Issue extraction failed: \(message)"
        case .emptyTranscript:
            return "The transcription finished but returned empty text."
        case .networkTimeout:
            if provider == .parakeetLocal {
                return "The local transcription server did not respond in time. Make sure it is running."
            }
            return "The request to \(providerName) timed out. Check the connection and try again."
        case .networkFailure:
            if provider == .parakeetLocal {
                return "SureForge Capture could not reach the local transcription server. Download bugnarrator-transcription from the SureForge Capture releases page, then run it in Terminal with --preload."
            }
            return "SureForge Capture could not reach \(providerName). Check the connection and try again."
        case .rateLimited(let retryAfter):
            if let retryAfter, retryAfter.isFinite, retryAfter >= 0, retryAfter < Double(Int.max) {
                return "\(providerName) rate limit reached. Try again in \(Int(retryAfter)) seconds."
            }
            return "\(providerName) rate limit reached. Wait a moment and try again."
        case .providerQuotaExhausted:
            if provider == .openAI {
                return "Your OpenAI account has no credits left, so transcription cannot run. Add credits at platform.openai.com/settings/organization/billing, then retry — new OpenAI accounts start with none."
            }
            if provider.requiresAPIKey {
                return "Your \(providerName) account has no credits left, so transcription cannot run. Add credits with \(providerName), then retry."
            }
            return "The \(providerName) server refused the request because its account has no credits left. Top it up, then retry."
        case .exportConfigurationMissing(let message):
            return "Export setup is incomplete: \(message)"
        case .exportConfigurationIncompatible(let message):
            return "Export setup is not safe to use: \(message)"
        case .exportFailure(let message):
            return "Export failed: \(message)"
        case .storageFailure(let message):
            return "Could not save local session history. The transcript is still in memory — copy it now from the popover before trying again. Details: \(message)"
        case .diagnosticsFailure(let message):
            return "SureForge Capture could not prepare diagnostics: \(message)"
        }
    }

    var userMessage: String {
        userMessage(for: .openAI)
    }

    func statusTitle(for provider: AIProvider) -> String {
        switch self {
        case .missingAPIKey:
            return provider.requiresAPIKey ? "\(provider.statusTitle) Key Needed" : "\(provider.statusTitle) Setup Needed"
        case .invalidAPIKey, .revokedAPIKey:
            return provider.requiresAPIKey ? "\(provider.statusTitle) Key Rejected" : "\(provider.statusTitle) Setup Rejected"
        case .microphonePermissionDenied:
            return "Microphone Access Needed"
        case .microphonePermissionRestricted:
            return "Microphone Access Restricted"
        case .microphoneUnavailable:
            return "Microphone Unavailable"
        case .systemAudioFeatureDisabled:
            return "System Audio Disabled"
        case .systemAudioConsentRequired:
            return "System Audio Notice Needed"
        case .systemAudioUnavailable:
            return "System Audio Unavailable"
        case .screenRecordingPermissionDenied:
            return "Screen Recording Access Needed"
        case .recordingFailure:
            return "Recording Failed"
        case .providerRefusedRequest:
            // A refusal can happen while the issues are being extracted, with
            // the transcript already ready. Calling it a transcription
            // failure would send the person after the wrong thing (#1504).
            return "\(provider.statusTitle) Request Refused"
        case .transcriptionFailure, .openAIRequestRejected, .emptyTranscript:
            return "Transcription Failed"
        case .screenshotCaptureFailure:
            return "Screenshot Failed"
        case .issueExtractionFailure:
            return "Issue Extraction Failed"
        case .networkTimeout, .networkFailure, .rateLimited:
            return "Network Issue"
        case .providerQuotaExhausted:
            return "Account Out of Credits"
        case .exportConfigurationMissing, .exportConfigurationIncompatible:
            return "Export Setup Needed"
        case .exportFailure:
            return "Export Failed"
        case .storageFailure:
            return "Local Save Failed"
        case .diagnosticsFailure:
            return "Diagnostics Failed"
        case .noActiveSession:
            return "Action Needed"
        }
    }

    var statusTitle: String {
        statusTitle(for: .openAI)
    }

    func recoveryHeadline(for provider: AIProvider) -> String? {
        switch self {
        case .microphonePermissionDenied:
            return "Microphone access is blocked."
        case .microphonePermissionRestricted:
            return "Microphone access is restricted."
        case .microphoneUnavailable:
            return "Audio capture is unavailable."
        case .systemAudioFeatureDisabled:
            return "Enable system audio capture before continuing."
        case .systemAudioConsentRequired:
            return "Acknowledge the system audio recording notice before continuing."
        case .systemAudioUnavailable:
            return "System audio capture is unavailable."
        case .screenRecordingPermissionDenied:
            return "Screen recording access is blocked."
        case .missingAPIKey:
            return provider.requiresAPIKey
                ? "Add your \(provider.displayName) API key before continuing."
                : "Finish the \(provider.displayName) setup before continuing."
        case .invalidAPIKey, .revokedAPIKey:
            return provider.requiresAPIKey
                ? "Replace your \(provider.displayName) API key before continuing."
                : "Repair the \(provider.displayName) setup before continuing."
        case .providerRefusedRequest:
            return "\(provider.displayName) refused the request. Check the region, the model and the organisation."
        case .networkTimeout, .networkFailure, .rateLimited:
            return "SureForge Capture could not reach \(provider.displayName)."
        case .providerQuotaExhausted:
            return "Your \(provider.displayName) account has no credits left."
        case .exportConfigurationMissing, .exportConfigurationIncompatible:
            return "Finish export setup before continuing."
        case .storageFailure:
            return "SureForge Capture could not save the session. Copy your transcript before retrying."
        default:
            return nil
        }
    }

    var recoveryHeadline: String? {
        recoveryHeadline(for: .openAI)
    }

    var errorDescription: String? {
        userMessage
    }

    func suggestsProviderSettings(for provider: AIProvider) -> Bool {
        switch self {
        case .missingAPIKey, .invalidAPIKey, .revokedAPIKey, .providerRefusedRequest:
            return true
        default:
            return false
        }
    }

    var suggestsOpenAISettings: Bool {
        suggestsProviderSettings(for: .openAI)
    }

    var suggestsMicrophoneSettings: Bool {
        switch self {
        case .microphonePermissionDenied, .microphonePermissionRestricted:
            return true
        default:
            return false
        }
    }

    var suggestsSystemAudioSettings: Bool {
        switch self {
        case .systemAudioFeatureDisabled, .systemAudioConsentRequired:
            return true
        default:
            return false
        }
    }

    var suggestsSystemAudioPrivacySettings: Bool {
        switch self {
        case .systemAudioUnavailable:
            return true
        default:
            return false
        }
    }
}


extension AppError {
    /// Associated error details can come from a remote server and may echo
    /// private request content. They belong in the app, never diagnostic exports.
    func diagnosticMessage(for provider: AIProvider = .openAI) -> String {
        switch self {
        case .microphoneUnavailable: return "The microphone is unavailable."
        case .systemAudioUnavailable: return "System audio is unavailable."
        case .noActiveSession: return "No active session."
        case .recordingFailure: return "Recording failed; see the in-app error for details."
        case .transcriptionFailure: return "Transcription failed; see the in-app error for details."
        case .openAIRequestRejected: return "The provider rejected the request; see the in-app error for details."
        case .providerRefusedRequest: return "The provider refused the request; see the in-app error for details."
        case .screenshotCaptureFailure: return "Screenshot capture failed; see the in-app error for details."
        case .issueExtractionFailure: return "Issue extraction failed; see the in-app error for details."
        case .exportConfigurationMissing: return "Export configuration is incomplete."
        case .exportConfigurationIncompatible: return "Export configuration is incompatible."
        case .exportFailure: return "Export failed; see the in-app error for details."
        case .storageFailure: return "Local storage failed; see the in-app error for details."
        case .diagnosticsFailure: return "Diagnostics failed; see the in-app error for details."
        default: return userMessage(for: provider)
        }
    }

    static func diagnosticMessage(for error: Error) -> String {
        (error as? AppError)?.diagnosticMessage() ?? "The operation failed; see the in-app error for details."
    }
}

/// One answer for every surface that shows a provider failure (#1504).
///
/// The surfaces used to decide for themselves, and they disagreed: the same
/// refused request was called a key problem on one surface, a configured
/// provider on another and a transcription failure on a third. Now every
/// surface asks this table, so they cannot disagree again.
///
/// The surfaces are the menu bar popover, the recording panel, the main
/// window's issue-extraction notice, the session-list banner, the
/// session-library card and the automatic opening of Settings.
///
/// Two facts come in beside the failure itself:
///
/// - `credentialSavedNow`: whether a usable provider credential is available
///   right now. Without one nothing can be transcribed or extracted, so a
///   retry cannot work.
/// - `settingsChangedSinceFailure`: whether the provider settings are
///   different now than they were when the failure happened. It is what lets
///   the app say that the provider is configured now. A refusal never counts
///   as changed: the provider's reason stays the answer until the person
///   tries again (#1504).
enum ProviderFailureGuidance {
    /// The title the app shows when the person has already changed the
    /// provider settings since the failure.
    static let settingsUpdatedTitle = "Settings Updated"

    /// A provider failure, reduced to what the person can act on.
    enum Failure: Equatable {
        /// No credential is saved.
        case missingCredential
        /// The credential was rejected: invalid or revoked.
        case rejectedCredential
        /// The provider refused the request, or its setup is wrong in another
        /// way. The provider's own words are kept when they are known, so
        /// every surface can show them.
        case refusal(providerReason: String?)
        /// The account has no credits left.
        case quotaExhausted
        /// A connection problem or a rate limit. Trying again can work.
        case transient
    }

    /// What a button does.
    enum Action: Equatable {
        /// Opens Settings on a pane.
        case openSettings(SettingsPaneRequest)
        /// Runs the failed work again.
        case retry
    }

    /// The facts every surface reads.
    struct Facts: Equatable {
        /// The provider that failed.
        let provider: AIProvider
        /// Whether a usable provider credential is available right now.
        let credentialSavedNow: Bool
        /// Whether the provider settings changed since the failure happened.
        let settingsChangedSinceFailure: Bool

        init(
            provider: AIProvider,
            credentialSavedNow: Bool,
            settingsChangedSinceFailure: Bool
        ) {
            self.provider = provider
            self.credentialSavedNow = credentialSavedNow
            self.settingsChangedSinceFailure = settingsChangedSinceFailure
        }
    }

    /// What every surface shows and offers.
    struct Guidance: Equatable {
        /// The failure this answers.
        let failure: Failure
        /// The short title: the badge, e.g. "OpenAI Request Refused".
        let title: String
        /// The headline above the message.
        let headline: String
        /// The text of the menu bar's recovery card.
        let cardText: String
        /// The message itself.
        let text: String
        /// The main button: where the person goes to fix the provider.
        let mainAction: Action?
        /// The second button: what else they can do.
        let secondAction: Action?
    }

    // MARK: - The failure behind an error or a saved reason

    /// The failure an error describes, or `nil` when it is not a provider
    /// failure.
    static func failure(forError error: AppError) -> Failure? {
        switch error {
        case .missingAPIKey:
            return .missingCredential
        case .invalidAPIKey, .revokedAPIKey:
            return .rejectedCredential
        case .providerRefusedRequest(let reason):
            return .refusal(providerReason: reason)
        case .providerQuotaExhausted:
            return .quotaExhausted
        case .networkTimeout, .networkFailure, .rateLimited:
            return .transient
        default:
            return nil
        }
    }

    /// The failure a saved pending-recording reason describes.
    static func failure(forPendingReason reason: PendingTranscriptionFailureReason) -> Failure? {
        switch reason {
        case .missingAPIKey:
            return .missingCredential
        case .invalidAPIKey, .revokedAPIKey:
            return .rejectedCredential
        case .providerSetup:
            // The provider refused the request, or its setup is wrong in
            // another way. Only the kind of failure is saved (#1504).
            return .refusal(providerReason: nil)
        case .providerQuotaExhausted:
            return .quotaExhausted
        case .networkTimeout, .networkFailure, .rateLimited, .providerRejected, .transcriptionFailure:
            return .transient
        case .emptyTranscript, .crashRecovery:
            return nil
        }
    }

    /// The failure a saved issue-extraction reason describes.
    static func failure(forIssueReason reason: IssueExtractionFailureReason) -> Failure? {
        switch reason {
        case .providerSetup:
            // The provider refused the request, or its setup is wrong in
            // another way. Only the kind of failure is saved (#1504).
            return .refusal(providerReason: nil)
        case .providerQuotaExhausted:
            return .quotaExhausted
        case .rateLimited, .connection:
            return .transient
        case .other:
            return nil
        }
    }

    /// The failure that decides what has to be fixed first, when several
    /// recordings failed for different reasons.
    ///
    /// A refusal comes first: it is the one failure that is not the
    /// credential's fault, so it must not be hidden behind another reason.
    static func mostImportant(among failures: [Failure]) -> Failure? {
        let kinds: [Failure] = [.refusal(providerReason: nil), .missingCredential, .rejectedCredential, .quotaExhausted]

        for kind in kinds {
            if failures.contains(where: { sameKind($0, kind) }) {
                return failures.first(where: { sameKind($0, kind) })
            }
        }

        return failures.first
    }

    /// Whether two failures are the same kind, ignoring the provider's own
    /// words.
    static func sameKind(_ lhs: Failure, _ rhs: Failure) -> Bool {
        switch (lhs, rhs) {
        case (.missingCredential, .missingCredential),
             (.rejectedCredential, .rejectedCredential),
             (.quotaExhausted, .quotaExhausted),
             (.transient, .transient):
            return true
        case (.refusal, .refusal):
            return true
        default:
            return false
        }
    }

    // MARK: - The guidance

    /// The Settings pane a failure sends the person to, when it sends them
    /// anywhere (#1504).
    ///
    /// The AI Engines pane holds the credential, the model and the endpoint,
    /// so it is the only pane a provider failure can lead to. A refused
    /// request must never land on the landing pane, which holds none of them.
    static func settingsPane(forFailure failure: Failure?) -> SettingsPaneRequest? {
        guard let failure, failure.needsProviderSetup else {
            return nil
        }

        return SettingsPaneRequest.aiEngines
    }

    /// The guidance for a failure that is happening now.
    static func guidance(forError error: AppError, facts: Facts) -> Guidance? {
        guard let providerFailure = failure(forError: error) else {
            return nil
        }

        return guidance(
            for: providerFailure,
            facts: facts,
            text: error.userMessage(for: facts.provider)
        )
    }

    /// The guidance for a failure that was saved with a pending recording.
    static func guidance(forPendingReason reason: PendingTranscriptionFailureReason, facts: Facts) -> Guidance? {
        guard let providerFailure = failure(forPendingReason: reason) else {
            return nil
        }

        return guidance(
            for: providerFailure,
            facts: facts,
            text: reason.retryMessage(for: facts.provider)
        )
    }

    /// The guidance for a failure that was saved with a session.
    static func guidance(forIssueReason reason: IssueExtractionFailureReason, facts: Facts) -> Guidance? {
        guard let providerFailure = failure(forIssueReason: reason) else {
            return nil
        }

        return guidance(
            for: providerFailure,
            facts: facts,
            text: reason.statusMessage
        )
    }

    /// The one rule every surface reads.
    static func guidance(for failure: Failure, facts: Facts, text: String) -> Guidance {
        if failure.isCredentialFailure, facts.credentialSavedNow, facts.settingsChangedSinceFailure {
            // The person has already changed the provider settings since the
            // failure, so the failure no longer describes the setup. A refusal
            // never comes here: its reason stays the answer (#1504).
            return Guidance(
                failure: failure,
                title: settingsUpdatedTitle,
                headline: "Provider settings updated.",
                cardText: "The provider settings have changed since the failure. Try the action again with the current settings.",
                text: "The selected provider is configured now. Try the action again with the current settings.",
                mainAction: ProviderFailureGuidance.Action.openSettings(SettingsPaneRequest.aiEngines),
                secondAction: ProviderFailureGuidance.Action.retry
            )
        }

        return Guidance(
            failure: failure,
            title: failure.statusTitle(for: facts.provider),
            headline: failure.recoveryHeadline(for: facts.provider),
            cardText: failure.cardText(for: facts.provider),
            text: text,
            mainAction: failure.mainAction(facts: facts),
            secondAction: failure.secondAction(facts: facts)
        )
    }
}

extension ProviderFailureGuidance.Failure {
    /// Whether the provider's settings are what has to be fixed.
    var needsProviderSetup: Bool {
        switch self {
        case .missingCredential, .rejectedCredential, .refusal:
            return true
        case .quotaExhausted, .transient:
            return false
        }
    }

    /// Whether the failure is about the credential, so a change of the
    /// provider settings can make it go away.
    var isCredentialFailure: Bool {
        switch self {
        case .missingCredential, .rejectedCredential:
            return true
        case .refusal, .quotaExhausted, .transient:
            return false
        }
    }

    /// The badge title for this failure.
    func statusTitle(for provider: AIProvider) -> String {
        switch self {
        case .missingCredential:
            return AppError.missingAPIKey.statusTitle(for: provider)
        case .rejectedCredential:
            return AppError.invalidAPIKey.statusTitle(for: provider)
        case .refusal:
            return AppError.providerRefusedRequest("").statusTitle(for: provider)
        case .quotaExhausted:
            return AppError.providerQuotaExhausted.statusTitle(for: provider)
        case .transient:
            return AppError.networkFailure.statusTitle(for: provider)
        }
    }

    /// The headline for this failure.
    func recoveryHeadline(for provider: AIProvider) -> String {
        switch self {
        case .missingCredential:
            return AppError.missingAPIKey.recoveryHeadline(for: provider) ?? ""
        case .rejectedCredential:
            return AppError.invalidAPIKey.recoveryHeadline(for: provider) ?? ""
        case .refusal:
            return AppError.providerRefusedRequest("").recoveryHeadline(for: provider) ?? ""
        case .quotaExhausted:
            return AppError.providerQuotaExhausted.recoveryHeadline(for: provider) ?? ""
        case .transient:
            return AppError.networkFailure.recoveryHeadline(for: provider) ?? ""
        }
    }

    /// The text of the menu bar's recovery card.
    func cardText(for provider: AIProvider) -> String {
        switch self {
        case .missingCredential, .rejectedCredential:
            return provider.requiresAPIKey
                ? "Open Settings to add or replace your \(provider.displayName) API key. SureForge Capture stores it in your macOS Keychain when available."
                : "Open Settings to confirm the \(provider.displayName) server and base URL. SureForge Capture keeps this local provider setup on this Mac."
        case .refusal:
            return "\(provider.displayName) refused the request. Check the region, the model and the organisation."
        case .quotaExhausted:
            return "Your \(provider.displayName) account has no credits left. Add credits, then retry."
        case .transient:
            return "SureForge Capture could not reach \(provider.displayName). Check the connection and try again."
        }
    }

    /// What the person has to do before the saved recordings can be
    /// transcribed again.
    func retryAdvice(for provider: AIProvider) -> String {
        switch self {
        case .missingCredential, .rejectedCredential:
            return provider.requiresAPIKey
                ? "Open the latest one to retry after fixing your \(provider.displayName) API key."
                : "Open the latest one to retry after fixing your \(provider.displayName) setup."
        case .refusal:
            // A refusal is not the key's fault: the region, the model or the
            // organisation may be. The advice never says to replace the key.
            return "Open the latest one to retry after checking your \(provider.displayName) setup."
        case .quotaExhausted:
            return "Open the latest one to retry after adding credits to your \(provider.displayName) account."
        case .transient:
            return "Open the latest one to retry."
        }
    }

    /// What the person has to do before a saved session can be transcribed
    /// again.
    func savedSessionAdvice(for provider: AIProvider) -> String {
        switch self {
        case .missingCredential, .rejectedCredential:
            return provider.requiresAPIKey
                ? "Restore or replace your \(provider.displayName) API key in Settings if needed, then retry the saved session."
                : "Confirm the \(provider.displayName) setup in Settings if needed, then retry the saved session."
        case .refusal:
            return "Check the \(provider.displayName) setup in Settings if needed, then retry the saved session."
        case .quotaExhausted:
            return "Add credits to your \(provider.displayName) account if needed, then retry the saved session."
        case .transient:
            return "Retry the saved session when the connection is back."
        }
    }

    /// The main button: where the person goes to fix the provider.
    ///
    /// The AI Engines pane is the only pane that holds the credential, the
    /// model and the endpoint, so it is the only destination here.
    func mainAction(facts: ProviderFailureGuidance.Facts) -> ProviderFailureGuidance.Action? {
        if needsProviderSetup {
            return ProviderFailureGuidance.Action.openSettings(SettingsPaneRequest.aiEngines)
        }

        if !facts.credentialSavedNow {
            // Without a credential nothing can be transcribed or extracted, so
            // the person still has to find a way to Settings even when the
            // failure is about something else.
            return ProviderFailureGuidance.Action.openSettings(SettingsPaneRequest.aiEngines)
        }

        return nil
    }

    /// The second button: what else the person can do.
    ///
    /// A retry needs a credential: without one nothing can be transcribed or
    /// extracted, so the person is sent to Settings instead (#1504).
    func secondAction(facts: ProviderFailureGuidance.Facts) -> ProviderFailureGuidance.Action? {
        if facts.credentialSavedNow {
            return ProviderFailureGuidance.Action.retry
        }

        return nil
    }
}
