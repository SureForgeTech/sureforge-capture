import XCTest
@testable import BugNarrator

/// #1483: one synthetic session taken through record, review, refine and
/// export, then found again. Every service that would leave this Mac is a mock,
/// so it needs no microphone, no AI provider and no issue tracker.
///
/// The hands-on version is `docs/testing/review-rehearsal.md`. Its headings are
/// the steps marked below, so change both together.
@MainActor
final class ReviewRehearsalTests: XCTestCase {
    func testASyntheticSessionGoesFromRecordingToAnExportedBundle() async throws {
        let harness = AppStateHarness(autoExtractIssues: true)
        defer { harness.cleanup() }
        // Pinned: the default provider can transcribe but not extract issues.
        harness.settingsStore.aiProvider = .openAI

        // The bundled sample supplies the narration and the draft issues. It has
        // no screenshots, so the rehearsal captures its own.
        let script = SampleSession.make()

        // MARK: Record

        await harness.appState.startSession()
        for elapsedTime in [31.0, 79.0] {
            harness.audioRecorder.currentDuration = elapsedTime
            await harness.appState.captureScreenshot()
        }

        let recording = try XCTUnwrap(harness.appState.activeRecordingSession)
        XCTAssertEqual(recording.screenshots.count, 2, "Both captures must belong to the recording.")
        let firstScreenshot = try XCTUnwrap(recording.screenshots.first)
        let secondScreenshot = try XCTUnwrap(recording.screenshots.last)

        var extraction = try XCTUnwrap(script.issueExtraction)
        XCTAssertEqual(extraction.issues.count, 3, "The rehearsal links the first and last of the sample's three issues.")
        extraction.issues[0].relatedScreenshotIDs = [firstScreenshot.id]
        extraction.issues[2].relatedScreenshotIDs = [secondScreenshot.id]
        await harness.issueExtractionService.setResult(extraction)
        await harness.transcriptionClient.enqueue(
            .success(TranscriptionResult(text: script.transcript, segments: []))
        )
        let recordedAudio = try harness.makeRecordedAudio(fileName: "rehearsal", duration: script.duration)
        harness.audioRecorder.stopResults = [.success(recordedAudio)]

        await harness.appState.stopSession()

        // MARK: Review

        XCTAssertEqual(harness.appState.status.phase, .success)
        let reviewed = try XCTUnwrap(harness.appState.displayedTranscript)
        XCTAssertEqual(reviewed.id, recording.sessionID, "Stopping must open the session that was just recorded.")
        XCTAssertEqual(reviewed.transcript, script.transcript)
        XCTAssertEqual(reviewed.markers.map(\.title), ["Screenshot 1", "Screenshot 2"])
        XCTAssertEqual(
            reviewed.markers.map(\.screenshotID),
            [firstScreenshot.id, secondScreenshot.id],
            "Each marker must point at its screenshot."
        )
        XCTAssertEqual(reviewed.issueCount, 3)

        // MARK: Refine

        let originalIssue = try XCTUnwrap(reviewed.issueExtraction?.issues.first)
        var refinedIssue = originalIssue
        refinedIssue.title = "Reports export downloads no file"
        refinedIssue.severity = .critical
        harness.appState.updateExtractedIssue(refinedIssue, in: reviewed.id)

        let leftOutIssue = try XCTUnwrap(reviewed.issueExtraction?.issues.last)
        harness.appState.setIssueSelection(false, issueID: leftOutIssue.id, in: reviewed.id)

        // MARK: Find the session later

        // A second store over the same files is what the next launch reads.
        let nextLaunch = TranscriptStore(
            storageURL: harness.rootDirectoryURL.appendingPathComponent("sessions.json")
        )
        let found = SessionLibrary.filteredEntries(
            from: nextLaunch.libraryEntries,
            query: SessionLibraryQuery(
                filter: .allSessions,
                customDateRange: SessionLibraryDateRange(startDate: Date(), endDate: Date()),
                searchText: "reports export downloads"
            )
        )
        XCTAssertEqual(found.map(\.id), [reviewed.id], "The library search must find the session by its refined issue.")
        let reopened = try XCTUnwrap(nextLaunch.session(with: reviewed.id))
        XCTAssertEqual(reopened.issueExtraction?.issues.first?.title, refinedIssue.title)
        XCTAssertEqual(reopened.issueExtraction?.issues.first?.severity, .critical)
        XCTAssertEqual(reopened.issueExtraction?.issues.map(\.isSelectedForExport), [true, true, false])

        // MARK: Export

        let bundleURL = try TranscriptExporter().writeBundle(
            session: reopened,
            to: harness.rootDirectoryURL.appendingPathComponent("exports", isDirectory: true)
        )

        let expectedFiles = [
            "transcript.md",
            "summary.md",
            "screenshots/\(firstScreenshot.fileName)",
            "screenshots/\(secondScreenshot.fileName)",
            "manifest.json"
        ]
        let manifestData = try Data(contentsOf: bundleURL.appendingPathComponent("manifest.json"))
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        XCTAssertEqual(manifest["sessionID"] as? String, reviewed.id.uuidString)
        XCTAssertEqual(manifest["exportedFiles"] as? [String], expectedFiles)
        XCTAssertEqual(manifest["missingScreenshots"] as? [String], [])
        XCTAssertEqual(
            Set(try FileManager.default.subpathsOfDirectory(atPath: bundleURL.path)),
            Set(expectedFiles + ["screenshots"]),
            "The bundle must hold the files its manifest names, and no others."
        )

        // The file names alone are not enough: the exported bytes must be the
        // captured ones, so a bundle that lost or rewrote a screenshot fails here.
        for screenshot in reopened.screenshots {
            let exportedBytes = try Data(
                contentsOf: bundleURL.appendingPathComponent("screenshots/\(screenshot.fileName)")
            )
            let capturedBytes = try Data(contentsOf: screenshot.fileURL)
            XCTAssertEqual(
                exportedBytes,
                capturedBytes,
                "The bundle must carry the captured bytes of \(screenshot.fileName)."
            )
        }

        let transcript = try String(contentsOf: bundleURL.appendingPathComponent("transcript.md"), encoding: .utf8)
        XCTAssertTrue(transcript.contains(script.transcript))
        XCTAssertTrue(transcript.contains("- **\(firstScreenshot.fileName)** at `00:31` linked to **Screenshot 1**"))
        XCTAssertTrue(transcript.contains("- **\(secondScreenshot.fileName)** at `01:19` linked to **Screenshot 2**"))

        let summary = try String(contentsOf: bundleURL.appendingPathComponent("summary.md"), encoding: .utf8)
        XCTAssertTrue(summary.contains("- **\(refinedIssue.title)**"), "The bundle must carry the tester's edit.")
        XCTAssertFalse(summary.contains(originalIssue.title), "The draft title must be gone after the edit.")
        XCTAssertTrue(summary.contains("  Screenshots: \(firstScreenshot.fileName)"))
        XCTAssertTrue(
            summary.contains(leftOutIssue.title),
            "The selection applies to GitHub and Jira only; the bundle keeps every issue."
        )

        // Nothing reached for an issue tracker.
        let gitHubExportCount = await harness.exportService.gitHubCallCount
        let jiraExportCount = await harness.exportService.jiraCallCount
        XCTAssertEqual(gitHubExportCount, 0)
        XCTAssertEqual(jiraExportCount, 0)
    }
}
