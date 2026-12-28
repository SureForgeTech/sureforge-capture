import Foundation

extension GitHubExportProvider {
    func export(
        issues: [ExtractedIssue],
        session reviewSession: TranscriptSession,
        configuration: GitHubExportConfiguration
    ) async throws -> [ExportResult] {
        guard configuration.isComplete else {
            throw AppError.exportConfigurationMissing(
                "GitHub export requires a personal access token, repository owner, and repository name."
            )
        }

        logger.info(
            "github_export_requested",
            "Exporting selected issues to GitHub.",
            metadata: [
                "issue_count": "\(issues.count)",
                "repository": "\(configuration.owner)/\(configuration.repository)",
                "session_id": reviewSession.id.uuidString
            ]
        )

        let target = configuration.exportTarget
        var results: [ExportResult] = []

        for issue in issues {
            // An earlier receipt keeps its key: the issue in the tracker carries it.
            let earlier = try await receiptStore.savedReceipts(for: issue.id, target: target).map(\.fingerprint)
            let fingerprint = earlier.first ?? TrackerExportFingerprint.make(
                destination: .github,
                targetIdentity: configuration.targetIdentity,
                sessionID: reviewSession.id,
                issueID: issue.id
            )

            if let existingResult = try await existingExportResult(
                fingerprints: earlier.isEmpty ? [fingerprint] : earlier,
                sourceIssueID: issue.id,
                configuration: configuration
            ) {
                try await receiptStore.confirmOpenReceipts(as: existingResult, target: target)
                results.append(existingResult)
                continue
            }

            // Built first: a failure here sent nothing, so it must not leave a receipt.
            let request = try makeURLRequest(
                issue: issue,
                session: reviewSession,
                configuration: configuration,
                exportFingerprint: fingerprint
            )
            let mayAlreadyExist = try await receiptStore.receipt(for: fingerprint)?.mayHaveCreatedIssue == true
            try await receiptStore.markPending(
                fingerprint: fingerprint,
                sourceIssueID: issue.id,
                destination: .github,
                targetIdentity: configuration.targetIdentity,
                targetName: target.name,
                server: nil
            )

            let result = try await createWithRetry(
                issue: issue,
                fingerprint: fingerprint,
                request: request,
                configuration: configuration,
                successfulCount: results.count,
                mayAlreadyExist: mayAlreadyExist
            )
            try await receiptStore.confirmOpenReceipts(as: result, target: target)
            results.append(result)
        }

        logger.info(
            "github_export_completed",
            "Finished exporting issues to GitHub.",
            metadata: [
                "issue_count": "\(results.count)",
                "repository": "\(configuration.owner)/\(configuration.repository)"
            ]
        )
        return results
    }

    func makeURLRequest(
        issue: ExtractedIssue,
        session reviewSession: TranscriptSession,
        configuration: GitHubExportConfiguration,
        exportFingerprint: String? = nil
    ) throws -> URLRequest {
        let endpoint = issueEndpoint(configuration: configuration)

        var request = authenticatedRequest(
            url: endpoint,
            httpMethod: "POST",
            token: configuration.token,
            includesJSONContentType: true
        )
        request.httpBody = try JSONEncoder().encode(
            GitHubIssueRequest(
                title: TrackerExportPayloadBudget.trackerTitle(issue.title, maxCharacters: TrackerExportPayloadBudget.gitHubTitleLimit),
                body: try makeIssueBody(
                    issue: issue,
                    session: reviewSession,
                    exportFingerprint: exportFingerprint
                ),
                labels: configuration.labels.isEmpty ? nil : configuration.labels
            )
        )
        return request
    }

    /// Creates one issue with bounded retry. Transient failures (network / 5xx /
    /// 429) are retried with backoff, but ONLY after a marker reconciliation
    /// confirms the issue was not already created — so a created-but-unacked issue
    /// is never duplicated. The pending receipt is never removed; a confirmed
    /// permanent failure is noted on it.
    private static let retryContext = TrackerExportRetryContext(
        displayName: "GitHub",
        destination: .github,
        exportedLogEvent: "github_issue_exported",
        failedLogEvent: "github_export_failed",
        reconciliationFailedLogEvent: "github_export_reconciliation_failed"
    )

    private func createWithRetry(
        issue: ExtractedIssue,
        fingerprint: String,
        request: URLRequest,
        configuration: GitHubExportConfiguration,
        successfulCount: Int,
        mayAlreadyExist: Bool
    ) async throws -> ExportResult {
        try await TrackerExportSupport.runCreateWithRetry(
            issueID: issue.id,
            fingerprint: fingerprint,
            targetIdentity: configuration.targetIdentity,
            successfulCount: successfulCount,
            mayAlreadyExist: mayAlreadyExist,
            configuration: retryConfiguration,
            receiptStore: receiptStore,
            logger: logger,
            context: Self.retryContext,
            attemptCreate: { await self.attemptCreate(request, configuration: configuration) },
            reconcile: {
                try await self.reconcilePendingExport(
                    fingerprint: fingerprint,
                    sourceIssueID: issue.id,
                    configuration: configuration
                )
            }
        )
    }

    private func attemptCreate(
        _ request: URLRequest,
        configuration: GitHubExportConfiguration
    ) async -> ExportCreateOutcome {
        do {
            let (data, response) = try await BoundedHTTPResponseReader.data(for: request, using: session, delegate: SensitiveRequestRedirectPolicy.shared)
            guard let httpResponse = response as? HTTPURLResponse else {
                return .transient(.exportFailure("GitHub returned an invalid response."), retryAfterSeconds: nil)
            }

            guard (200...299).contains(httpResponse.statusCode) else {
                let retryAfter = TrackerExportSupport.retryAfterSeconds(from: httpResponse)
                let mapped = mapGitHubError(
                    statusCode: httpResponse.statusCode,
                    data: data,
                    configuration: configuration,
                    retryAfterSeconds: retryAfter
                )
                if httpResponse.statusCode == 403,
                   isRateLimit(statusCode: 403, data: data, retryAfterSeconds: retryAfter) {
                    // Not a refusal of this issue. GitHub asks for at least a minute, so
                    // unless it names a shorter wait, the next attempt is the user's.
                    return .transient(
                        mapped,
                        retryAfterSeconds: retryAfter ?? TrackerExportSupport.maximumAutomaticRetryDelaySeconds + 1
                    )
                }
                return TrackerExportSupport.isTransientStatus(httpResponse.statusCode)
                    ? .transient(mapped, retryAfterSeconds: retryAfter)
                    : .permanent(mapped)
            }

            do {
                let payload = try JSONDecoder().decode(GitHubIssueResponse.self, from: data)
                return .success(remoteIdentifier: "#\(payload.number)", remoteURL: payload.htmlURL)
            } catch {
                // A 2xx whose body we cannot read is a created-but-unacknowledged
                // issue: GitHub accepted the create, but we could not parse the
                // identifier. Treat it as ambiguous/transient — NOT permanent — so
                // the pending receipt is preserved and reconciliation-by-marker
                // resolves it, instead of noting a refusal for an issue
                // that exists.
                return .transient(.exportFailure("GitHub returned an unreadable response."), retryAfterSeconds: nil)
            }
        } catch {
            // Network/transport failure — retryable.
            let mapped = OpenAIErrorMapper.mapTransportError(error, fallback: AppError.exportFailure)
            return .transient(mapped, retryAfterSeconds: nil)
        }
    }
}
