import Foundation
@testable import BugNarrator

actor MockIssueExtractionService: IssueExtracting {
    var result = IssueExtractionResult(summary: "", issues: [])
    var error: Error?

    func setResult(_ result: IssueExtractionResult) {
        self.result = result
        error = nil
    }

    func setError(_ error: Error) {
        self.error = error
    }

    func extractIssues(
        from reviewSession: TranscriptSession,
        apiKey: String,
        model: String,
        apiBaseURL: URL,
        includeScreenshots: Bool,
        capabilities: IssueExtractionCapabilities
    ) async throws -> IssueExtractionResult {
        if let error { throw error }
        return result
    }
}

actor MockExportService: IssueExporting {
    var gitHubResults: [ExportResult] = []
    var jiraResults: [ExportResult] = []
    var gitHubReview: IssueExportReview?
    var jiraReview: IssueExportReview?
    var exportReceipts: [ExportReceipt] = []
    var gitHubError: Error?
    /// Fails only the export itself, after the review was prepared.
    var gitHubExportError: Error?
    var jiraError: Error?
    var gitHubRepositories: [GitHubRepositoryOption] = []
    var jiraProjects: [JiraProjectOption] = []
    var jiraIssueTypesByProjectKey: [String: [JiraIssueTypeOption]] = [:]
    var suspendJiraIssueTypeFetch = false

    private(set) var gitHubCallCount = 0
    private(set) var jiraCallCount = 0
    private(set) var gitHubReviewCallCount = 0
    private(set) var jiraReviewCallCount = 0
    private(set) var gitHubValidationCallCount = 0
    private(set) var jiraValidationCallCount = 0
    private(set) var gitHubRepositoryFetchCallCount = 0
    private(set) var jiraProjectFetchCallCount = 0
    private(set) var jiraIssueTypeFetchCallCount = 0
    private(set) var lastGitHubIssues: [ExtractedIssue] = []
    private(set) var lastJiraIssues: [ExtractedIssue] = []
    private(set) var gitHubReviewConfigurations: [GitHubExportConfiguration] = []
    private(set) var jiraReviewConfigurations: [JiraExportConfiguration] = []
    private(set) var gitHubExportConfigurations: [GitHubExportConfiguration] = []
    private(set) var jiraExportConfigurations: [JiraExportConfiguration] = []
    private(set) var duplicateTargets: [TrackerExportTarget] = []
    private var gitHubValidationError: Error?
    private var jiraValidationError: Error?
    private var gitHubRepositoriesError: Error?
    private var jiraProjectsError: Error?
    private var jiraIssueTypesError: Error?
    private var jiraIssueTypeFetchContinuations: [(projectKey: String, continuation: CheckedContinuation<[JiraIssueTypeOption], Error>)] = []

    func setGitHubResults(_ results: [ExportResult]) {
        gitHubResults = results
    }

    func setJiraResults(_ results: [ExportResult]) {
        jiraResults = results
    }

    func setGitHubError(_ error: Error?) {
        gitHubError = error
    }

    func setGitHubExportError(_ error: Error?) {
        gitHubExportError = error
    }

    func setJiraError(_ error: Error?) {
        jiraError = error
    }

    func setGitHubReview(_ review: IssueExportReview) {
        gitHubReview = review
    }

    func setJiraReview(_ review: IssueExportReview) {
        jiraReview = review
    }

    func setGitHubValidationError(_ error: Error?) {
        gitHubValidationError = error
    }

    func setJiraValidationError(_ error: Error?) {
        jiraValidationError = error
    }

    func setGitHubRepositories(_ repositories: [GitHubRepositoryOption]) {
        gitHubRepositories = repositories
    }

    func setExportReceipts(_ receipts: [ExportReceipt]) {
        exportReceipts = receipts
    }

    func setGitHubRepositoriesError(_ error: Error?) {
        gitHubRepositoriesError = error
    }

    func setJiraProjects(_ projects: [JiraProjectOption]) {
        jiraProjects = projects
    }

    func setJiraIssueTypes(_ issueTypes: [JiraIssueTypeOption], for projectKey: String) {
        jiraIssueTypesByProjectKey[projectKey] = issueTypes
    }

    func setJiraProjectsError(_ error: Error?) {
        jiraProjectsError = error
    }

    func setJiraIssueTypesError(_ error: Error?) {
        jiraIssueTypesError = error
    }

    func setSuspendJiraIssueTypeFetch(_ shouldSuspend: Bool) {
        suspendJiraIssueTypeFetch = shouldSuspend
    }

    func jiraIssueTypeFetchCount() -> Int {
        jiraIssueTypeFetchCallCount
    }

    func fetchGitHubRepositories(
        token: String
    ) async throws -> [GitHubRepositoryOption] {
        gitHubRepositoryFetchCallCount += 1

        if let gitHubRepositoriesError {
            throw gitHubRepositoriesError
        }

        return gitHubRepositories
    }

    func fetchJiraProjects(
        _ configuration: JiraConnectionConfiguration
    ) async throws -> [JiraProjectOption] {
        jiraProjectFetchCallCount += 1

        if let jiraProjectsError {
            throw jiraProjectsError
        }

        return jiraProjects
    }

    func fetchJiraIssueTypes(
        for projectKey: String,
        projectID: String?,
        configuration: JiraConnectionConfiguration
    ) async throws -> [JiraIssueTypeOption] {
        jiraIssueTypeFetchCallCount += 1

        if suspendJiraIssueTypeFetch {
            return try await withCheckedThrowingContinuation { continuation in
                jiraIssueTypeFetchContinuations.append((projectKey: projectKey, continuation: continuation))
            }
        }

        if let jiraIssueTypesError {
            throw jiraIssueTypesError
        }

        return jiraIssueTypesByProjectKey[projectKey] ?? []
    }

    func resumeJiraIssueTypeFetch(
        for projectKey: String,
        with result: Result<[JiraIssueTypeOption], Error>
    ) {
        guard let index = jiraIssueTypeFetchContinuations.firstIndex(where: { $0.projectKey == projectKey }) else {
            return
        }

        let continuation = jiraIssueTypeFetchContinuations.remove(at: index).continuation
        switch result {
        case .success(let issueTypes):
            continuation.resume(returning: issueTypes)
        case .failure(let error):
            continuation.resume(throwing: error)
        }
    }

    func validateGitHubConfiguration(
        _ configuration: GitHubExportConfiguration
    ) async throws {
        gitHubValidationCallCount += 1

        if let gitHubValidationError {
            throw gitHubValidationError
        }
    }

    func validateJiraConfiguration(
        _ configuration: JiraExportConfiguration
    ) async throws {
        jiraValidationCallCount += 1

        if let jiraValidationError {
            throw jiraValidationError
        }
    }

    func prepareGitHubExportReview(
        issues: [ExtractedIssue],
        session: TranscriptSession,
        configuration: GitHubExportConfiguration,
        apiKey: String,
        model: String,
        apiBaseURL: URL
    ) async throws -> IssueExportReview {
        gitHubReviewCallCount += 1
        gitHubReviewConfigurations.append(configuration)

        if let gitHubError {
            throw gitHubError
        }

        return gitHubReview ?? IssueExportReview(
            destination: .github,
            sessionID: session.id,
            items: issues.map { IssueExportReviewItem(issue: $0, matches: []) }
        )
    }

    func prepareJiraExportReview(
        issues: [ExtractedIssue],
        session: TranscriptSession,
        configuration: JiraExportConfiguration,
        apiKey: String,
        model: String,
        apiBaseURL: URL
    ) async throws -> IssueExportReview {
        jiraReviewCallCount += 1
        jiraReviewConfigurations.append(configuration)

        if let jiraError {
            throw jiraError
        }

        return jiraReview ?? IssueExportReview(
            destination: .jira,
            sessionID: session.id,
            items: issues.map { IssueExportReviewItem(issue: $0, matches: []) }
        )
    }

    func exportToGitHub(
        issues: [ExtractedIssue],
        session: TranscriptSession,
        configuration: GitHubExportConfiguration
    ) async throws -> [ExportResult] {
        gitHubCallCount += 1
        lastGitHubIssues = issues
        gitHubExportConfigurations.append(configuration)

        if let error = gitHubExportError ?? gitHubError {
            throw error
        }

        return gitHubResults
    }

    func exportToJira(
        issues: [ExtractedIssue],
        session: TranscriptSession,
        configuration: JiraExportConfiguration
    ) async throws -> [ExportResult] {
        jiraCallCount += 1
        lastJiraIssues = issues
        jiraExportConfigurations.append(configuration)

        if let jiraError {
            throw jiraError
        }

        return jiraResults
    }

    func exportHistory() async throws -> [ExportReceipt] {
        exportReceipts
    }

    func markOpenExports(asDuplicateOf match: ExportResult, target: TrackerExportTarget) async throws {
        duplicateTargets.append(target)
    }
}

