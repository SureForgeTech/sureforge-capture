import Foundation
import XCTest
@testable import BugNarrator

final class ReviewWorkspaceTests: XCTestCase {
    func testNormalizedOptionalReproductionStepTextTrimsPaddingAndDropsBlankValues() {
        XCTAssertEqual(
            normalizedOptionalReproductionStepText("  Click Save  \n"),
            "Click Save"
        )
        XCTAssertNil(normalizedOptionalReproductionStepText("  \n  "))
    }

    func testTimelineEntriesCombineScreenshotAndLinkedMarkerAtSameTimestamp() {
        let screenshotID = UUID()
        let marker = SessionMarker(
            index: 1,
            elapsedTime: 2,
            title: "Login page confusing",
            screenshotID: screenshotID
        )
        let screenshot = SessionScreenshot(
            id: screenshotID,
            elapsedTime: 2,
            filePath: "/tmp/capture-1.png",
            associatedMarkerID: marker.id
        )
        let section = TranscriptSection(
            title: "Observed issue",
            startTime: 2,
            endTime: 5,
            text: "The login page is confusing.",
            markerID: marker.id,
            screenshotIDs: [screenshotID]
        )
        let session = TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            transcript: "The login page is confusing.",
            duration: 5,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            markers: [marker],
            screenshots: [screenshot],
            sections: [section]
        )

        let entries = ReviewWorkspace.timelineEntries(for: session)

