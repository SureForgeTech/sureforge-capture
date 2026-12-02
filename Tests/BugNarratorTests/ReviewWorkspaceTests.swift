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
