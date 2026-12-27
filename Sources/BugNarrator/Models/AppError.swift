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
