import SwiftUI

struct PendingTranscriptionBanner: View {
    let count: Int
    let failureReasons: [PendingTranscriptionFailureReason]
    let provider: AIProvider
    let openLatest: () -> Void
    let openSettings: () -> Void

    /// Whether these recordings failed for a reason only the provider setup can
    /// fix (#1504).
    ///
    /// Decided from the saved failure reasons, not from whether a key happens
    /// to be in the keychain right now. A refused key is still saved, so the
    /// old rule hid the Settings button exactly when it was needed; and a
    /// recording that failed for another reason must not send the user to
    /// Settings just because they have no key.
    nonisolated static func needsProviderSetup(for reasons: [PendingTranscriptionFailureReason]) -> Bool {
        reasons.contains { reason in
            reason == .missingAPIKey
                || reason == .invalidAPIKey
                || reason == .revokedAPIKey
                || reason == .providerSetup
        }
    }

    private var requiresProviderSetup: Bool {
        Self.needsProviderSetup(for: failureReasons)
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

                if requiresProviderSetup {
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
        if provider.requiresAPIKey {
            return "These sessions were recorded successfully and kept in the library because transcription could not finish. Open the latest one to retry after fixing your \(provider.displayName) API key."
        }

        return "These sessions were recorded successfully and kept in the library because transcription could not finish. Open the latest one to retry after fixing the \(provider.displayName) setup."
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
