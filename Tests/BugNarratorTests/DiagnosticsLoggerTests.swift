import XCTest
@testable import BugNarrator

final class DiagnosticsLoggerTests: XCTestCase {
    func testKnownSecretsAreRemovedBeforePartialTokenPatterns() {
        let fixture = "sk-fixture/PRIVATE_TAIL"
        let sanitized = DiagnosticsRedactor.sanitizeFreeformText(
            "Rejected \(fixture)", redactingExactValues: [fixture]
        )
        XCTAssertEqual(sanitized, "Rejected <redacted>")
        XCTAssertFalse(sanitized.contains("PRIVATE_TAIL"))
        XCTAssertEqual(
            DiagnosticsRedactor.sanitizeFreeformText("long-secret-value short", redactingExactValues: ["long", "long-secret-value", "short"]),
            "<redacted> <redacted>"
        )
    }

    func testOverlappingPatternsAndKnownValuesCannotSplitAnotherCredential() {
        XCTAssertEqual(
            DiagnosticsRedactor.sanitizeFreeformText("Bearer fixtureOtherToken", redactingExactValues: ["fixture"]),
            "<redacted>"
        )
        XCTAssertEqual(
            DiagnosticsRedactor.sanitizeFreeformText("Basic dXNlcjpwYXNz", redactingExactValues: ["dXNl"]),
            "<redacted>"
        )
        XCTAssertEqual(
            DiagnosticsRedactor.sanitizeFreeformText("Bearer sk-fixture/PRIVATE_TAIL=="),
            "<redacted>"
        )
        XCTAssertEqual(
            DiagnosticsRedactor.sanitizeFreeformText("é 🎙 Bearer fixtureOtherToken", redactingExactValues: ["fixture"]),
            "é 🎙 <redacted>"
        )
    }

    func testBearerRedactionCoversTheFullCredentialAlphabet() {
        let fixture = "abc-._~+/PRIVATE_TAIL=="
        XCTAssertEqual(DiagnosticsRedactor.sanitizeFreeformText("Bearer \(fixture)"), "<redacted>")
        XCTAssertEqual(DiagnosticsRedactor.sanitizeMetadata(["detail": "Bearer \(fixture)"])["detail"], "<redacted>")
    }

    func testDefaultDiagnosticsStoreUsesTemporaryPathDuringUnitTests() {
        let storageURL = DiagnosticsLogStore.defaultStorageURL(fileManager: .default)

        XCTAssertTrue(storageURL.path.contains(FileManager.default.temporaryDirectory.path))
        XCTAssertTrue(storageURL.lastPathComponent.hasPrefix("recent-log-"))
    }

    func testFreeformRedactionSanitizesKnownTokenPatterns() {
        let sanitized = DiagnosticsRedactor.sanitizeFreeformText(
            """
            OpenAI sk-test_TOKEN-123 GitHub github_pat_testTOKEN123 cli ghp_TESTTOKEN123 header Bearer test.token-123
            """
        )

        XCTAssertTrue(sanitized.contains("<redacted>"))
        XCTAssertFalse(sanitized.contains("sk-test_TOKEN-123"))
        XCTAssertFalse(sanitized.contains("github_pat_testTOKEN123"))
        XCTAssertFalse(sanitized.contains("ghp_TESTTOKEN123"))
        XCTAssertFalse(sanitized.contains("Bearer test.token-123"))
    }

    func testBasicAndAtlassianCredentialsAreRedactedWithoutLosingProse() {
        let credential = Data("fixture-user:fixture-secret".utf8).base64EncodedString()
        for scheme in ["Basic", "basic", "BASIC"] {
            XCTAssertEqual(DiagnosticsRedactor.sanitizeFreeformText("Header: \(scheme) \(credential)"), "Header: <redacted>")
        }
        XCTAssertEqual(DiagnosticsRedactor.sanitizeFreeformText("Basic configuration failed"), "Basic configuration failed")
        let token = "ATATT3xFfGF0fixture_token-123456789="
        XCTAssertEqual(DiagnosticsRedactor.sanitizeFreeformText(token), "<redacted>")
        XCTAssertEqual(DiagnosticsRedactor.sanitizeMetadata(["detail": "Basic \(credential)"])["detail"], "<redacted>")
    }