/// In-memory `ExportReceiptStoring` for tests that need to drive the receipt
/// lifecycle — e.g. seeding a `.pending` receipt to exercise the reconcile
/// path — without the file-backed production store. Records `markSucceeded`
/// calls so a test can assert reconciliation occurred.
actor StubExportReceiptStore: ExportReceiptStoring {
    private(set) var receipts: [String: ExportReceipt] = [:]
    private(set) var markSucceededCalls: [(fingerprint: String, remoteIdentifier: String)] = []

    func seedPending(
        fingerprint: String,
        sourceIssueID: UUID,
        destination: ExportDestination,
        targetIdentity: String
    ) {
        receipts[fingerprint] = ExportReceipt(
            fingerprint: fingerprint,
            sourceIssueID: sourceIssueID,
            destination: destination,
            targetIdentity: targetIdentity,
            state: .pending,
            remoteIdentifier: nil,
            remoteURL: nil,
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }

    func receipt(for fingerprint: String) async throws -> ExportReceipt? {
        receipts[fingerprint]
    }

    func allReceipts() async throws -> [ExportReceipt] {
        Array(receipts.values)
    }

    func markPending(
        fingerprint: String,
        sourceIssueID: UUID,
        destination: ExportDestination,
        targetIdentity: String,
        targetName: String?,
        server: String?
    ) async throws {
        receipts[fingerprint] = ExportReceipt(
            fingerprint: fingerprint,
            sourceIssueID: sourceIssueID,
            destination: destination,
            targetIdentity: targetIdentity,
            state: .pending,
            remoteIdentifier: nil,
            remoteURL: nil,
            updatedAt: Date(timeIntervalSince1970: 0),
            targetName: targetName,
            server: server
        )
    }

    func markSucceeded(
        fingerprint: String,
        sourceIssueID: UUID,
        destination: ExportDestination,
        targetIdentity: String,
        remoteIdentifier: String,
        remoteURL: URL?
    ) async throws {
        markSucceededCalls.append((fingerprint, remoteIdentifier))
        receipts[fingerprint] = ExportReceipt(
            fingerprint: fingerprint,
            sourceIssueID: sourceIssueID,
            destination: destination,
            targetIdentity: targetIdentity,
            state: .succeeded,
            remoteIdentifier: remoteIdentifier,
            remoteURL: remoteURL,
            updatedAt: Date(timeIntervalSince1970: 0),
            targetName: receipts[fingerprint]?.targetName
        )
    }

    func markRefused(for fingerprint: String) async throws {
        guard receipts[fingerprint]?.state == .pending else {
            return
        }
        receipts[fingerprint]?.wasRefused = true
    }

    func markDuplicate(for fingerprint: String, of match: ExportResult) async throws {
        guard receipts[fingerprint]?.state == .pending else {
            return
        }
        receipts[fingerprint]?.matchedIdentifier = match.remoteIdentifier
        receipts[fingerprint]?.matchedURL = match.remoteURL
    }
}

/// Answers GitHub and Jira for `makeMockURLSession()`. Only a search for the export
/// whose fingerprint has `existingFingerprint` in it finds an issue.
final class FakeTracker: @unchecked Sendable {
    private let lock = NSLock()
    private let existingFingerprint: String?
    private var refusesCreates = false
    private var created = 0

    init(existingFingerprint: String? = nil) {
        self.existingFingerprint = existingFingerprint
        MockURLProtocol.requestHandler = { request in try self.answer(request) }
    }

    var createdCount: Int { lock.withLock { created } }

    func setRefusesCreates(_ refuses: Bool) {
        lock.withLock { refusesCreates = refuses }
    }

    private func answer(_ request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let url = request.url!
        var status = 200
        var body = #"{"items":[],"issues":[]}"#
        if url.path.contains("/search/") {
            let query = request.httpMethod == "POST"
                ? String(decoding: try requestBodyData(from: request), as: UTF8.self)
                : url.query ?? ""
            if let existingFingerprint, query.contains(existingFingerprint) {
                body = #"{"items":[{"number":77,"title":"Sent before","html_url":"https://github.com/acme/app/issues/77"}],"#
                    + #""issues":[{"key":"FM-77","fields":{"summary":"Sent before"}}]}"#
            }
        } else if lock.withLock({ refusesCreates }) {
            status = 422
            body = #"{"message":"refused"}"#
        } else {
            lock.withLock { created += 1 }
            status = 201
            body = #"{"id":"1","number":88,"html_url":"https://github.com/acme/app/issues/88","key":"FM-88"}"#
        }
        return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
    }
}

/// Jira servers that are told apart by host and port. Each keeps its own issues, and finds one by
/// the marker it was created with.
final class FakeJiraServers: @unchecked Sendable {
    private let lock = NSLock()
    private var markers: [String: [String]] = [:]
    private var searches = 0
    private var silentServer: String?

    init() {
        MockURLProtocol.requestHandler = { request in try self.answer(request) }
    }

    var createCounts: [String: Int] { lock.withLock { markers.mapValues(\.count) } }
    var searchCount: Int { lock.withLock { searches } }

    /// This server still creates the issue, but gives no clear reply and cannot be searched.
    func setSilentServer(_ server: String?) {
        lock.withLock { silentServer = server }
    }

    private func answer(_ request: URLRequest) throws -> (HTTPURLResponse, Data) {
        let url = request.url!
        let server = "\(url.host ?? "")\(url.port.map { ":\($0)" } ?? "")"
        let sent = String(decoding: try requestBodyData(from: request), as: UTF8.self)
        let marker = sent.range(of: "bnexp-[0-9a-f]{16}", options: .regularExpression).map { String(sent[$0]) } ?? ""
        let status = lock.withLock { silentServer == server ? 503 : 200 }
        let body: String = lock.withLock {
            if url.path.contains("/search/") {
                searches += 1
                guard let index = markers[server]?.firstIndex(of: marker) else {
                    return #"{"issues":[]}"#
                }
                return #"{"issues":[{"key":"FM-\#(index + 1)","fields":{"summary":"Sent before"}}]}"#
            }
            markers[server, default: []].append(marker)
            return #"{"id":"1","key":"FM-\#(markers[server]?.count ?? 0)"}"#
        }
        return (HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
    }
}