        XCTAssertEqual(entries.map(\.kind), [.screenshot, .transcript])
        XCTAssertEqual(entries.map(\.text), ["Login page confusing", "The login page is confusing."])
        XCTAssertEqual(entries.first?.screenshotID, screenshotID)
    }

    func testExportStatusesShowMixedOutcomesWithLinksAndNextStepsAfterARestart() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportStatuses-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storageURL = directory.appendingPathComponent("export-receipts.json")
        let store = ExportReceiptStore(storageURL: storageURL)
        let confirmed = UUID(), uncertain = UUID(), failed = UUID()
        try await store.markSucceeded(
            fingerprint: "a", sourceIssueID: confirmed, destination: .github, targetIdentity: "acme/app",
            remoteIdentifier: "#12", remoteURL: URL(string: "https://github.com/acme/app/issues/12")
        )
        try await store.markPending(fingerprint: "b", sourceIssueID: uncertain, destination: .jira, targetIdentity: "FM")
        try await store.markPending(fingerprint: "c", sourceIssueID: failed, destination: .github, targetIdentity: "acme/app")
        try await store.markRefused(for: "c")

        let receipts = try await ExportReceiptStore(storageURL: storageURL).allReceipts()

        let shown = ReviewWorkspace.exportStatuses(for: confirmed, in: receipts)
        XCTAssertEqual(shown.map(\.title), ["Exported to GitHub: #12"])
        XCTAssertEqual(shown.first?.remoteURL, URL(string: "https://github.com/acme/app/issues/12"))
        XCTAssertNil(try XCTUnwrap(shown.first).nextStep)
        let unclear = try XCTUnwrap(ReviewWorkspace.exportStatuses(for: uncertain, in: receipts).first)
        XCTAssertEqual(unclear.title, "Export to Jira is not confirmed")
        XCTAssertTrue(unclear.nextStep?.contains("choose Send to Jira again with the same target") == true)
        let refused = try XCTUnwrap(ReviewWorkspace.exportStatuses(for: failed, in: receipts).first)
        XCTAssertEqual(refused.title, "GitHub refused this issue")
        XCTAssertTrue(refused.nextStep?.contains("Check the target and your access") == true)
        XCTAssertEqual(ReviewWorkspace.exportStatuses(for: UUID(), in: receipts), [])

        // The next step names the target, also after a restart.
        try await store.markPending(
            fingerprint: "d", sourceIssueID: uncertain, destination: .github, targetIdentity: "R_kgDOFixture", targetName: "acme/app"
        )
        let named = try await ExportReceiptStore(storageURL: storageURL).allReceipts().filter { $0.fingerprint == "d" }
        XCTAssertEqual(
            ReviewWorkspace.exportStatuses(for: uncertain, in: named).first?.nextStep,
            "It may already be there. Select this issue and choose Send to GitHub again with acme/app. SureForge Capture looks for it first."
        )
    }

    func testARefusalIsLeftOutOnceTheIssueReachedTheSameTracker() {
        let issueID = UUID()
        func receipt(_ target: String, _ destination: ExportDestination, confirmed: Bool) -> ExportReceipt {
            ExportReceipt(
                fingerprint: target, sourceIssueID: issueID, destination: destination, targetIdentity: target,
                state: confirmed ? .succeeded : .pending, remoteIdentifier: confirmed ? "#1" : nil,
                remoteURL: confirmed ? URL(string: "file:///etc/hosts") : nil,
                updatedAt: Date(timeIntervalSince1970: 0), wasRefused: confirmed ? nil : true
            )
        }

        let statuses = ReviewWorkspace.exportStatuses(for: issueID, in: [
            receipt("acme/new", .github, confirmed: true),
            receipt("acme/old", .github, confirmed: false),
            receipt("FM", .jira, confirmed: false)
        ])

        XCTAssertEqual(statuses.map(\.id), ["acme/new", "FM"])
        XCTAssertNil(statuses.first?.remoteURL, "Only web addresses become links.")
    }

    func testTimelineEntriesKeepLegacyMarkerWithoutScreenshot() {
        let marker = SessionMarker(
            index: 1,
            elapsedTime: 2,
            title: "Legacy marker",
            note: "Created before screenshot markers.",
            screenshotID: nil
        )
        let session = TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            transcript: "Legacy marker session.",
            duration: 5,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            markers: [marker]
        )

        let entries = ReviewWorkspace.timelineEntries(for: session)

        XCTAssertEqual(entries.map(\.kind), [.transcript, .marker])
        XCTAssertEqual(entries.last?.text, "Legacy marker")
    }

    func testPendingTranscriptionSessionUsesRecoveryTimelineEntry() {
        let session = TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            transcript: "",
            duration: 5,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            pendingTranscription: PendingTranscription(
                audioFileName: "recording.m4a",
                failureReason: .missingAPIKey,
                preservedAt: Date(timeIntervalSince1970: 1_700_000_010)
            )
        )

        let entries = ReviewWorkspace.timelineEntries(for: session)

        XCTAssertEqual(entries.first?.title, "Transcription Pending")
        XCTAssertEqual(
            entries.first?.text,
            "Recording saved locally. Add your OpenAI API key in Settings, then retry transcription from this session."
        )
    }

    func testPendingTranscriptionSessionUsesProviderSpecificRecoveryTimelineEntry() throws {
        let session = TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            transcript: "",
            duration: 5,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            pendingTranscription: PendingTranscription(
                audioFileName: "recording.m4a",
                failureReason: .missingAPIKey,
                preservedAt: Date(timeIntervalSince1970: 1_700_000_010)
            )
        )

        let entries = ReviewWorkspace.timelineEntries(for: session, provider: .parakeetLocal)

        XCTAssertEqual(entries.first?.title, "Transcription Pending")
        let pendingText = try XCTUnwrap(entries.first?.text)
        XCTAssertFalse(pendingText.contains("OpenAI"), "Parakeet-mode pending text should not mention OpenAI: \(pendingText)")
        XCTAssertTrue(
            pendingText.contains(AIProvider.parakeetLocal.displayName),
            "Parakeet-mode pending text should reference the active provider: \(pendingText)"
        )
    }

    func testSelectedIssueSummaryCountsOnlySelectedIssues() {
        let issues = [
            ExtractedIssue(
                title: "Export button missing",
                category: .bug,
                summary: "Export button missing on reports page.",
                evidenceExcerpt: "Export button is missing.",
                timestamp: 65,
                isSelectedForExport: true
            ),
            ExtractedIssue(
                title: "Login flow confusing",
                category: .uxIssue,
                summary: "Login flow is confusing.",
                evidenceExcerpt: "I can't find the reset link.",
                timestamp: 18,
                isSelectedForExport: false
            )
        ]
        let session = makeSession(
            summary: "Two issues found.",
            extraction: IssueExtractionResult(summary: "Two issues found.", issues: issues)
        )

        XCTAssertEqual(ReviewWorkspace.selectedIssueSummary(for: session), "1 issue selected")
    }

    private func makeSession(summary: String, extraction: IssueExtractionResult?) -> TranscriptSession {
        TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            transcript: "Hello session transcript.",
            duration: 5,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil,
            issueExtraction: extraction ?? (summary.isEmpty ? nil : IssueExtractionResult(summary: summary, issues: []))
        )
    }

    // MARK: - The screenshots render wiring (#1264)

    /// The Screenshots card renders unconditionally: it used to appear only
    /// before issue extraction ran, so the section vanished the moment the
    /// extraction results arrived and took the user's captured evidence with
    /// it. The shell's render condition is not reachable from a unit test,
    /// so this pins its source the way the settings screen's render pin does
    /// (#1291): restoring the gate fails the suite instead of passing it.
    func testTheScreenshotsCardIsNotGatedOnExtractionState() throws {
        let shellURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/BugNarrator/Views/Transcript/ReviewWorkspaceShell.swift")
        let source = try String(contentsOf: shellURL, encoding: .utf8)
        XCTAssertTrue(
            source.contains("screenshotsSection()"),
            "the review workspace must keep rendering the screenshots section"
        )
        XCTAssertFalse(
            source.contains("issueExtraction"),
            "the Screenshots card must not be conditional on issue extraction (#1264)."
        )
    }
}