    func testLoggerRedactsCredentialsFromMetadataAndMessage() async {
        BugNarratorDiagnostics.setDebugModeEnabled(true)
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagnosticsLoggerTests-\(UUID().uuidString)")
            .appendingPathExtension("json")
        let store = DiagnosticsLogStore(storageURL: storageURL)
        let logger = DiagnosticsLogger(category: .settings, store: store)

        logger.info(
            .validateAIProviderSucceeded,
            "Validation failed for fixture-openai-key and Bearer fixture-github-pat",
            metadata: [
                "apiKey": "fixture-openai-key",
                "githubToken": "fixture-github-pat",
                "note": "Bearer fixture-github-pat"
            ]
        )

        try? await Task.sleep(nanoseconds: 100_000_000)

        let entry = await store.recentEntries().first
        XCTAssertEqual(entry?.metadata["apiKey"], "<redacted>")
        XCTAssertEqual(entry?.metadata["githubToken"], "<redacted>")
        XCTAssertEqual(entry?.metadata["note"], "<redacted>")
        XCTAssertEqual(entry?.event, DiagnosticsEvent.validateAIProviderSucceeded.rawValue)
        XCTAssertFalse(entry?.message.contains("fixture-openai-key") ?? true)
        XCTAssertFalse(entry?.message.contains("fixture-github-pat") ?? true)

        await store.clear()
        BugNarratorDiagnostics.setDebugModeEnabled(false)
    }

    func testRecordDebouncesPersistenceUntilFlush() async throws {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagnosticsDebounce-\(UUID().uuidString)")
            .appendingPathExtension("json")
        defer { try? FileManager.default.removeItem(at: storageURL) }

        // A long interval so the debounce timer never fires during the test: only
        // flush() should write, proving record() no longer persists per entry.
        let store = DiagnosticsLogStore(storageURL: storageURL, flushInterval: .seconds(1000))

        await store.record(DiagnosticsLogEntry(level: .info, category: .settings, event: "a", message: "m"))
        await store.record(DiagnosticsLogEntry(level: .info, category: .settings, event: "b", message: "m"))

        // Two records produced zero writes (debounced) — the file does not exist yet.
        XCTAssertFalse(FileManager.default.fileExists(atPath: storageURL.path))

        await store.flush()

        // flush() persisted the latest entries durably.
        XCTAssertTrue(FileManager.default.fileExists(atPath: storageURL.path))
        let reloaded = DiagnosticsLogStore(storageURL: storageURL, flushInterval: .seconds(1000))
        let events = await reloaded.recentEntries().map(\.event)
        XCTAssertEqual(events, ["a", "b"])
    }

    func testDebugLogsAreSuppressedUnlessDebugModeIsEnabled() async {
        let storageURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("DiagnosticsLoggerTests-\(UUID().uuidString)")
            .appendingPathExtension("json")
        let store = DiagnosticsLogStore(storageURL: storageURL)
        let logger = DiagnosticsLogger(category: .settings, store: store)

        BugNarratorDiagnostics.setDebugModeEnabled(false)
        logger.debug(.sessionStartIgnored, "This should not be recorded.")

        try? await Task.sleep(nanoseconds: 50_000_000)
        let suppressedEntries = await store.recentEntries()
        XCTAssertTrue(suppressedEntries.isEmpty)

        BugNarratorDiagnostics.setDebugModeEnabled(true)
        logger.debug(.sessionStartIgnored, "This should be recorded.")

        try? await Task.sleep(nanoseconds: 100_000_000)
        let recordedEntries = await store.recentEntries()
        XCTAssertEqual(recordedEntries.first?.event, DiagnosticsEvent.sessionStartIgnored.rawValue)

        await store.clear()
        BugNarratorDiagnostics.setDebugModeEnabled(false)
    }

    func testAnAuthorizationHeaderIsRedactedWhateverSchemeItUses() {
        let sanitized = DiagnosticsRedactor.sanitizeFreeformText("Authorization: fixture-scheme-value")

        XCTAssertFalse(sanitized.contains("fixture-scheme-value"))
        XCTAssertTrue(sanitized.contains("<redacted>"))
    }

    func testAClassicAccessTokenIsRedactedNextToTheWordThatNamesIt() {
        let fixture = "0123456789abcdef0123456789abcdef01234567"

        let sanitized = DiagnosticsRedactor.sanitizeFreeformText("githubToken=\(fixture)")

        XCTAssertFalse(sanitized.contains(fixture))
        XCTAssertTrue(sanitized.contains("<redacted>"))
    }

