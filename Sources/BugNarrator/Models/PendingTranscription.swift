import Foundation

enum PendingTranscriptionFailureReason: String, Codable, Equatable {
    case missingAPIKey
    case providerSetup
    case invalidAPIKey
    case revokedAPIKey
    case networkTimeout
    case networkFailure
    case rateLimited
    case providerQuotaExhausted
    case providerRejected
    case transcriptionFailure
    case emptyTranscript
    case crashRecovery

    init?(appError: AppError) {
        switch appError {
        case .missingAPIKey:
            self = .missingAPIKey
        case .invalidAPIKey:
            self = .invalidAPIKey
        case .revokedAPIKey:
            self = .revokedAPIKey
        case .networkTimeout:
            self = .networkTimeout
        case .networkFailure:
            self = .networkFailure
        case .rateLimited:
            self = .rateLimited
        case .providerQuotaExhausted:
            // Must stay mapped. Before #958 a spent account surfaced as
            // .rateLimited, which preserved the recording as a retryable
            // pending transcription. Letting the new case fall through to
            // `default: return nil` would silently stop preserving a first-run
            // user's first recording — a worse outcome than the bug being fixed.
            self = .providerQuotaExhausted
        case .openAIRequestRejected:
            self = .providerRejected
        case .providerRefusedRequest:
            // The request cannot be retried as it is: the model the account
            // may use is chosen in the provider settings (#1504).
            self = .providerSetup
        case .emptyTranscript:
            self = .emptyTranscript
        default:
            return nil
        }
    }

    func retryMessage(for provider: AIProvider) -> String {
        switch self {
        case .missingAPIKey:
            if provider.requiresAPIKey {
                return "Recording saved locally. Add your \(provider.displayName) API key in Settings, then retry transcription from this session."
            }
            return "Recording saved locally. Open Settings, confirm the \(provider.displayName) server setup, then retry transcription from this session."
        case .providerSetup:
            return "Recording saved locally. Finish the \(provider.displayName) setup in Settings, then retry transcription from this session."
        case .invalidAPIKey:
            if provider.requiresAPIKey {
                return "Recording saved locally. Replace the rejected \(provider.displayName) API key in Settings, then retry transcription from this session."
            }
            return "Recording saved locally. Open Settings, repair the \(provider.displayName) connection, then retry transcription from this session."
        case .revokedAPIKey:
            if provider.requiresAPIKey {
                return "Recording saved locally. Add a new \(provider.displayName) API key in Settings, then retry transcription from this session."
            }
            return "Recording saved locally. Open Settings, refresh the \(provider.displayName) configuration, then retry transcription from this session."
        case .networkTimeout:
            if provider == .parakeetLocal {
                return "Recording saved locally. The local transcription server did not respond. Start it, then retry transcription from this session."
            }
            return "Recording saved locally. The \(provider.displayName) request timed out, so retry transcription from this session when the connection is stable."
        case .networkFailure:
            if provider == .parakeetLocal {
                return "Recording saved locally. The local transcription server is not running. Start it, then retry transcription from this session."
            }
            return "Recording saved locally. SureForge Capture could not reach \(provider.displayName), so retry transcription from this session when the connection is available."
        case .rateLimited:
            return "Recording saved locally. \(provider.displayName) rate limited the request, so wait a moment and retry transcription from this session."
        case .providerQuotaExhausted:
            return "Recording saved locally. Your \(provider.displayName) account has no credits left — add credits, then retry transcription from this session."
        case .providerRejected:
            return "Recording saved locally. \(provider.displayName) rejected the transcription request, so review settings or retry from this session."
        case .transcriptionFailure:
            return "Recording saved locally. Transcription failed, so retry transcription from this session."
        case .emptyTranscript:
            return "Recording saved locally. Transcription returned empty text, so retry transcription from this session."
        case .crashRecovery:
            return "This older unexpected-quit recovery item is no longer supported. Delete it and start a new recording."
        }
    }

    func recoveryMessage(for provider: AIProvider) -> String {
        retryMessage(for: provider)
    }

    var recoveryMessage: String {
        retryMessage(for: .openAI)
    }

    /// The error to show while the failure is live.
    ///
    /// Only the kind of failure is saved, but a refusal carries the provider's
    /// own reason, and every surface shows it while the app still has it
    /// (#1504).
    func liveAppError(for error: Error?) -> AppError {
        if self == .providerSetup, let refusal = error as? AppError, case .providerRefusedRequest = refusal {
            return refusal
        }

        return appError
    }

    /// The message to show while the failure is live: a refusal says what the
    /// provider answered, and that the recording is kept (#1504).
    func liveStatusMessage(for error: AppError, provider: AIProvider) -> String {
        if case .providerRefusedRequest = error {
            return "Recording saved locally. \(error.userMessage(for: provider))"
        }

        return retryMessage(for: provider)
    }

    var appError: AppError {
        switch self {
        case .missingAPIKey:
            return .missingAPIKey
        case .providerSetup:
            return .transcriptionFailure("The preserved recording is waiting for AI provider setup.")
        case .invalidAPIKey:
            return .invalidAPIKey
        case .revokedAPIKey:
            return .revokedAPIKey
        case .networkTimeout:
            return .networkTimeout
        case .networkFailure:
            return .networkFailure
        case .rateLimited:
            return .rateLimited(retryAfter: nil)
        case .providerQuotaExhausted:
            return .providerQuotaExhausted
        case .providerRejected:
            return .openAIRequestRejected("The preserved recording is waiting for transcription retry.")
        case .transcriptionFailure:
            return .transcriptionFailure("The preserved recording is waiting for transcription retry.")
        case .emptyTranscript:
            return .emptyTranscript
        case .crashRecovery:
            return .transcriptionFailure("Unexpected-quit recording recovery is no longer supported.")
        }
    }
}

struct PendingTranscription: Codable, Equatable {
    let audioFileName: String
    var failureReason: PendingTranscriptionFailureReason
    var preservedAt: Date
    var recoveredSourceFileName: String?
    var attemptCount: Int

    init(
        audioFileName: String,
        failureReason: PendingTranscriptionFailureReason,
        preservedAt: Date,
        recoveredSourceFileName: String? = nil,
        attemptCount: Int = 0
    ) {
        self.audioFileName = audioFileName
        self.failureReason = failureReason
        self.preservedAt = preservedAt
        self.recoveredSourceFileName = recoveredSourceFileName
        self.attemptCount = attemptCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        audioFileName = try container.decode(String.self, forKey: .audioFileName)
        failureReason = try container.decode(PendingTranscriptionFailureReason.self, forKey: .failureReason)
        preservedAt = try container.decode(Date.self, forKey: .preservedAt)
        recoveredSourceFileName = try container.decodeIfPresent(String.self, forKey: .recoveredSourceFileName)
        attemptCount = try container.decodeIfPresent(Int.self, forKey: .attemptCount) ?? 0
    }
}
