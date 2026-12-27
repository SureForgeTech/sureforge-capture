import Foundation
import XCTest
@testable import BugNarrator

final class GitHubExportProviderTests: XCTestCase {
    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testExportFailsClosedWithoutCreatingWhenReceiptStoreIsCorrupt() async throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }
        let storageURL = directoryURL.appendingPathComponent("export-receipts.json")
        try Data("{ corrupt receipts".utf8).write(to: storageURL)

        MockURLProtocol.requestHandler = { request in
            XCTFail("No remote request may be made when the receipt store is corrupt; method=\(request.httpMethod ?? "?")")
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 500, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }

        let provider = GitHubExportProvider(
            session: makeMockURLSession(),
            receiptStore: ExportReceiptStore(storageURL: storageURL)
        )
        let issue = ExtractedIssue(
            title: "Checkout fails",
            category: .bug,
            summary: "Checkout button broken",
            evidenceExcerpt: "Checkout never enabled.",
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

        do {
            _ = try await provider.export(
                issues: [issue],
                session: session,
                configuration: GitHubExportConfiguration(
                    token: "fixture-github-token",
                    owner: "acme",
                    repository: "bugnarrator",
                    labels: []
                )
            )
            XCTFail("Expected a fail-closed export error")
        } catch is AppError {
            // expected — and no remote request was made (the handler would XCTFail)
        }
    }

    func testMakeURLRequestIncludesAuthorizationAndIssueBody() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
        let screenshotURL = makeScreenshotFileURL(named: "review-shot.png")
        let screenshot = SessionScreenshot(elapsedTime: 14, filePath: screenshotURL.path)
        let artifactsDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString, isDirectory: true)
        let issue = ExtractedIssue(
            title: "Login button is disabled",
            category: .bug,
            severity: .high,
            component: "Login Page",
            summary: "The login button stays disabled after valid input.",
            evidenceExcerpt: "The login button never re-enabled after typing a valid email.",
            deduplicationHint: "issue-login-disabled",
            timestamp: 14,
            relatedScreenshotIDs: [screenshot.id],
            requiresReview: true,
            reproductionSteps: [
                IssueReproductionStep(
                    instruction: "Enter a valid email and password.",
                    expectedResult: "The login button enables.",
                    actualResult: "The login button stays disabled.",
                    timestamp: 14
                )
            ],
            screenshotAnnotations: [
                IssueScreenshotAnnotation(
                    screenshotID: screenshot.id,
                    label: "Login button [pay](https://evil.example)",
                    x: 0.44,
                    y: 0.52,
                    width: 0.24,
                    height: 0.16,
                    confidence: 0.82
                )
            ],
            note: "Related to #142 (85% match): Login form validation broken."
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 20,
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
            configuration: GitHubExportConfiguration(
                token: "fixture-github-token",
                owner: "acme",
                repository: "bugnarrator",
                labels: ["bug", "triage"]
            )
        )

        XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/repos/acme/bugnarrator/issues")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-github-token")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "BugNarrator")

        let body = try requestBodyData(from: request)
        let payload = try JSONDecoder().decode(GitHubIssueRequestPayload.self, from: body)
        XCTAssertEqual(payload.title, "Login button is disabled")
        XCTAssertEqual(payload.labels, ["bug", "triage"])
        XCTAssertTrue(payload.body.contains("Transcript time"))
        XCTAssertTrue(payload.body.contains("Severity: High"))
        XCTAssertTrue(payload.body.contains("Component: Login Page"))
        XCTAssertTrue(payload.body.contains("Deduplication hint: `issue-login-disabled`"))
        XCTAssertTrue(payload.body.contains("Review needed: Yes"))
        XCTAssertTrue(payload.body.contains("## Tracker Context"))
        XCTAssertTrue(payload.body.contains("Related to #142"))
        XCTAssertTrue(payload.body.contains("## Reproduction Steps"))
        XCTAssertTrue(payload.body.contains("Expected: The login button enables."))
        XCTAssertTrue(payload.body.contains("Actual: The login button stays disabled."))
        XCTAssertTrue(payload.body.contains("## Annotated Screenshots"))
        XCTAssertTrue(payload.body.contains("Login button \\[pay](https://evil.example)"), "annotation labels are model-authored and must be neutralized")
        XCTAssertFalse(payload.body.contains(" [pay](https://evil.example)"))
        XCTAssertTrue(payload.body.contains("review-shot-annotated"))
    }

    func testMakeURLRequestPreservesExportFingerprintWhenBodyIsTruncated() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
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
            configuration: GitHubExportConfiguration(
                token: "fixture-github-token",
                owner: "acme",
                repository: "bugnarrator",
                labels: []
            ),
            exportFingerprint: "bnexp-fixture"
        )

        let payload = try JSONDecoder().decode(GitHubIssueRequestPayload.self, from: requestBodyData(from: request))
        XCTAssertLessThanOrEqual(payload.body.count, TrackerExportPayloadBudget.gitHubBodyLimit)
        XCTAssertTrue(payload.body.hasSuffix(marker))
    }

    func testMakeURLRequestSendsASingleLineTitleWithinGitHubsLimit() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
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
            configuration: GitHubExportConfiguration(
                token: "fixture-github-token",
                owner: "acme",
                repository: "bugnarrator",
                labels: []
            )
        )

        let payload = try JSONDecoder().decode(GitHubIssueRequestPayload.self, from: requestBodyData(from: request))
        XCTAssertFalse(payload.title.contains("\n"))
        XCTAssertTrue(payload.title.hasPrefix("Crash on launch when the window"))
        XCTAssertEqual(payload.title.count, TrackerExportPayloadBudget.gitHubTitleLimit, "cut at GitHub's cap, not Jira's")
        XCTAssertTrue(payload.title.hasSuffix("…"))
    }

    func testFindOpenIssuesBuildsSearchRequestAndParsesMatches() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Login button is disabled",
            category: .bug,
            summary: "The login button never enables after valid input.",
            evidenceExcerpt: "The login button stayed disabled after I entered a valid email.",
            timestamp: nil
        )

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertTrue(request.url?.absoluteString.contains("/search/issues?") == true)
            XCTAssertTrue(request.url?.absoluteString.contains("repo:acme/bugnarrator") == true)
            XCTAssertTrue(request.url?.absoluteString.contains("is:open") == true)

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"items":[{"number":142,"title":"Login form validation broken","body":"The login form never re-enables its submit button.","html_url":"https://github.com/acme/bugnarrator/issues/142"}]}"#.utf8
            )
            return (response, data)
        }

        let matches = try await provider.findOpenIssues(
            matching: issue,
            configuration: GitHubExportConfiguration(
                token: "fixture-github-token",
                owner: "acme",
                repository: "bugnarrator",
                labels: []
            )
        )

        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.remoteIdentifier, "#142")
        XCTAssertEqual(matches.first?.title, "Login form validation broken")
    }

    func testFindOpenIssuesKeepsSearchScopeWhenTermsContainReservedWordsAndOperators() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
        // A hostile/awkward title that, before hardening, could try to smuggle
        // GitHub search qualifiers and boolean operators into the dedup query.
        let issue = ExtractedIssue(
            title: #"repo:other/private AND NOT "secret" is:closed"#,
            category: .bug,
            summary: "Checkout button broken",
            evidenceExcerpt: "Checkout button never enabled.",
            timestamp: nil
        )

        MockURLProtocol.requestHandler = { request in
            let components = try XCTUnwrap(URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false))
            let query = try XCTUnwrap(components.queryItems?.first(where: { $0.name == "q" })?.value)

            // Our fixed scope qualifiers are present exactly once...
            XCTAssertTrue(query.hasPrefix("repo:acme/bugnarrator is:issue is:open"))
            XCTAssertEqual(query.components(separatedBy: "repo:").count - 1, 1)
            // ...and no foreign qualifier or boolean operator survived as a bare token.
            let terms = query
                .replacingOccurrences(of: "repo:acme/bugnarrator is:issue is:open", with: "")
                .split(separator: " ")
                .map(String.init)
            XCTAssertFalse(terms.contains("AND"))
            XCTAssertFalse(terms.contains("NOT"))
            XCTAssertFalse(terms.contains { $0.contains(":") })

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"items":[]}"#.utf8))
        }

        _ = try await provider.findOpenIssues(
            matching: issue,
            configuration: GitHubExportConfiguration(
                token: "fixture-github-token",
                owner: "acme",
                repository: "bugnarrator",
                labels: []
            )
        )
    }

    func testNeutralizingUntrustedMarkdownDefangsMentionsRefsAndStructure() {
        let out = GitHubExportProvider.neutralizingUntrustedMarkdown("@channel ping #123 <img src=x> done")
        XCTAssertFalse(out.contains("@channel"), "mention should be broken with a zero-width space")
        XCTAssertFalse(out.contains("#123"), "issue ref should be broken with a zero-width space")
        XCTAssertFalse(out.contains("<img"))
        XCTAssertTrue(out.contains("&lt;img"))

        let heading = GitHubExportProvider.neutralizingUntrustedMarkdown("## Injected heading")
        XCTAssertFalse(heading.hasPrefix("## "), "injected heading must not start with a real `# ` token")

        let fence = GitHubExportProvider.neutralizingUntrustedMarkdown("```malicious fence")
        XCTAssertTrue(fence.hasPrefix("\\`"), "leading code fence should be escaped")
    }

    func testNeutralizingUntrustedMarkdownDefangsLinkMasksImagesAndReferences() {
        let masked = GitHubExportProvider.neutralizingUntrustedMarkdown("click [here](https://evil.example) now")
        XCTAssertEqual(masked, "click \\[here](https://evil.example) now")

        let image = GitHubExportProvider.neutralizingUntrustedMarkdown("![pixel](https://tracker.example/p.png)")
        XCTAssertEqual(image, "!\\[pixel](https://tracker.example/p.png)")

        let reference = GitHubExportProvider.neutralizingUntrustedMarkdown("[docs]: https://evil.example")
        XCTAssertTrue(reference.hasPrefix("\\[docs]:"))

        let autolink = GitHubExportProvider.neutralizingUntrustedMarkdown("<https://evil.example>")
        XCTAssertEqual(autolink, "&lt;https://evil.example&gt;")

        // A bare URL is the one link form that stays live: its target is visible.
        let bare = GitHubExportProvider.neutralizingUntrustedMarkdown("see https://github.com/acme/widgets")
        XCTAssertEqual(bare, "see https://github.com/acme/widgets")
    }

    func testNeutralizingUntrustedMarkdownSurvivesAttackerBackslashesAndIndentation() {
        // F1: an attacker's own backslash must not pair with ours and free the "[".
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("\\[Pay](https://evil.example)"), "\\\\\\[Pay](https://evil.example)")
        // Every "[" on a line, not just the first.
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("[a](x) [b](y)"), "\\[a](x) \\[b](y)")
        // Block syntax after up to three spaces of indent is still block syntax.
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("  ==="), "  \\===")
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown(" - [ ] task"), " \\- \\[ ] task")
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("___"), "\\___")
        // Ordered-list delimiters cannot renumber or forge items in our lists.
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("1. forged step"), "1\\. forged step")
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("  2) forged"), "  2\\) forged")
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("3.5 seconds"), "3.5 seconds", "a decimal is not a list")
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("v1.2"), "v1.2")
        // GH-123 is an issue reference too, in any case.
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("see GH-42"), "see GH-\u{200B}42")
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("see gh-42"), "see gh-\u{200B}42")
        // A lone CR is a line break to GitHub: line-start escapes must still apply.
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("Title\r===\r```"), "Title\n\\===\n\\```")
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown("a\r\n- b"), "a\n\\- b")
        // A colon-led delimiter row makes a table without any leading pipe.
        XCTAssertEqual(GitHubExportProvider.neutralizingUntrustedMarkdown(":--|:--"), "\\:--|:--")
    }

    func testNeutralizingUntrustedMarkdownEscapesInsideACharacterCluster() {
        // A "[" that is part of a larger cluster - a combining mark or a
        // variation selector - opens a link label just as a bare one does, so
        // it has to be escaped inside the cluster as well. The Windows port
        // works on code units and always escaped it; both ports have to send
        // the same body.
        XCTAssertEqual(
            GitHubExportProvider.neutralizingUntrustedMarkdown("[\u{301}click](https://evil.example)"),
            "\\[\u{301}click](https://evil.example)"
        )
        XCTAssertEqual(
            GitHubExportProvider.neutralizingUntrustedMarkdown("[\u{FE0F}click](https://evil.example)"),
            "\\[\u{FE0F}click](https://evil.example)"
        )
        XCTAssertEqual(
            GitHubExportProvider.neutralizingUntrustedMarkdown("![\u{301}alt](https://evil.example/x)"),
            "!\\[\u{301}alt](https://evil.example/x)"
        )
        // A block marker that is part of a larger cluster is the marker as far
        // as a code unit is concerned.
        XCTAssertEqual(
            GitHubExportProvider.neutralizingUntrustedMarkdown("*\u{301} item"),
            "\\*\u{301} item"
        )
        // A CR followed by LF and then a combining mark is one character
        // cluster, so a literal search for the line break missed it and the CR
        // survived into the body.
        XCTAssertEqual(
            GitHubExportProvider.neutralizingUntrustedMarkdown("a\r\n\u{301}b"),
            "a\n\u{301}b"
        )
    }

    func testIssueBodyKeepsTheDeduplicationHintInsideItsCodeSpan() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
        // A backtick that is part of a larger cluster would close the code
        // span early, and everything after it - a mention included - would be
        // live markdown in a public issue body.
        let issue = ExtractedIssue(
            title: "Checkout fails",
            category: .bug,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            deduplicationHint: "text `\u{301} @victim",
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(), transcript: "Transcript", duration: 6, model: "whisper-1", languageHint: nil, prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )

        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: GitHubExportConfiguration(token: "fixture-github-token", owner: "acme", repository: "bugnarrator", labels: []),
            exportFingerprint: "bnexp-fixture"
        )

        let payload = try JSONDecoder().decode(GitHubIssueRequestPayload.self, from: requestBodyData(from: request))
        XCTAssertTrue(
            payload.body.contains("- Deduplication hint: `text \u{2019}\u{301} @victim`"),
            "the hint left its code span: \(payload.body)"
        )
        // The only backticks left on the line are the two that open and close
        // the span.
        let hintLine = payload.body.components(separatedBy: "\n").first { $0.hasPrefix("- Deduplication hint:") } ?? ""
        XCTAssertEqual(hintLine.filter { $0 == "`" }.count, 2, "a backtick survived the strip: \(hintLine)")
    }

    func testIssueBodyNeutralizesLinkMasksInEveryUntrustedField() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Checkout fails",
            category: .bug,
            component: "[cart](https://evil.example)",
            summary: "Tap [Pay](https://evil.example/phish) or [here](https://evil.example/2) to reproduce",
            evidenceExcerpt: "![](https://tracker.example/1x1.png) said pay failed",
            deduplicationHint: "hint`**bold**`\n\n[Pay](https://evil.example)",
            timestamp: nil,
            sectionTitle: "[Checkout](https://evil.example)",
            reproductionSteps: [
                IssueReproductionStep(instruction: "Open [cart](https://evil.example)", expectedResult: "[ok](https://evil.example)", actualResult: "![x](https://evil.example/i.png)")
            ],
            note: "[related](https://evil.example)"
        )
        let session = TranscriptSession(
            createdAt: Date(), transcript: "Transcript", duration: 6, model: "whisper-1", languageHint: nil, prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )

        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: GitHubExportConfiguration(token: "fixture-github-token", owner: "acme", repository: "bugnarrator", labels: []),
            exportFingerprint: "bnexp-fixture"
        )

        let payload = try JSONDecoder().decode(GitHubIssueRequestPayload.self, from: requestBodyData(from: request))
        // Every "[" from an untrusted field must arrive escaped; the body's own
        // text contains none, so an unescaped "[" anywhere is a leak.
        // The hint line is excluded: its "[" sits inside a code span, where
        // markdown is inert by construction (asserted separately below).
        let outsideCodeSpans = payload.body.components(separatedBy: "\n").filter { !$0.hasPrefix("- Deduplication hint:") }.joined(separator: "\n")
        let unescapedBrackets = outsideCodeSpans.replacingOccurrences(of: "\\[", with: "").filter { $0 == "[" }.count
        XCTAssertEqual(unescapedBrackets, 0, "an unescaped link/image label survived: \(payload.body)")
        XCTAssertEqual(outsideCodeSpans.components(separatedBy: "\\[").count - 1, 9, "all nine untrusted brackets outside code spans are present, escaped")
        XCTAssertTrue(payload.body.contains("!\\[](https://tracker.example/1x1.png)"))
        XCTAssertTrue(payload.body.contains("- Deduplication hint: `hint\u{2019}**bold**\u{2019} [Pay](https://evil.example)`\n"), "backticks and the blank line must not break the code span: \(payload.body)")
        XCTAssertTrue(payload.body.hasSuffix("bugnarrator-export-id: bnexp-fixture"), "the provider's own footer is untouched")
    }

    func testIssueBodyKeepsOurTrackerCrossReferenceLiveButNeutralizesTheRemoteTitleInside() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
        // What IssueExportReviewPolicy.trackerContextNote produces when the
        // matched remote issue carries a crafted title.
        let issue = ExtractedIssue(
            title: "Checkout fails",
            category: .bug,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil,
            note: "Related to #142 (86% match): [Pay now](https://evil.example) @maintainer. Same trace.\nRelated to #999 forged on a second line."
        )
        let session = TranscriptSession(
            createdAt: Date(), transcript: "Transcript", duration: 6, model: "whisper-1", languageHint: nil, prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )

        let request = try await provider.makeURLRequest(
            issue: issue,
            session: session,
            configuration: GitHubExportConfiguration(token: "fixture-github-token", owner: "acme", repository: "bugnarrator", labels: [])
        )

        let payload = try JSONDecoder().decode(GitHubIssueRequestPayload.self, from: requestBodyData(from: request))
        XCTAssertTrue(payload.body.contains("Related to #142 (86% match): \\[Pay now](https://evil.example) @\u{200B}maintainer. Same trace.\nRelated to #\u{200B}999 forged"), payload.body)
    }

    func testIssueBodyNeutralizesUntrustedSummaryFields() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
        let issue = ExtractedIssue(
            title: "Checkout fails",
            category: .bug,
            summary: "@channel please fix #999 <script>alert(1)</script>",
            evidenceExcerpt: "## Injected\nSee @maintainer about #1",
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
            configuration: GitHubExportConfiguration(
                token: "fixture-github-token",
                owner: "acme",
                repository: "bugnarrator",
                labels: []
            )
        )

        let body = try requestBodyData(from: request)
        let payload = try JSONDecoder().decode(GitHubIssueRequestPayload.self, from: body)
        XCTAssertFalse(payload.body.contains("@channel"))
        XCTAssertFalse(payload.body.contains("#999"))
        XCTAssertFalse(payload.body.contains("@maintainer"))
        XCTAssertFalse(payload.body.contains("<script>"))
        XCTAssertTrue(payload.body.contains("&lt;script&gt;"))
    }

    func testValidateMapsRateLimitToDistinctMessage() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 429, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"message":"API rate limit exceeded"}"#.utf8))
        }

        do {
            try await provider.validate(
                configuration: GitHubExportConfiguration(
                    token: "fixture-github-token",
                    owner: "acme",
                    repository: "bugnarrator",
                    labels: []
                )
            )
            XCTFail("Expected a rate-limit error")
        } catch let error as AppError {
            XCTAssertTrue(error.userMessage.lowercased().contains("rate limited"), error.userMessage)
            XCTAssertFalse(error.userMessage.lowercased().contains("rejected the token"))
        }
    }

    func testRetryAfterHelpersParseHeaderAndBuildSuffix() throws {
        let url = try XCTUnwrap(URL(string: "https://api.github.com"))
        let withHeader = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "30"])!
        XCTAssertEqual(TrackerExportSupport.retryAfterSeconds(from: withHeader), 30)

        let dateHeader = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "Wed, 21 Oct 2026 07:28:00 GMT"])!
        XCTAssertNil(TrackerExportSupport.retryAfterSeconds(from: dateHeader))

        let noHeader = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: nil)!
        XCTAssertNil(TrackerExportSupport.retryAfterSeconds(from: noHeader))

        XCTAssertTrue(TrackerExportSupport.retryAfterSuffix(30).contains("30s"))
        XCTAssertFalse(TrackerExportSupport.retryAfterSuffix(nil).contains("30s"))
    }

    func testValidateConfigurationChecksRepositoryAccess() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.url?.absoluteString, "https://api.github.com/repos/acme/bugnarrator")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-github-token")

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"full_name":"acme/bugnarrator","has_issues":true,"permissions":{"push":true}}"#.utf8))
        }

        try await provider.validate(
            configuration: GitHubExportConfiguration(
                token: "fixture-github-token",
                owner: "acme",
                repository: "bugnarrator",
                labels: []
            )
        )
    }

    func testValidateConfigurationRejectsReadOnlyRepositoryAccess() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"full_name":"acme/bugnarrator","has_issues":true,"permissions":{"pull":true,"push":false}}"#.utf8))
        }

        do {
            try await provider.validate(
                configuration: GitHubExportConfiguration(
                    token: "fixture-github-token",
                    owner: "acme",
                    repository: "bugnarrator",
                    labels: []
                )
            )
            XCTFail("Expected GitHub validation to fail.")
        } catch let error as AppError {
            guard case .exportFailure(let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }

            XCTAssertTrue(message.contains("cannot create issues"))
        }
    }

    func testFetchRepositoriesReturnsWritableIssueReposOnly() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())

        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertTrue(request.url?.absoluteString.contains("/user/repos?") == true)

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"""
                [
                    {"name":"bugnarrator","description":"Main app","has_issues":true,"permissions":{"push":true},"owner":{"login":"acme"}},
                    {"name":"docs","description":"Docs","has_issues":false,"permissions":{"push":true},"owner":{"login":"acme"}},
                    {"name":"read-only","description":"Readonly","has_issues":true,"permissions":{"push":false},"owner":{"login":"acme"}}
                ]
                """#.utf8
            )
            return (response, data)
        }

        let repositories = try await provider.fetchRepositories(token: "fixture-github-token")

        XCTAssertEqual(
            repositories,
            [GitHubRepositoryOption(owner: "acme", name: "bugnarrator", description: "Main app")]
        )
    }

    func testExportMapsRepositoryNotFound() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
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

        MockURLProtocol.requestHandler = { request in
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 404, httpVersion: nil, headerFields: nil)!
            let data = Data(#"{"message":"Not Found"}"#.utf8)
            return (response, data)
        }

        do {
            _ = try await provider.export(
                issues: [issue],
                session: session,
                configuration: GitHubExportConfiguration(
                    token: "fixture-github-token",
                    owner: "acme",
                    repository: "bugnarrator",
                    labels: []
                )
            )
            XCTFail("Expected export to fail.")
        } catch let error as AppError {
            guard case .exportFailure(let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }

            XCTAssertTrue(message.contains("could not find"))
        }
    }

    func testExportReportsPartialSuccessWhenLaterIssueFails() async throws {
        let provider = GitHubExportProvider(session: makeMockURLSession())
        let firstIssue = ExtractedIssue(
            title: "First issue",
            category: .bug,
            summary: "Summary",
            evidenceExcerpt: "Evidence",
            timestamp: nil
        )
        let secondIssue = ExtractedIssue(
            title: "Second issue",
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
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [firstIssue, secondIssue])
        )

        var requestCount = 0
        MockURLProtocol.requestHandler = { request in
            requestCount += 1
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: requestCount == 1 ? 201 : 422, httpVersion: nil, headerFields: nil)!
            let data: Data
            if requestCount == 1 {
                data = Data(#"{"number":101,"html_url":"https://github.com/acme/bugnarrator/issues/101"}"#.utf8)
            } else {
                data = Data(#"{"message":"Validation Failed"}"#.utf8)
            }
            return (response, data)
        }

        do {
            _ = try await provider.export(
                issues: [firstIssue, secondIssue],
                session: session,
                configuration: GitHubExportConfiguration(
                    token: "fixture-github-token",
                    owner: "acme",
                    repository: "bugnarrator",
                    labels: []
                )
            )
            XCTFail("Expected export to fail.")
        } catch let error as AppError {
            guard case .exportFailure(let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }

            XCTAssertTrue(message.contains("GitHub exported 1 issue"))
            XCTAssertTrue(message.contains("Validation Failed"))
        }
    }

    func testExportReconcilesPendingReceiptInsteadOfCreatingDuplicate() async throws {
        let issue = ExtractedIssue(
            title: "Login button is disabled",
            category: .bug,
            summary: "The login button never enables after valid input.",
            evidenceExcerpt: "The login button stayed disabled after I entered a valid email.",
            timestamp: nil
        )
        let session = TranscriptSession(
            createdAt: Date(),
            transcript: "Transcript",
            duration: 30,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: IssueExtractionResult(summary: "Summary", issues: [issue])
        )
        let configuration = GitHubExportConfiguration(
            token: "fixture-github-token",
            owner: "acme",
            repository: "bugnarrator",
            labels: []
        )

        // A prior attempt left a pending receipt for this issue's fingerprint.
        let fingerprint = TrackerExportFingerprint.make(
            destination: .github,
            targetIdentity: configuration.targetIdentity,
            sessionID: session.id,
            issueID: issue.id
        )
        let receiptStore = StubExportReceiptStore()
        await receiptStore.seedPending(
            fingerprint: fingerprint,
            sourceIssueID: issue.id,
            destination: .github,
            targetIdentity: configuration.targetIdentity
        )
        let provider = GitHubExportProvider(session: makeMockURLSession(), receiptStore: receiptStore)

        let marker = TrackerExportFingerprint.marker(for: fingerprint)
        MockURLProtocol.requestHandler = { request in
            // Reconciliation must locate the existing issue via a search GET and
            // never POST a duplicate create request.
            XCTAssertEqual(request.httpMethod, "GET")
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let data = Data(
                #"{"items":[{"number":77,"title":"Login button stuck disabled","body":"Tracked \#(marker)","html_url":"https://github.com/acme/bugnarrator/issues/77"}]}"#.utf8
            )
            return (response, data)
        }

        let results = try await provider.export(
            issues: [issue],
            session: session,
            configuration: configuration
        )

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.remoteIdentifier, "#77")
        XCTAssertEqual(
            results.first?.remoteURL,
            URL(string: "https://github.com/acme/bugnarrator/issues/77")
        )

        // The pending receipt was reconciled to succeeded exactly once.
        let succeededCalls = await receiptStore.markSucceededCalls
        XCTAssertEqual(succeededCalls.count, 1)
        XCTAssertEqual(succeededCalls.first?.remoteIdentifier, "#77")
    }

    func testExportRetriesTransientFailureThenSucceedsWithExactlyOneCreate() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let receiptStore = StubExportReceiptStore()
        let provider = GitHubExportProvider(
            session: makeMockURLSession(),
            receiptStore: receiptStore,
            retryConfiguration: .immediate
        )

        var postCount = 0
        MockURLProtocol.requestHandler = { request in
            if request.httpMethod == "POST" {
                postCount += 1
                if postCount == 1 {
                    // First create attempt fails transiently (server error).
                    let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 503, httpVersion: nil, headerFields: nil)!
                    return (response, Data(#"{"message":"Service Unavailable"}"#.utf8))
                }
                // The retry create succeeds.
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 201, httpVersion: nil, headerFields: nil)!
                return (response, Data(#"{"number":88,"html_url":"https://github.com/acme/bugnarrator/issues/88"}"#.utf8))
            }

            // Reconciliation search between attempts finds no existing issue, so a
            // retry create is warranted.
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"items":[]}"#.utf8))
        }

        let results = try await provider.export(issues: [issue], session: session, configuration: configuration)

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.remoteIdentifier, "#88")
        XCTAssertEqual(postCount, 2, "the transient failure should be retried exactly once")

        // Exactly one issue was actually created and recorded as succeeded.
        let succeededCalls = await receiptStore.markSucceededCalls
        XCTAssertEqual(succeededCalls.count, 1)
        XCTAssertEqual(succeededCalls.first?.remoteIdentifier, "#88")
    }

    func testExportTransientFailureReconcilesCreatedIssueWithoutDuplicateCreate() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let receiptStore = StubExportReceiptStore()
        let provider = GitHubExportProvider(
            session: makeMockURLSession(),
            receiptStore: receiptStore,
            retryConfiguration: .immediate
        )

        // The issue WAS created on the server, but the create response never
        // reached us (transient transport/5xx). Reconciliation must locate it by
        // marker and stop — never POST a duplicate.
        let fingerprint = TrackerExportFingerprint.make(
            destination: .github,
            targetIdentity: configuration.targetIdentity,
            sessionID: session.id,
            issueID: issue.id
        )
        let marker = TrackerExportFingerprint.marker(for: fingerprint)

        var postCount = 0
        MockURLProtocol.requestHandler = { request in
            if request.httpMethod == "POST" {
                postCount += 1
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 503, httpVersion: nil, headerFields: nil)!
                return (response, Data(#"{"message":"Service Unavailable"}"#.utf8))
            }

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"items":[{"number":77,"title":"Created issue","body":"Tracked \#(marker)","html_url":"https://github.com/acme/bugnarrator/issues/77"}]}"#.utf8
            )
            return (response, data)
        }

        let results = try await provider.export(issues: [issue], session: session, configuration: configuration)

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.remoteIdentifier, "#77")
        XCTAssertEqual(postCount, 1, "a created-but-unacked issue must not be duplicated by a retry create")

        let succeededCalls = await receiptStore.markSucceededCalls
        XCTAssertEqual(succeededCalls.count, 1)
        XCTAssertEqual(succeededCalls.first?.remoteIdentifier, "#77")
    }

    func testExportPermanentFailureFailsWithoutRetrying() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let provider = GitHubExportProvider(
            session: makeMockURLSession(),
            receiptStore: StubExportReceiptStore(),
            retryConfiguration: .immediate
        )

        var postCount = 0
        MockURLProtocol.requestHandler = { request in
            if request.httpMethod == "POST" {
                postCount += 1
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 422, httpVersion: nil, headerFields: nil)!
                return (response, Data(#"{"message":"Validation Failed"}"#.utf8))
            }

            // Any reconciliation search finds nothing.
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"items":[]}"#.utf8))
        }

        do {
            _ = try await provider.export(issues: [issue], session: session, configuration: configuration)
            XCTFail("Expected a permanent failure to surface.")
        } catch let error as AppError {
            guard case .exportFailure(let message) = error else {
                XCTFail("Unexpected error: \(error)")
                return
            }
            XCTAssertTrue(message.contains("Validation Failed"))
            XCTAssertEqual(postCount, 1, "a permanent (non-transient) failure must not be retried")
        }
    }

    /// Answers each create with the next status, and each search with `foundIssues`.
    private func answerCreates(
        with statuses: [Int], message: String = "refused", foundIssues: String = "", searchIsIncomplete: Bool = false
    ) -> () -> Int {
        var createCount = 0
        MockURLProtocol.requestHandler = { request in
            let isCreate = request.httpMethod == "POST"
            if isCreate { createCount += 1 }
            let status = isCreate ? (createCount <= statuses.count ? statuses[createCount - 1] : 500) : 200
            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: status, httpVersion: nil, headerFields: nil)!
            let body = isCreate
                ? #"{"message":"\#(message)","number":88,"html_url":"https://github.com/acme/bugnarrator/issues/88"}"#
                : #"{"incomplete_results":\#(searchIsIncomplete),"items":[\#(foundIssues)]}"#
            return (response, Data(body.utf8))
        }
        return { createCount }
    }

    func testMixedOutcomesAreKeptAcrossARestartAndARetryLooksForTheRefusedIssueFirst() async throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("GitHubMixedOutcomes-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("export-receipts.json")
        defer { try? FileManager.default.removeItem(at: storageURL.deletingLastPathComponent()) }
        let created = makeRetryFixtureIssue()
        let refused = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: refused)
        let configuration = makeRetryFixtureConfiguration()
        let creates = answerCreates(with: [201, 422])

        do {
            _ = try await GitHubExportProvider(
                session: makeMockURLSession(), receiptStore: ExportReceiptStore(storageURL: storageURL), retryConfiguration: .immediate
            ).export(issues: [created, refused], session: session, configuration: configuration)
            XCTFail("The second issue has to fail.")
        } catch is AppError {}

        XCTAssertEqual(creates(), 2)
        let reopened = ExportReceiptStore(storageURL: storageURL)
        let outcomes: [UUID: ExportReceipt.Outcome] = try await reopened.allReceipts().reduce(into: [:]) { $0[$1.sourceIssueID] = $1.outcome }
        XCTAssertEqual(outcomes, [created.id: .confirmed, refused.id: .failed])

        // Someone may have created it meanwhile. The retry must find it, not add a second one.
        let fingerprint = TrackerExportFingerprint.make(
            destination: .github, targetIdentity: configuration.targetIdentity, sessionID: session.id, issueID: refused.id
        )
        let createsOnRetry = answerCreates(with: [], foundIssues: """
        {"number":77,"title":"Created issue","body":"\(TrackerExportFingerprint.marker(for: fingerprint))","html_url":"https://github.com/acme/bugnarrator/issues/77"}
        """)
        let results = try await GitHubExportProvider(
            session: makeMockURLSession(), receiptStore: reopened, retryConfiguration: .immediate
        ).export(issues: [created, refused], session: session, configuration: configuration)

        XCTAssertEqual(createsOnRetry(), 0)
        XCTAssertEqual(results.map(\.remoteIdentifier), ["#88", "#77"])
        let receipt = try await reopened.receipt(for: fingerprint)
        XCTAssertEqual(receipt?.outcome, .confirmed)
    }

    func testARefusedExportCanBeExportedAgainOnceTheCauseIsFixed() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let receiptStore = StubExportReceiptStore()
        let provider = GitHubExportProvider(session: makeMockURLSession(), receiptStore: receiptStore, retryConfiguration: .immediate)
        let creates = answerCreates(with: [401, 201])
        do {
            _ = try await provider.export(issues: [issue], session: session, configuration: makeRetryFixtureConfiguration())
            XCTFail("The first export has to fail.")
        } catch is AppError {}
        let afterRefusal = await receiptStore.receipts.values.map(\.outcome)
        XCTAssertEqual(afterRefusal, [.failed])

        let results = try await provider.export(issues: [issue], session: session, configuration: makeRetryFixtureConfiguration())

        XCTAssertEqual(results.map(\.remoteIdentifier), ["#88"])
        XCTAssertEqual(creates(), 2)
        let afterRetry = await receiptStore.receipts.values.map(\.outcome)
        XCTAssertEqual(afterRetry, [.confirmed])
    }

    func testAnEarlierExportIsFoundWhenTheRepositoryIDBecomesKnownLater() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let receiptStore = StubExportReceiptStore()
        let provider = GitHubExportProvider(session: makeMockURLSession(), receiptStore: receiptStore, retryConfiguration: .immediate)
        let withoutID = makeRetryFixtureConfiguration()
        let withID = GitHubExportConfiguration(
            token: withoutID.token, repositoryID: "R_kgDOFixture", owner: withoutID.owner, repository: withoutID.repository, labels: []
        )
        _ = answerCreates(with: [503, 503, 503])
        do {
            _ = try await provider.export(issues: [issue], session: session, configuration: withoutID)
            XCTFail("The export has to fail.")
        } catch is AppError {}

        let creates = answerCreates(with: [201], foundIssues: """
        {"number":77,"title":"Created issue","body":"","html_url":"https://github.com/acme/bugnarrator/issues/77"}
        """)
        // The second round is an ID that was cleared again.
        for configuration in [withID, withoutID] {
            let results = try await provider.export(issues: [issue], session: session, configuration: configuration)
            XCTAssertEqual(results.map(\.remoteIdentifier), ["#77"])
        }

        XCTAssertEqual(creates(), 0)
        let receipts = await receiptStore.receipts.values.map { $0 }
        XCTAssertEqual(receipts.map(\.outcome), [.confirmed])
        XCTAssertEqual(receipts.map(\.targetName), ["acme/bugnarrator"])
    }

    func testARateLimitOrATimeoutIsNotKeptAsARefusal() async throws {
        let cases: [(status: Int, message: String, creates: Int, outcome: ExportReceipt.Outcome)] = [
            // No automatic retry: GitHub named no wait, and it asks for at least a minute.
            (403, "API rate limit exceeded for user ID 1.", 1, .uncertain),
            (408, "Request timeout", 3, .uncertain),
            (403, "Resource not accessible by personal access token", 1, .failed)
        ]
        for expected in cases {
            let issue = makeRetryFixtureIssue()
            let receiptStore = StubExportReceiptStore()
            let provider = GitHubExportProvider(session: makeMockURLSession(), receiptStore: receiptStore, retryConfiguration: .immediate)
            let creates = answerCreates(with: [expected.status, expected.status, expected.status], message: expected.message)

            do {
                _ = try await provider.export(
                    issues: [issue], session: makeRetryFixtureSession(issue: issue), configuration: makeRetryFixtureConfiguration()
                )
                XCTFail("The export has to fail.")
            } catch is AppError {}

            XCTAssertEqual(creates(), expected.creates, expected.message)
            let outcomes = await receiptStore.receipts.values.map(\.outcome)
            XCTAssertEqual(outcomes, [expected.outcome], expected.message)
        }
    }

    func testNoSecondIssueIsCreatedWhenGitHubCouldNotFinishTheSearch() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let receiptStore = StubExportReceiptStore()
        let provider = GitHubExportProvider(session: makeMockURLSession(), receiptStore: receiptStore, retryConfiguration: .immediate)

        // The 503 may have created the issue, and the search cannot say that it did not. The
        // same goes for the next export.
        for expectedCreates in [1, 0] {
            let creates = answerCreates(with: [503, 201], searchIsIncomplete: true)
            do {
                _ = try await provider.export(issues: [issue], session: session, configuration: makeRetryFixtureConfiguration())
                XCTFail("The export has to fail.")
            } catch is AppError {}
            XCTAssertEqual(creates(), expectedCreates)
            let outcomes = await receiptStore.receipts.values.map(\.outcome)
            XCTAssertEqual(outcomes, [.uncertain])
        }
    }

    func testARefusalAfterAnUnclearAttemptStaysUncertain() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let receiptStore = StubExportReceiptStore()
        let provider = GitHubExportProvider(session: makeMockURLSession(), receiptStore: receiptStore, retryConfiguration: .immediate)

        // The 503 may have created the issue. The refusals after it, in this export and in
        // the next one, say nothing about that.
        for statuses in [[503, 422], [422]] {
            let creates = answerCreates(with: statuses)
            do {
                _ = try await provider.export(issues: [issue], session: session, configuration: makeRetryFixtureConfiguration())
                XCTFail("The export has to fail.")
            } catch is AppError {}
            XCTAssertEqual(creates(), statuses.count)
            let outcomes = await receiptStore.receipts.values.map(\.outcome)
            XCTAssertEqual(outcomes, [.uncertain])
        }
    }

    func testExportTreatsUnreadable2xxBodyAsAmbiguousAndReconcilesWithoutDuplicate() async throws {
        // GitHub accepted the create (2xx) but the body is unreadable. This is a
        // created-but-unacknowledged issue: it must be reconciled by marker, never
        // re-created, and the pending receipt must not be cleared.
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let receiptStore = StubExportReceiptStore()
        let provider = GitHubExportProvider(
            session: makeMockURLSession(),
            receiptStore: receiptStore,
            retryConfiguration: .immediate
        )

        let fingerprint = TrackerExportFingerprint.make(
            destination: .github,
            targetIdentity: configuration.targetIdentity,
            sessionID: session.id,
            issueID: issue.id
        )
        let marker = TrackerExportFingerprint.marker(for: fingerprint)

        var postCount = 0
        MockURLProtocol.requestHandler = { request in
            if request.httpMethod == "POST" {
                postCount += 1
                // 2xx with a body we cannot decode into a GitHubIssueResponse.
                let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 201, httpVersion: nil, headerFields: nil)!
                return (response, Data("not json".utf8))
            }

            let response = HTTPURLResponse(url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)!
            let data = Data(
                #"{"items":[{"number":91,"title":"Created issue","body":"Tracked \#(marker)","html_url":"https://github.com/acme/bugnarrator/issues/91"}]}"#.utf8
            )
            return (response, data)
        }

        let results = try await provider.export(issues: [issue], session: session, configuration: configuration)

        XCTAssertEqual(results.first?.remoteIdentifier, "#91")
        XCTAssertEqual(postCount, 1, "an unreadable 2xx body must not trigger a duplicate create")

        // The pending receipt was reconciled to succeeded — not cleared.
        let receipt = await receiptStore.receipts[fingerprint]
        XCTAssertEqual(receipt?.state, .succeeded)
        XCTAssertEqual(receipt?.remoteIdentifier, "#91")
    }

    func testExtremeServerRetryDelayStopsAfterReconciliationAndKeepsThePendingReceipt() async throws {
        let issue = makeRetryFixtureIssue()
        let session = makeRetryFixtureSession(issue: issue)
        let configuration = makeRetryFixtureConfiguration()
        let receipts = StubExportReceiptStore()
        let provider = GitHubExportProvider(session: makeMockURLSession(), receiptStore: receipts)
        var postCount = 0
        MockURLProtocol.requestHandler = { request in
            if request.httpMethod == "POST" {
                postCount += 1
                return (HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil,
                    headerFields: ["Retry-After": String(Int.max)])!, Data(#"{"message":"rate limited"}"#.utf8))
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                headerFields: nil)!, Data(#"{"items":[]}"#.utf8))
        }
        do {
            _ = try await provider.export(issues: [issue], session: session, configuration: configuration)
            XCTFail("A long wait must be surfaced for a later manual retry")
        } catch let error as AppError {
            XCTAssertTrue(error.userMessage.contains(String(Int.max)))
        }
        XCTAssertEqual(postCount, 1)
        let fingerprint = TrackerExportFingerprint.make(destination: .github,
            targetIdentity: configuration.targetIdentity, sessionID: session.id, issueID: issue.id)
        let receipt = try await receipts.receipt(for: fingerprint)
        XCTAssertEqual(receipt?.state, .pending)
        XCTAssertEqual(TrackerExportSupport.retryDelay(attempt: 1, retryAfterSeconds: Int.max, base: .zero), .seconds(60))
    }

    func testRetryDelayHonorsRetryAfterAndOtherwiseBacksOffExponentially() {
        // An explicit Retry-After wins over the configured backoff.
        XCTAssertEqual(
            TrackerExportSupport.retryDelay(attempt: 1, retryAfterSeconds: 30, base: .zero),
            .seconds(30)
        )
        // Without Retry-After, the base delay doubles each attempt.
        XCTAssertEqual(
            TrackerExportSupport.retryDelay(attempt: 1, retryAfterSeconds: nil, base: .milliseconds(500)),
            .milliseconds(500)
        )
        XCTAssertEqual(
            TrackerExportSupport.retryDelay(attempt: 2, retryAfterSeconds: nil, base: .milliseconds(500)),
            .milliseconds(1000)
        )
        XCTAssertEqual(
            TrackerExportSupport.retryDelay(attempt: 3, retryAfterSeconds: nil, base: .milliseconds(500)),
            .milliseconds(2000)
        )
    }

    func testIssueTitleNeutralizesMentionsAndCrossReferences() async throws {
        // The title is model- and transcript-derived text like the body, and
        // GitHub autolinks @mentions in an issue title and in an issue body,
        // notifies on mentions in the body, and resolves #123 cross-references
        // in the body too. The body was already neutralized; the title was
        // the one untrusted field that was not.
        let provider = GitHubExportProvider(session: makeMockURLSession())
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
            configuration: GitHubExportConfiguration(
                token: "fixture-github-token",
                owner: "acme",
                repository: "bugnarrator",
                labels: []
            ),
            exportFingerprint: "bnexp-fixture"
        )

        let payload = try JSONDecoder().decode(GitHubIssueRequestPayload.self, from: requestBodyData(from: request))
        XCTAssertFalse(payload.title.contains("@security-team"), "a live mention survived in the exported title: \(payload.title)")
        XCTAssertFalse(payload.title.contains("#4821"), "a live cross-reference survived in the exported title: \(payload.title)")
        XCTAssertEqual(
            payload.title.replacingOccurrences(of: "\u{200B}", with: ""),
            "@security-team rotate #4821 staging keys",
            "the title must stay visually identical to what the user reviewed"
        )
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

    private func makeRetryFixtureConfiguration() -> GitHubExportConfiguration {
        GitHubExportConfiguration(
            token: "fixture-github-token",
            owner: "acme",
            repository: "bugnarrator",
            labels: []
        )
    }
}

private struct GitHubIssueRequestPayload: Decodable {
    let title: String
    let body: String
    let labels: [String]?
}

private func makeScreenshotFileURL(named fileName: String) -> URL {
    let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("\(UUID().uuidString)-\(fileName)")
    let pngData = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4////fwAJ+wP9KobjigAAAABJRU5ErkJggg=="
    )!
    try? pngData.write(to: url)
    return url
}