    func testACommitHashIsNotRedactedAsIfItWereAToken() {
        let commit = "0123456789abcdef0123456789abcdef01234567"

        XCTAssertEqual(
            DiagnosticsRedactor.sanitizeFreeformText("Deployed commit \(commit)"),
            "Deployed commit \(commit)"
        )
    }

    func testOrdinaryWordsStayReadable() {
        XCTAssertEqual(
            DiagnosticsRedactor.sanitizeFreeformText("risk-adjusted and disk-cache"),
            "risk-adjusted and disk-cache"
        )
    }

    func testAClassicAccessTokenUnderAJsonQuotedKeyIsRedacted() {
        let fixture = "0123456789abcdef0123456789abcdef01234567"

        let sanitized = DiagnosticsRedactor.sanitizeFreeformText("\"apiKey\": \"\(fixture)\"")

        XCTAssertFalse(sanitized.contains(fixture))
        XCTAssertTrue(sanitized.contains("<redacted>"))
    }

    func testAnAuthorizationHeaderValueSeparatedByOtherWhitespaceIsRedacted() {
        // A header may be written with any whitespace after the colon, not
        // only a space or a tab.
        let sanitized = DiagnosticsRedactor.sanitizeFreeformText("authorization:\u{00A0}fixture-scheme-value")

        XCTAssertFalse(sanitized.contains("fixture-scheme-value"))
        XCTAssertTrue(sanitized.contains("<redacted>"))
    }

    func testAnAuthorizationHeaderValueFoldedOntoTheNextLineIsRedacted() {
        // A header whose value is folded onto the next line still carries a
        // credential, and the line after it has to survive.
        let commit = "0123456789abcdef0123456789abcdef01234567"
        let texts = [
            "authorization:\n  custom-scheme secretvalue\nDeployed commit \(commit)",
            "authorization:\ncustom-scheme secretvalue\nDeployed commit \(commit)"
        ]

        for text in texts {
            let sanitized = DiagnosticsRedactor.sanitizeFreeformText(text)

            XCTAssertFalse(sanitized.contains("custom-scheme secretvalue"))
            XCTAssertTrue(sanitized.contains("<redacted>"))
            XCTAssertTrue(sanitized.contains("Deployed commit \(commit)"))
        }
    }

    func testAnEmptyAuthorizationHeaderDoesNotSwallowTheNextLine() {
        let commit = "0123456789abcdef0123456789abcdef01234567"
        let texts = [
            "authorization: \nDeployed commit \(commit)",
            "authorization:\nDeployed commit \(commit)",
            "authorization:\n  Deployed commit \(commit)"
        ]

        for text in texts {
            XCTAssertEqual(DiagnosticsRedactor.sanitizeFreeformText(text), text)
        }
    }

    func testTheHeaderRuleStillHidesEveryValueTheBaseRuleHid() throws {
        // The header rule that shipped before this pull request, transcribed
        // here so the comparison is against the rule the base branch has. It
        // hid the value wherever it sat, including on the line after a header
        // with no value.
        let baseRule = try XCTUnwrap(NSRegularExpression(pattern: #"(?i)authorization\s*:\s*[^\r\n]+"#))
        let cases: [(text: String, value: String)] = [
            ("Authorization: fixture-scheme-value", "fixture-scheme-value"),
            ("authorization:fixture-scheme-value", "fixture-scheme-value"),
            ("authorization:\tfixture-scheme-value", "fixture-scheme-value"),
            ("authorization:\u{00A0}fixture-scheme-value", "fixture-scheme-value"),
            ("authorization : fixture-scheme-value", "fixture-scheme-value"),
            ("authorization:\n  custom-scheme secretvalue", "custom-scheme secretvalue"),
            ("authorization:\ncustom-scheme secretvalue", "custom-scheme secretvalue"),
            ("authorization:\r\n  custom-scheme secretvalue", "custom-scheme secretvalue")
        ]

        for testCase in cases {
            let baseOutput = baseRule.stringByReplacingMatches(
                in: testCase.text,
                range: NSRange(location: 0, length: testCase.text.utf16.count),
                withTemplate: "<redacted>"
            )
            guard !baseOutput.contains(testCase.value) else { continue }

            let sanitized = DiagnosticsRedactor.sanitizeFreeformText(testCase.text)
            XCTAssertFalse(
                sanitized.contains(testCase.value),
                "the header rule let \(testCase.value) through in \(testCase.text)"
            )
        }
    }
}
