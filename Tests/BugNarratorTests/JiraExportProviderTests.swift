import Foundation
import XCTest
@testable import BugNarrator

final class JiraExportProviderTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testAuthenticatedRequestRefusesPlaintextRemoteHost() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())

        // A remote plaintext host would put the email, the API token and the
        // issue content on the wire in the clear.
        do {
            _ = try await provider.authenticatedRequest(
                url: URL(string: "http://jira.example.com/rest/api/3/issue")!,
                httpMethod: "POST",
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                includesJSONContentType: true
            )
            XCTFail("expected a plaintext remote host to be refused")
        } catch let error as AppError {
            guard case .exportConfigurationIncompatible(let message) = error else {
                return XCTFail("expected an incompatible-configuration error, got \(error)")
            }
            XCTAssertTrue(message.contains("jira.example.com"))
        }

        // Remote HTTPS and local plaintext endpoints stay allowed.
        for allowed in [
            "https://acme.atlassian.net/rest/api/3/issue",
            "http://localhost:8080/rest/api/3/issue",
            "http://192.168.1.10/rest/api/3/issue"
        ] {
            let request = try await provider.authenticatedRequest(
                url: URL(string: allowed)!,
                httpMethod: "POST",
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                includesJSONContentType: true
            )
            XCTAssertEqual(request.url?.absoluteString, allowed)
        }
    }

    func testARedirectToAPlaintextRemoteHostIsRefused() throws {
        // The guard looks at the request the app builds. A redirect is a
        // second request it never sees, so the policy has to refuse it.
        XCTAssertFalse(
            JiraTransportRedirectPolicy.mayFollow(URL(string: "http://jira.example.com/rest/api/3/issue")),
            "A redirect to a plaintext remote host would put the credentials and the issue content in the clear."
        )
        XCTAssertTrue(JiraTransportRedirectPolicy.mayFollow(URL(string: "https://jira.example.com/rest/api/3/issue")))
        XCTAssertTrue(JiraTransportRedirectPolicy.mayFollow(URL(string: "http://localhost:8080/rest/api/3/issue")))
        XCTAssertTrue(JiraTransportRedirectPolicy.mayFollow(URL(string: "http://192.168.1.10/rest/api/3/issue")))
        XCTAssertTrue(JiraTransportRedirectPolicy.mayFollow(nil))
    }

    /// A redirect to a plaintext remote host is refused, and the reason is
    /// recorded so the error can say what would have happened.
    func testTheRefusalNamesTheReason() throws {
        // An https answer that redirects to the same host over http is a
        // plaintext redirect, not "another host".
        XCTAssertEqual(
            JiraTransportRedirectPolicy.refusal(
                for: URL(string: "http://jira.example.com/rest/api/3/issue"),
                from: URL(string: "https://jira.example.com/rest/api/3/issue")
            ),
            .plaintextRemoteHost
        )
        // A plaintext redirect to a different remote host is still the
        // plaintext reason.
        XCTAssertEqual(
            JiraTransportRedirectPolicy.refusal(
                for: URL(string: "http://other.example.com/rest/api/3/issue"),
                from: URL(string: "https://jira.example.com/rest/api/3/issue")
            ),
            .plaintextRemoteHost
        )
        // A redirect to a local plaintext address from an https origin leaves
        // the origin.
        XCTAssertEqual(
            JiraTransportRedirectPolicy.refusal(
                for: URL(string: "http://localhost:8080/rest/api/3/issue"),
                from: URL(string: "https://jira.example.com/rest/api/3/issue")
            ),
            .leavesTheOrigin
        )
        XCTAssertEqual(
            JiraTransportRedirectPolicy.refusal(
                for: URL(string: "http://jira.example.com/rest/api/3/issue"),
                from: URL(string: "http://jira.example.com/rest/api/3/issue")
            ),
            .plaintextRemoteHost
        )
        XCTAssertEqual(
            JiraTransportRedirectPolicy.refusal(
                for: URL(string: "https://other.example.com/rest/api/3/issue"),
                from: URL(string: "https://jira.example.com/rest/api/3/issue")
            ),
            .leavesTheOrigin
        )
        XCTAssertNil(
            JiraTransportRedirectPolicy.refusal(
                for: URL(string: "https://jira.example.com/rest/api/3/issue"),
                from: URL(string: "https://jira.example.com/rest/api/3/issue")
            )
        )
    }

    /// The refusal is logged without the path, query, fragment or userinfo of
    /// the redirect address: a login redirect can carry a secret in any of them.
    func testTheRefusalLogLineCarriesOnlySchemeHostAndPort() throws {
        let url = URL(string: "https://user:pa55w0rd-secret@login.example.com:8443/sso/path-secret?token=query-secret#fragment-secret")
        let message = JiraTransportRedirectPolicy.refusalLogMessage(for: url, refusal: .leavesTheOrigin)

        XCTAssertTrue(message.contains("https://login.example.com:8443"))
        for secret in ["pa55w0rd-secret", "user:", "path-secret", "query-secret", "fragment-secret", "token="] {
            XCTAssertFalse(message.contains(secret), "the log line must not contain \(secret): \(message)")
        }
        XCTAssertEqual(JiraTransportRedirectPolicy.loggableOrigin(nil), "unknown")
    }

    /// A redirect that leaves the origin the user configured would put the
    /// account email, the API token and the issue content in the hands of a
    /// host they never named - encrypted or not.
    func testARedirectThatLeavesTheConfiguredOriginIsRefused() throws {
        let original = URL(string: "https://jira.example.com/rest/api/3/issue")!

        XCTAssertFalse(
            JiraTransportRedirectPolicy.mayFollow(
                URL(string: "https://other.example.com/rest/api/3/issue"),
                from: original
            ),
            "another host would get the credentials and the issue content."
        )
        XCTAssertFalse(
            JiraTransportRedirectPolicy.mayFollow(
                URL(string: "https://jira.example.com:8443/rest/api/3/issue"),
                from: original
            ),
            "another port is another origin."
        )
        XCTAssertTrue(
            JiraTransportRedirectPolicy.mayFollow(
                URL(string: "https://jira.example.com/rest/api/3/issue/KEY-1"),
                from: original
            ),
            "the same origin is fine."
        )
        XCTAssertTrue(
            JiraTransportRedirectPolicy.mayFollow(
                URL(string: "https://jira.example.com:443/rest/api/3/issue"),
                from: original
            ),
            "the default port spelled out is the same origin."
        )
    }

    /// The provider builds its own session, and that session is the one that
    /// carries the credentials. A test that only calls the policy's static
    /// helper cannot tell whether the policy is wired into that session at
    /// all — dropping it leaves the helper test green — so this drives the
    /// session the provider actually uses, through a real redirect.
    func testTheProvidersOwnSessionRefusesARedirectThatLeavesTheConfiguredOrigin() async throws {
        // The redirect target is a second server that is listening, so the
        // test can see whether the session went there: a target that nothing
        // listens on cannot tell a refused redirect from a failed one.
        let target = try RedirectServer(location: "http://127.0.0.1/never")
        target.serve()
        defer { target.stop() }

        // The target is on another port, so it is another origin: the
        // credentials belong to the site the user configured.
        let server = try RedirectServer(location: "http://127.0.0.1:\(target.port)/rest/api/3/search/jql")
        server.serve()
        defer { server.stop() }

        // No session is injected: the provider builds the one the app uses,
        // with the redirect policy on it.
        let provider = JiraExportProvider()
        let issue = ExtractedIssue(
            title: "Checkout fails",
            category: .bug,
            summary: "Checkout button broken",
            evidenceExcerpt: "Checkout never enabled.",
            timestamp: nil
        )

        do {
            _ = try await provider.findOpenIssues(
                matching: issue,
                configuration: JiraExportConfiguration(
                    baseURL: URL(string: "http://127.0.0.1:\(server.port)")!,
                    email: "you@example.com",
                    apiToken: "fixture-jira-token",
                    projectKey: "FM",
                    issueType: "Task"
                )
            )
            XCTFail("expected the redirect to be refused")
        } catch let error as AppError {
            guard case .exportConfigurationIncompatible(let message) = error else {
                return XCTFail("expected an incompatible-configuration error, got \(error)")
            }
            XCTAssertTrue(message.contains("redirect"), message)
            // The message has to name the reason the redirect was refused: a
            // redirect to another host would have taken the credentials and
            // the issue content there, encrypted or not.
            XCTAssertTrue(
                message.contains("another host"),
                "the message has to say that the redirect pointed at another host: \(message)"
            )
        }

        XCTAssertEqual(
            server.requestCount,
            1,
            "the server that answered the request should have been asked once"
        )
        XCTAssertEqual(
            target.requestCount,
            0,
            "the redirect target must never be requested: it would carry the credentials in the clear"
        )
    }

    /// The server that answers the redirect stops listening when it is
    /// stopped. A server that went on answering for the rest of the test run
    /// would let one test's server answer another test's request, and would
    /// keep the socket open for no reason.
    func testTheRedirectServerStopsListeningWhenItIsStopped() throws {
        let server = try RedirectServer(location: "http://plaintext-remote.invalid/")
        server.serve()
        defer { server.stop() }

        XCTAssertTrue(
            acceptsConnections(on: server.port),
            "the server should be listening while it serves"
        )

        server.stop()

        XCTAssertFalse(
            acceptsConnections(on: server.port),
            "the server should stop listening when it stops"
        )
    }

    func testAPlaintextURLWithNoHostIsRefused() async throws {
        // A URL with no host is a host the app cannot check, so it is refused
        // like any other one it cannot vouch for. Refusing it is the point:
        // a guard that fails open here would put the credentials on the wire
        // for a host nobody can name.
        let provider = JiraExportProvider(session: makeMockURLSession())

        do {
            _ = try await provider.authenticatedRequest(
                url: URL(string: "http://")!,
                httpMethod: "POST",
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                includesJSONContentType: true
            )
            XCTFail("expected a plaintext URL with no host to be refused")
        } catch let error as AppError {
            guard case .exportConfigurationIncompatible = error else {
                return XCTFail("expected an incompatible-configuration error, got \(error)")
            }
        }

        XCTAssertFalse(
            JiraTransportRedirectPolicy.mayFollow(URL(string: "http://")),
            "a redirect to a plaintext URL with no host must be refused too"
        )
    }

    func testMakeURLRequestIncludesBasicAuthAndProjectFields() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        let screenshotURL = makeScreenshotFileURL(named: "modal-shot.png")
        let screenshot = SessionScreenshot(elapsedTime: 22, filePath: screenshotURL.path)
        let artifactsDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let issue = ExtractedIssue(
            title: "Modal lacks close affordance",
            category: .uxIssue,
            severity: .medium,
            component: "Settings Modal",
            summary: "The modal has no visible close affordance.",
            evidenceExcerpt: "I cannot tell how to dismiss the modal.",
            deduplicationHint: "issue-modal-close-affordance",
            timestamp: 22,
            relatedScreenshotIDs: [screenshot.id],
            requiresReview: true,
            reproductionSteps: [
                IssueReproductionStep(
                    instruction: "Open the modal from settings.",
                    expectedResult: "A close affordance is visible immediately.",
                    actualResult: "No close affordance appears in the modal chrome.",
                    timestamp: 22
                )
            ],
            screenshotAnnotations: [
                IssueScreenshotAnnotation(
                    screenshotID: screenshot.id,
                    label: "Modal close affordance",
                    x: 0.78,
                    y: 0.12,
                    width: 0.14,
                    height: 0.16
                )
            ],
            note: "Related to FM-142 (78% match): Existing modal close affordance issue."
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 30,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            screenshots: [screenshot],
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue]),
            artifactsDirectoryPath: artifactsDirectory.path
        )
        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            )
        )

        XCTAssertEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/issue")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "BugNarrator")

        let body = try requestBodyData(from: request)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let fields = try XCTUnwrap(payload["fields"] as? [String: Any])
        let project = try XCTUnwrap(fields["project"] as? [String: Any])
        let issueType = try XCTUnwrap(fields["issuetype"] as? [String: Any])

        XCTAssertEqual(project["key"] as? String, "FM")
        XCTAssertEqual(issueType["name"] as? String, "Task")
        XCTAssertEqual(fields["summary"] as? String, "Modal lacks close affordance")
        let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let payloadString = try XCTUnwrap(String(data: payloadData, encoding: .utf8))
        XCTAssertTrue(payloadString.contains("Severity: Medium"))
        XCTAssertTrue(payloadString.contains("Component: Settings Modal"))
        XCTAssertTrue(payloadString.contains("Deduplication hint: issue-modal-close-affordance"))
        XCTAssertTrue(payloadString.contains("Tracker context: Related to FM-142"))
        XCTAssertTrue(payloadString.contains("Reproduction steps"))
        XCTAssertTrue(payloadString.contains("Expected: A close affordance is visible immediately."))
        XCTAssertTrue(payloadString.contains("Actual: No close affordance appears in the modal chrome."))
        XCTAssertTrue(payloadString.contains("Annotated screenshots"))
        XCTAssertTrue(payloadString.contains("Modal close affordance"))
        XCTAssertTrue(payloadString.contains("modal-shot-annotated"))
    }

    func testSummaryNeutralizesMentionsAndCrossReferences() async throws {
        // The summary is model- and transcript-derived text like every other
        // untrusted field that reaches a tracker, and a tracker shows a
        // summary to other people, so it is neutralized too. What a tracker
        // does with a mention in a summary is not claimed here.
        let provider = JiraExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "@security-team rotate #4821 staging keys",
            category: .bug,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )
        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            )
        )

        let body = try requestBodyData(from: request)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let fields = try XCTUnwrap(payload["fields"] as? [String: Any])
        let summary = try XCTUnwrap(fields["summary"] as? String)

        XCTAssertFalse(summary.contains("@security-team"), "a live mention survived in the exported summary: \(summary)")
        XCTAssertFalse(summary.contains("#4821"), "a live cross-reference survived in the exported summary: \(summary)")
        XCTAssertEqual(
            summary.replacingOccurrences(of: "\u{200B}", with: ""),
            "@security-team rotate #4821 staging keys",
            "the summary must stay visually identical to what the user reviewed"
        )
    }

    func testDescriptionNeutralizesMentionsAndCrossReferences() async throws {
        // The Jira description is model- and transcript-derived text too, and a
        // tracker can show it again in notifications and activity feeds, so no
        // live mention may survive in it either.
        let provider = JiraExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Save button clips in the modal",
            category: .bug,
            component: "@security-team",
            summary: "The modal mentions @security-team",
            evidenceExcerpt: "Evidence references #4821",
            timestamp: nil,
            sectionTitle: "GH-99 section",
            note: "Tracker note mentions @security-team"
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )
        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            )
        )

        let body = try requestBodyData(from: request)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let fields = try XCTUnwrap(payload["fields"] as? [String: Any])
        // The exported description is a structured object, not a string.
        let description = try XCTUnwrap(
            fields["description"] as? [String: Any],
            "the description must be a structured object"
        )
        // The description on its own, so the assertions below are about the
        // description and not about some other field of the request. These
        // are the ADF text nodes, the way the Windows port collects them.
        let descriptionText = adfTextNodes(description).joined(separator: "\n")
        let rendered = String(data: body, encoding: .utf8) ?? ""

        XCTAssertFalse(descriptionText.contains("@security-team"), "a live mention survived in the exported description: \(descriptionText)")
        XCTAssertFalse(descriptionText.contains("#4821"), "a live cross-reference survived in the exported description: \(descriptionText)")
        XCTAssertFalse(descriptionText.contains("GH-99"), "a live GH- reference survived in the exported description: \(descriptionText)")
        // The rest of the request carries no live trigger either.
        XCTAssertFalse(rendered.contains("@security-team"), "a live mention survived in the exported request: \(rendered)")
        XCTAssertFalse(rendered.contains("#4821"), "a live cross-reference survived in the exported request: \(rendered)")
        XCTAssertFalse(rendered.contains("GH-99"), "a live GH- reference survived in the exported request: \(rendered)")
        // The text stays visually identical: only zero-width spaces are added.
        let withoutZeroWidthSpaces = descriptionText.replacingOccurrences(of: "\u{200B}", with: "")
        XCTAssertTrue(withoutZeroWidthSpaces.contains("@security-team"))
        XCTAssertTrue(withoutZeroWidthSpaces.contains("#4821"))
        XCTAssertTrue(withoutZeroWidthSpaces.contains("GH-99"))
    }

    func testMakeURLRequestSendsASingleLineSummaryWithinJirasLimit() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Crash\non launch " + String(repeating: "when the window is restored ", count: 20),
            category: .bug,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(), transcript: "Transcript", duration: 6, model: "whisper-1", languageHint: nil, prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )

        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            )
        )

        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: try requestBodyData(from: request)) as? [String: Any])
        let fields = try XCTUnwrap(payload["fields"] as? [String: Any])
        let summary = try XCTUnwrap(fields["summary"] as? String)
        XCTAssertFalse(summary.contains("\n"))
        XCTAssertTrue(summary.hasPrefix("Crash on launch when the window"))
        XCTAssertLessThanOrEqual(summary.count, TrackerExportPayloadBudget.jiraSummaryLimit)
        XCTAssertTrue(summary.hasSuffix("…"))
    }

    func testMakeURLRequestPreservesExportFingerprintWhenDescriptionIsTruncated() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        let marker = TrackerExportFingerprint.marker(for: "bnexp-fixture")
        let issue = ExtractedIssue(
            title: "Oversized issue",
            category: .bug,
            summary: String(repeating: "Summary ", count: 10_000),
            evidenceExcerpt: String(repeating: "Evidence ", count: 10_000),
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )

        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            ),
            exportFingerprint: "bnexp-fixture"
        )

        let body = try requestBodyData(from: request)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let fields = try XCTUnwrap(payload["fields"] as? [String: Any])
        let description = try XCTUnwrap(fields["description"] as? [String: Any])
        let payloadData = try JSONSerialization.data(withJSONObject: description, options: [.sortedKeys])
        let payloadString = try XCTUnwrap(String(data: payloadData, encoding: .utf8))
        XCTAssertLessThanOrEqual(payloadString.count, TrackerExportPayloadBudget.jiraTextLimit + 1_000)
        XCTAssertTrue(payloadString.contains(marker))
    }

    func testMakeURLRequestEncodesIssueTypeNameWhenIDIsUnavailable() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Issue",
            category: .bug,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )

        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            )
        )

        let body = try requestBodyData(from: request)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let fields = try XCTUnwrap(payload["fields"] as? [String: Any])
        let issueType = try XCTUnwrap(fields["issuetype"] as? [String: Any])
        XCTAssertNil(issueType["id"])
        XCTAssertEqual(issueType["name"] as? String, "Task")
    }

    func testUntrustedSummaryStaysLiteralInJiraADF() async throws {
        // Jira descriptions are built as ADF text nodes, so untrusted content is
        // stored verbatim (no Markdown interpretation). Assert it round-trips
        // literally rather than being parsed as markup, and that the live
        // mention triggers are defanged on the way out.
        let provider = JiraExportProvider(session: makeMockURLSession())
        let hostile = "@channel ping #999 <script>alert(1)</script>"
        let issue = ExtractedIssue(
            title: "Checkout fails",
            category: .bug,
            summary: hostile,
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )

        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            )
        )

        let body = try requestBodyData(from: request)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let fields = try XCTUnwrap(payload["fields"] as? [String: Any])
        let description = try XCTUnwrap(fields["description"] as? [String: Any])
        let descriptionData = try JSONSerialization.data(withJSONObject: description)
        let descriptionString = try XCTUnwrap(String(data: descriptionData, encoding: .utf8))
        // The literal hostile text is present as a JSON string value (text node):
        // ADF renders it literally, so nothing is escaped away.
        XCTAssertTrue(descriptionString.contains("channel ping"))
        XCTAssertTrue(descriptionString.contains("alert(1)"))
        // The live mention triggers do not survive: a zero-width space breaks
        // them while leaving the text visually identical.
        XCTAssertFalse(descriptionString.contains("@channel"), "a live mention survived in the exported description: \(descriptionString)")
        XCTAssertFalse(descriptionString.contains("#999"), "a live cross-reference survived in the exported description: \(descriptionString)")
    }

    func testFindOpenIssuesMapsRateLimitToDistinctMessage() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Checkout fails",
            category: .bug,
            summary: "Checkout button broken",
            evidenceExcerpt: "Checkout never enabled.",
            timestamp: nil
        )

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 429,
                httpVersion: nil,
                headerFields: ["Retry-After": "12"]
            )!
            return (response, Data(#"{"errorMessages":["Rate limit exceeded"]}"#.utf8))
        }

        do {
            _ = try await provider.findOpenIssues(
                matching: issue,
                configuration: JiraExportConfiguration(
                    baseURL: URL(string: "https://acme.atlassian.net")!,
                    email: "you@example.com",
                    apiToken: "fixture-jira-token",
                    projectKey: "FM",
                    issueType: "Task"
                )
            )
            XCTFail("Expected a rate-limit error")
        } catch let error as AppError {
            // The search path maps 429 to a distinct rate-limit message; Retry-After
            // threading is exercised on the export path + the helper unit test.
            XCTAssertTrue(error.userMessage.lowercased().contains("rate limited"), error.userMessage)
            XCTAssertFalse(error.userMessage.lowercased().contains("rejected the credentials"), error.userMessage)
        }
    }

    func testFindOpenIssuesBuildsSearchRequestAndParsesMatches() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Modal lacks close affordance",
            category: .uxIssue,
            summary: "The modal has no visible close affordance.",
            evidenceExcerpt: "I cannot tell how to dismiss the modal.",
            timestamp: nil
        )

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/search/jql")
            let body = try requestBodyData(from: request)
            let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertTrue((payload["jql"] as? String)?.contains(#"project = "FM""#) == true)
            XCTAssertEqual(payload["maxResults"] as? Int, 5)

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"issues":[{"key":"FM-142","fields":{"summary":"Existing modal close affordance issue","description":{"type":"doc","content":[{"type":"paragraph","content":[{"type":"text","text":"The modal cannot be dismissed quickly."}]}]}}}]}"#.utf8
            )
            return (response, data)
        }

        let matches = try await provider.findOpenIssues(
            matching: issue,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            )
        )

        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.remoteIdentifier, "FM-142")
        XCTAssertEqual(matches.first?.title, "Existing modal close affordance issue")
    }

    func testFindOpenIssuesKeepsJQLScopeWhenTermsAndProjectKeyAreHostile() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        // Reserved words in the title (which the shared tokenizer now drops) and a
        // malformed project key that, unquoted, would break out of the JQL.
        let issue = ExtractedIssue(
            title: #"checkout AND NOT broken ORDER"#,
            category: .bug,
            summary: "Checkout button broken",
            evidenceExcerpt: "Checkout never enabled.",
            timestamp: nil
        )

        MockURLProtocol.requestHandler = { request in
            let body = try requestBodyData(from: request)
            let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let jql = try XCTUnwrap(payload["jql"] as? String)

            // Project key is quoted/escaped, so an injected operator stays inert.
            XCTAssertTrue(jql.hasPrefix(#"project = "FM\" OR project = ZZ""#))
            // The reserved words from the title do not survive as bare match terms.
            XCTAssertFalse(jql.contains("checkout AND NOT"))
            XCTAssertTrue(jql.contains("checkout broken"))

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"issues":[]}"#.utf8))
        }

        _ = try await provider.findOpenIssues(
            matching: issue,
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: #"FM" OR project = ZZ"#,
                issueType: "Task"
            )
        )
    }

    func testValidateConfigurationChecksProjectAndIssueType() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        var requestCount = 0

        MockURLProtocol.requestHandler = { request in
            requestCount += 1
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Basic ") == true)

            if requestCount == 1 {
                XCTAssertEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/project/FM")
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
                let data = Data(#"{"issueTypes":[{"id":"10001","name":"Task"},{"id":"10002","name":"Bug"}]}"#.utf8)
                return (response, data)
            }

            XCTAssertEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/issue/createmeta/FM/issuetypes/10001?startAt=0&maxResults=100")
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(#"{"fields":[{"fieldId":"summary","key":"summary","name":"Summary","required":true},{"fieldId":"description","key":"description","name":"Description","required":false}]}"#.utf8)
            return (response, data)
        }

        try await provider.validate(
            configuration: JiraExportConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token",
                projectKey: "FM",
                issueType: "Task"
            )
        )
    }

    func testFetchProjectsLoadsAccessibleProjects() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/project/search?startAt=0&maxResults=50")

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"values":[{"id":"10002","key":"UCAP","name":"Unified Claims Access Portal"},{"id":"10001","key":"OPS","name":"Operations Support"}],"maxResults":50,"total":2}"#.utf8
            )
            return (response, data)
        }

        let projects = try await provider.fetchProjects(
            configuration: JiraConnectionConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token"
            )
        )

        XCTAssertEqual(
            projects,
            [
                JiraProjectOption(projectID: "10001", key: "OPS", name: "Operations Support"),
                JiraProjectOption(projectID: "10002", key: "UCAP", name: "Unified Claims Access Portal")
            ]
        )
    }

    func testFetchProjectsStopsWhenPaginationDoesNotAdvance() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        var requestCount = 0

        MockURLProtocol.requestHandler = { request in
            requestCount += 1
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"values":[{"id":"10002","key":"UCAP","name":"Unified Claims Access Portal"}],"maxResults":0,"total":50}"#.utf8
            )
            return (response, data)
        }

        let projects = try await provider.fetchProjects(
            configuration: JiraConnectionConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token"
            )
        )

        XCTAssertEqual(requestCount, 1)
        XCTAssertEqual(
            projects,
            [JiraProjectOption(projectID: "10002", key: "UCAP", name: "Unified Claims Access Portal")]
        )
    }

    func testFetchIssueTypesLoadsIssueTypesForSelectedProject() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/project/UCAP")

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(#"{"issueTypes":[{"id":"10001","name":"Task"},{"id":"10002","name":"Bug"},{"id":"10003","name":"Task"}]}"#.utf8)
            return (response, data)
        }

        let issueTypes = try await provider.fetchIssueTypes(
            for: "UCAP",
            configuration: JiraConnectionConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token"
            )
        )

        XCTAssertEqual(
            issueTypes,
            [
                JiraIssueTypeOption(id: "10001", name: "Task"),
                JiraIssueTypeOption(id: "10002", name: "Bug")
            ]
        )
    }

    func testFetchIssueTypesUsesProjectIDWhenAvailable() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/issuetype/project?projectId=10002")

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(#"[{"id":"10001","name":"Task"},{"id":"10002","name":"Bug"}]"#.utf8)
            return (response, data)
        }

        let issueTypes = try await provider.fetchIssueTypes(
            for: "UCAP",
            projectID: "10002",
            configuration: JiraConnectionConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token"
            )
        )

        XCTAssertEqual(
            issueTypes,
            [
                JiraIssueTypeOption(id: "10001", name: "Task"),
                JiraIssueTypeOption(id: "10002", name: "Bug")
            ]
        )
    }

    func testFetchProjectsSkipsMalformedProjectRowsInsteadOfFailingDecode() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://acme.atlassian.net/rest/api/3/project/search?startAt=0&maxResults=50")
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"values":[{"id":"10002","key":"UCAP"},{"id":"10003","name":"Missing key"},{"id":"10001","key":"OPS","name":"Operations Support"}],"maxResults":50}"#.utf8
            )
            return (response, data)
        }

        let projects = try await provider.fetchProjects(
            configuration: JiraConnectionConfiguration(
                baseURL: URL(string: "https://acme.atlassian.net")!,
                email: "you@example.com",
                apiToken: "fixture-jira-token"
            )
        )

        XCTAssertEqual(
            projects,
            [
                JiraProjectOption(projectID: "10001", key: "OPS", name: "Operations Support"),
                JiraProjectOption(projectID: "10002", key: "UCAP", name: "UCAP")
            ]
        )
    }

    func testValidateConfigurationRejectsUnsupportedRequiredFields() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        var requestCount = 0

        MockURLProtocol.requestHandler = { request in
            requestCount += 1

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            if requestCount == 1 {
                let data = Data(#"{"issueTypes":[{"id":"10001","name":"Task"}]}"#.utf8)
                return (response, data)
            }

            let data = Data(#"{"fields":[{"fieldId":"summary","key":"summary","name":"Summary","required":true},{"fieldId":"customfield_10010","key":"customfield_10010","name":"Customer Impact","required":true}]}"#.utf8)
            return (response, data)
        }

        do {
            try await provider.validate(
                configuration: JiraExportConfiguration(
                    baseURL: URL(string: "https://acme.atlassian.net")!,
                    email: "you@example.com",
                    apiToken: "fixture-jira-token",
                    projectKey: "FM",
                    issueType: "Task"
                )
            )
            XCTFail("Expected Jira validation to fail.")
        } catch let error as AppError {
            guard case .exportFailure(let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }

            XCTAssertTrue(message.contains("Customer Impact"))
        }
    }

    func testExportMapsValidationFailure() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Issue",
            category: .followUp,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 400, httpVersion: nil, headerFields: nil)!
            let data = Data(#"{"errorMessages":["Issue type is invalid"],"errors":{}}"#.utf8)
            return (response, data)
        }

        do {
            _ = try await provider.export(
                issues: [issue],
                session: session,
                configuration: JiraExportConfiguration(
                    baseURL: URL(string: "https://acme.atlassian.net")!,
                    email: "you@example.com",
                    apiToken: "fixture-jira-token",
                    projectKey: "FM",
                    issueType: "Task"
                )
            )
            XCTFail("Expected export to fail.")
        } catch let error as AppError {
            guard case .exportFailure(let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }

            XCTAssertTrue(message.contains("Issue type is invalid"))
        }
    }

    func testExportReportsPartialSuccessWhenLaterIssueFails() async throws {
        let provider = JiraExportProvider(session: makeMockURLSession())
        let firstIssue = ExtractedIssue(
            title: "First issue",
            category: .followUp,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
        let secondIssue = ExtractedIssue(
            title: "Second issue",
            category: .followUp,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [firstIssue, secondIssue])
        )

        var requestCount = 0
        MockURLProtocol.requestHandler = { request in
            requestCount += 1
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: requestCount == 1 ? 201 : 400, httpVersion: nil, headerFields: nil)!
            let data: Data
            if requestCount == 1 {
                data = Data(#"{"id":"10001","key":"FM-101"}"#.utf8)
            } else {
                data = Data(#"{"errorMessages":["Issue type is invalid"],"errors":{}}"#.utf8)
            }
            return (response, data)
        }

        do {
            _ = try await provider.export(
                issues: [firstIssue, secondIssue],
                session: session,
                configuration: JiraExportConfiguration(
                    baseURL: URL(string: "https://acme.atlassian.net")!,
                    email: "you@example.com",
                    apiToken: "fixture-jira-token",
                    projectKey: "FM",
                    issueType: "Task"
                )
            )
            XCTFail("Expected export to fail.")
        } catch let error as AppError {
            guard case .exportFailure(let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }

            XCTAssertTrue(message.contains("Jira exported 1 issue"))
            XCTAssertTrue(message.contains("Issue type is invalid"))
        }
    }

    func testExportRetriesTransientFailureThenSucceedsWithExactlyOneCreate() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let receiptStore = StubExportReceiptStore()
        let provider = JiraExportProvider(
            session: makeMockURLSession(),
            receiptStore: receiptStore,
            retryConfiguration: .immediate
        )

        var createCount = 0
        MockURLProtocol.requestHandler = { request in
            if Self.isJiraCreateRequest(request) {
                createCount += 1
                if createCount == 1 {
                    let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 503, httpVersion: nil, headerFields: nil)!
                    return (response, Data(#"{"errorMessages":["Service Unavailable"]}"#.utf8))
                }
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 201, httpVersion: nil, headerFields: nil)!
                return (response, Data(#"{"id":"10001","key":"FM-88"}"#.utf8))
            }

            // Reconciliation JQL search finds no existing issue between attempts.
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"issues":[]}"#.utf8))
        }

        let results = try await provider.export(issues: [issue], session: session, configuration: configuration)

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.remoteIdentifier, "FM-88")
        XCTAssertEqual(
            results.first?.remoteURL,
            URL(string: "https://acme.atlassian.net/browse/FM-88")
        )
        XCTAssertEqual(createCount, 2, "the transient failure should be retried exactly once")

        let succeededCalls = await receiptStore.markSucceededCalls
        XCTAssertEqual(succeededCalls.count, 1)
        XCTAssertEqual(succeededCalls.first?.remoteIdentifier, "FM-88")
    }

    func testExportTransientFailureReconcilesCreatedIssueWithoutDuplicateCreate() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let receiptStore = StubExportReceiptStore()
        let provider = JiraExportProvider(
            session: makeMockURLSession(),
            receiptStore: receiptStore,
            retryConfiguration: .immediate
        )

        let fingerprint = TrackerExportFingerprint.make(
            destination: .jira,
            targetIdentity: configuration.targetIdentity,
            sessionID: session.id,
            issueID: issue.id
        )
        let marker = TrackerExportFingerprint.marker(for: fingerprint)

        var createCount = 0
        MockURLProtocol.requestHandler = { request in
            if Self.isJiraCreateRequest(request) {
                createCount += 1
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 503, httpVersion: nil, headerFields: nil)!
                return (response, Data(#"{"errorMessages":["Service Unavailable"]}"#.utf8))
            }

            // The issue was actually created; reconciliation locates it by marker.
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"issues":[{"key":"FM-77","fields":{"summary":"Created issue","description":{"type":"doc","content":[{"type":"paragraph","content":[{"type":"text","text":"Tracked \#(marker)"}]}]}}}]}"#.utf8
            )
            return (response, data)
        }

        let results = try await provider.export(issues: [issue], session: session, configuration: configuration)

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.remoteIdentifier, "FM-77")
        XCTAssertEqual(createCount, 1, "a created-but-unacked issue must not be duplicated by a retry create")

        let succeededCalls = await receiptStore.markSucceededCalls
        XCTAssertEqual(succeededCalls.count, 1)
        XCTAssertEqual(succeededCalls.first?.remoteIdentifier, "FM-77")
    }

    func testExportPermanentFailureFailsWithoutRetrying() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let receiptStore = StubExportReceiptStore()
        let provider = JiraExportProvider(
            session: makeMockURLSession(),
            receiptStore: receiptStore,
            retryConfiguration: .immediate
        )

        var createCount = 0
        MockURLProtocol.requestHandler = { request in
            if Self.isJiraCreateRequest(request) {
                createCount += 1
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 400, httpVersion: nil, headerFields: nil)!
                return (response, Data(#"{"errorMessages":["Issue type is invalid"],"errors":{}}"#.utf8))
            }

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"issues":[]}"#.utf8))
        }

        do {
            _ = try await provider.export(issues: [issue], session: session, configuration: configuration)
            XCTFail("Expected a permanent failure to surface.")
        } catch let error as AppError {
            guard case .exportFailure(let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
            XCTAssertTrue(message.contains("Issue type is invalid"))
            XCTAssertEqual(createCount, 1, "a permanent (non-transient) failure must not be retried")
            let outcomes = await receiptStore.receipts.values.map(\.outcome)
            XCTAssertEqual(outcomes, [.failed])
        }
    }

    func testExportTreatsUnreadable2xxBodyAsAmbiguousAndReconcilesWithoutDuplicate() async throws {
        // Jira accepted the create (2xx) but the body is unreadable. This is a
        // created-but-unacknowledged issue: it must be reconciled by marker, never
        // re-created, and the pending receipt must not be cleared.
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let receiptStore = StubExportReceiptStore()
        let provider = JiraExportProvider(
            session: makeMockURLSession(),
            receiptStore: receiptStore,
            retryConfiguration: .immediate
        )

        let fingerprint = TrackerExportFingerprint.make(
            destination: .jira,
            targetIdentity: configuration.targetIdentity,
            sessionID: session.id,
            issueID: issue.id
        )
        let marker = TrackerExportFingerprint.marker(for: fingerprint)

        var createCount = 0
        MockURLProtocol.requestHandler = { request in
            if Self.isJiraCreateRequest(request) {
                createCount += 1
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 201, httpVersion: nil, headerFields: nil)!
                return (response, Data("not json".utf8))
            }

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"issues":[{"key":"FM-91","fields":{"summary":"Created issue","description":{"type":"doc","content":[{"type":"paragraph","content":[{"type":"text","text":"Tracked \#(marker)"}]}]}}}]}"#.utf8
            )
            return (response, data)
        }

        let results = try await provider.export(issues: [issue], session: session, configuration: configuration)

        XCTAssertEqual(results.first?.remoteIdentifier, "FM-91")
        XCTAssertEqual(createCount, 1, "an unreadable 2xx body must not trigger a duplicate create")

        let receipt = await receiptStore.receipts[fingerprint]
        XCTAssertEqual(receipt?.state, .succeeded)
        XCTAssertEqual(receipt?.remoteIdentifier, "FM-91")
    }

    private static func isJiraCreateRequest(_ request: URLRequest) -> Bool {
        request.httpMethod == "POST" && request.url?.path == "/rest/api/3/issue"
    }

    func testAnIssueThatWasNeverSentLeavesNoReceipt() async throws {
        let issue = makeRetryFixtureIssue()
        let receiptStore = StubExportReceiptStore()
        let provider = JiraExportProvider(session: makeMockURLSession(), receiptStore: receiptStore, retryConfiguration: .immediate)
        MockURLProtocol.requestHandler = { _ in
            XCTFail("No request may be made.")
            throw URLError(.badURL)
        }

        // The app refuses to build a request that would send the token unencrypted.
        do {
            _ = try await provider.export(
                issues: [issue],
                session: makeRetryFixtureSession(issue: issue),
                configuration: JiraExportConfiguration(
                    baseURL: URL(string: "http://jira.example.com")!,
                    email: "you@example.com", apiToken: "fixture-jira-token", projectKey: "FM", issueType: "Task"
                )
            )
            XCTFail("The export has to fail.")
        } catch is AppError {}

        let receipts = await receiptStore.receipts
        XCTAssertTrue(receipts.isEmpty)
    }

    private func makeRetryFixtureIssue() -> ExtractedIssue {
        ExtractedIssue(
            title: "Retry fixture issue",
            category: .bug,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
    }

    private func makeRetryFixtureSession(issue: ExtractedIssue) -> TranscriptSession {
        TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 6,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )
    }

    private func makeRetryFixtureConfiguration() -> JiraExportConfiguration {
        JiraExportConfiguration(
            baseURL: URL(string: "https://acme.atlassian.net")!,
            email: "you@example.com",
            apiToken: "fixture-jira-token",
            projectKey: "FM",
            issueType: "Task"
        )
    }
}

/// The text nodes of a Jira ADF document, the way the Windows port collects
/// them: every "text" value. A node that carries both a "text" value and
/// nested content contributes both, so nothing is silently dropped.
private func adfTextNodes(_ value: Any) -> [String] {
    if let object = value as? [String: Any] {
        var nodes: [String] = []
        for (key, child) in object {
            if key == "text", let text = child as? String {
                nodes.append(text)
            } else {
                nodes.append(contentsOf: adfTextNodes(child))
            }
        }
        return nodes
    }
    if let array = value as? [Any] {
        return array.flatMap { adfTextNodes($0) }
    }
    return []
}

private func makeScreenshotFileURL(named fileName: String) -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(UUID().uuidString)-\(fileName)")
    let pngData = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4////fwAJ+wP9KobjigAAAABJRU5ErkJggg=="
    )!
    try? pngData.write(to: url)
    return url
}
