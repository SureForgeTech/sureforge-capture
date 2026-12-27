import SwiftUI

/// What has to be fixed before the preserved recordings can be transcribed
/// again, and whether the person has to go to the provider settings for it
/// (#1504).
///
/// The saved reason says what the failure *was*. A refusal is not always the
/// key's fault — the region may be unsupported, the organisation may not have
/// access to the model, or the organisation may forbid the request — so a
/// refusal has its own case and never says that the key is wrong.
enum PendingTranscriptionRecovery: Equatable {
    /// The credential is missing, invalid or revoked.
    case credential
    /// The provider refused the request, or the setup is wrong in another way.
    case providerSetup
    /// The account has no credits left.
    case credits
    /// A connection problem or a rate limit: trying again can work.
    case retry

    /// Whether the person has to open the provider settings to fix this.
    var needsProviderSettings: Bool {
        switch self {
        case .credential, .providerSetup:
            return true
        case .credits, .retry:
            return false
        }
    }
}

struct PendingTranscriptionBanner: View {
    let count: Int
    let failureReasons: [PendingTranscriptionFailureReason]
    /// Whether a usable provider credential is available right now.
    let keyMissingNow: Bool
    let provider: AIProvider
    let openLatest: () -> Void
    let openSettings: () -> Void

    /// What the person has to fix before these recordings can be transcribed
    /// again (#1504).
    ///
    /// Decided from the saved failure reasons and from whether a credential is
    /// available right now. The saved reason says what the failure *was*: a
    /// refused key is still saved, so the old rule (which asked only whether
    /// a key was in the keychain right now) hid the Settings button exactly
    /// when it was needed; and a recording that failed for another reason must
    /// not be sent to Settings merely because the credential is gone.
    ///
    /// The key that is saved right now decides one thing only: without a
    /// credential nothing can be transcribed, so the credential is what has to
    /// be fixed first.
    nonisolated static func recovery(
        for reasons: [PendingTranscriptionFailureReason],
        keyMissingNow: Bool
    ) -> PendingTranscriptionRecovery {
        if keyMissingNow {
            return .credential
        }

        if reasons.contains(.providerSetup) {
            // The provider refused the request. That is not always the key's
            // fault, so the person is sent to the provider setup and is never
            // told to replace a key that works.
            return .providerSetup
        }

        if reasons.contains(.missingAPIKey)
            || reasons.contains(.invalidAPIKey)
            || reasons.contains(.revokedAPIKey) {
            return .credential
        }

        if reasons.contains(.providerQuotaExhausted) {
            return .credits
        }

        return .retry
    }

    private var recovery: PendingTranscriptionRecovery {
        Self.recovery(for: failureReasons, keyMissingNow: keyMissingNow)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: "arrow.clockwise.circle")
                .font(.subheadline.weight(.semibold))

            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Open Latest Retry Needed Session") {
                    openLatest()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if recovery.needsProviderSettings {
                    Button("Open Settings") {
                        openSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.yellow.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var title: String {
        if count == 1 {
            return "1 session needs transcription retry"
        }

        return "\(count) sessions need transcription retry"
    }

    private var message: String {
        let lead = "These sessions were recorded successfully and kept in the library because transcription could not finish. "

        switch recovery {
        case .credential:
            if provider.requiresAPIKey {
                return lead + "Open the latest one to retry after fixing your \(provider.displayName) API key."
            }

            return lead + "Open the latest one to retry after fixing the \(provider.displayName) setup."
        case .providerSetup:
            // A refusal is not the key's fault: the region, the model or the
            // organisation may be. The message says to check the setup, never
            // that the key is wrong.
            return lead + "Open the latest one to retry after checking the \(provider.displayName) setup."
        case .credits:
            return lead + "Open the latest one to retry after adding credits to your \(provider.displayName) account."
        case .retry:
            return lead + "Open the latest one to retry."
        }
    }
}

/// The buttons the issue-extraction failure notice offers, in the order it
/// shows them (#1504).
enum IssueExtractionFailureAction: String, Hashable {
    /// Opens the AI Engines pane, where the provider credential is.
    case openSettings
    /// Runs issue extraction for this session again.
    case retryIssueExtraction
}

/// Shown at the top of a session whose transcript is ready while its issue extraction failed (#1481).
struct IssueExtractionFailureNotice: View {
    let session: TranscriptSession
    @ObservedObject var appState: AppState

    /// The buttons the notice offers, decided from the saved failure reason
    /// and from whether a credential is available right now (#1504).
    ///
    /// The reason says what the failure *was*. A provider that refused the
    /// credential — an invalid, revoked, or not-permitted key — or no
    /// credential at all cannot be fixed by running the same request again, so
    /// those failures lead to the AI Engines pane first and keep the retry as
    /// the second button. Every other failure keeps the retry alone.
    ///
    /// The key that is saved right now decides one thing only: whether a
    /// retry can work at all. A revoked key is still saved, so the old rule
    /// (which asked only whether a key was present) hid the Settings button
    /// exactly when it was needed. But a session that failed for another
    /// reason, with no credential saved right now, must still lead somewhere:
    /// a retry without a credential cannot succeed, so it must not be the
    /// only button the person is left with — the Settings button comes
    /// instead.
    nonisolated static func actions(
        for reason: IssueExtractionFailureReason,
        keyMissingNow: Bool
    ) -> [IssueExtractionFailureAction] {
        if reason == .providerSetup {
            return [.openSettings, .retryIssueExtraction]
        }

        if keyMissingNow {
            // Nothing can be extracted without a credential, so the retry
            // cannot work. The person still has to find a way to Settings.
            return [.openSettings]
        }

        return [.retryIssueExtraction]
    }

    var body: some View {
        if !session.requiresTranscriptionRetry, let failure = session.issueExtractionFailure {
            HStack(alignment: .center, spacing: 10) {
                Label(failure.statusMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("issue-extraction-failure")

                Spacer()

                let actions = Self.actions(
                    for: failure.reason,
                    keyMissingNow: appState.needsAPIKeySetup
                )

                if actions.contains(.openSettings) {
                    Button("Open Settings") {
                        appState.openSettings(onSection: .aiEngines)
                    }
                    .accessibilityHint("Opens the AI Engines pane, where the provider key is.")
                }

                if actions.contains(.retryIssueExtraction) {
                    Button(isExtracting ? "Extracting Issues..." : "Retry Issue Extraction") {
                        appState.selectedTranscriptID = session.id
                        Task {
                            await appState.extractIssuesForDisplayedTranscript(expecting: session.id)
                        }
                    }
                    .disabled(isExtracting)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var isExtracting: Bool {
        appState.isExtractingIssues(for: session)
    }
}

struct TranscriptQualityFindingsView: View {
    let findings: [TranscriptQualityFinding]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(findings) { finding in
                Label(finding.message, systemImage: icon(for: finding))
                    .font(.subheadline)
                    .foregroundStyle(finding.severity == .error ? .red : .orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func icon(for finding: TranscriptQualityFinding) -> String {
        switch finding.kind {
        case .repeatedText:
            return "repeat"
        case .boilerplateText:
            return "text.quote"
        case .unexpectedLanguageScript:
            return "globe.asia.australia"
        case .abruptEnding:
            return "text.badge.exclamationmark"
        case .shortTranscript:
            return "text.magnifyingglass"
        }
    }
}
