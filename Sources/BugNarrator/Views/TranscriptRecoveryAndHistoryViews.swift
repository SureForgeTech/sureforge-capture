import SwiftUI

struct PendingTranscriptionBanner: View {
    let count: Int
    let requiresProviderSetup: Bool
    let provider: AIProvider
    let openLatest: () -> Void
    let openSettings: () -> Void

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

/// Shown at the top of a session whose transcript is ready while its issue extraction failed (#1481).
struct IssueExtractionFailureNotice: View {
    let session: TranscriptSession
    @ObservedObject var appState: AppState

    var body: some View {
        if !session.requiresTranscriptionRetry, let failure = session.issueExtractionFailure {
            HStack(alignment: .center, spacing: 10) {
                Label(failure.statusMessage, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("issue-extraction-failure")

                Spacer()

                // A saved key can still be one the provider rejects.
                if appState.needsAPIKeySetup || failure.reason == .providerSetup {
                    Button("Open Settings") {
                        appState.openSettings()
                    }
                }
                if !appState.needsAPIKeySetup {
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
