import CoreGraphics

enum MenuBarStatusRecoveryAction: Equatable {
    case none
    case microphone
    case screenRecording
    case systemAudio
    case providerSettings
    /// The provider refused the request. Not the key's fault: the region, the
    /// model or the organisation may be (#1504).
    case providerRefusal
    case exportConfiguration
    case storage
}

struct MenuBarStatusPresentation: Equatable {
    let preferredWidth: CGFloat
    let recoveryAction: MenuBarStatusRecoveryAction

    init(status: AppStatus, currentError: AppError?) {
        self.recoveryAction = Self.recoveryAction(for: currentError)
        self.preferredWidth = Self.preferredWidth(for: status, currentError: currentError)
    }

    private static func recoveryAction(for currentError: AppError?) -> MenuBarStatusRecoveryAction {
        switch currentError {
        case .microphonePermissionDenied, .microphonePermissionRestricted, .microphoneUnavailable:
            return .microphone
        case .screenRecordingPermissionDenied:
            return .screenRecording
        case .systemAudioFeatureDisabled, .systemAudioConsentRequired, .systemAudioUnavailable:
            return .systemAudio
        case .exportConfigurationMissing, .exportConfigurationIncompatible:
            return .exportConfiguration
        case .storageFailure:
            return .storage
        default:
            break
        }

        // The provider failures come from the one table, so this surface and
        // the recording panel cannot disagree about them (#1504).
        guard let failure = currentError.flatMap({ ProviderFailureGuidance.failure(forError: $0) }) else {
            return .none
        }

        switch failure {
        case .missingCredential, .rejectedCredential:
            return .providerSettings
        case .refusal:
            // A refusal is not the key's fault, so it must not be shown as a
            // key problem (#1504).
            return .providerRefusal
        case .quotaExhausted, .transient:
            return .none
        }
    }

    private static func preferredWidth(for status: AppStatus, currentError: AppError?) -> CGFloat {
        if recoveryAction(for: currentError) != .none {
            return 420
        }

        if let detail = status.detail, detail.count > 85 || status.phase == .transcribing {
            return 390
        }

        return 340
    }
}
