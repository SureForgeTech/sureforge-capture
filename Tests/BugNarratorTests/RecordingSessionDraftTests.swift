import XCTest
@testable import BugNarrator

final class RecordingSessionDraftTests: XCTestCase {
    func testDraftPreservesRecordingArtifactsAndTimelineState() {
        let sessionID = UUID()
        let markerID = UUID()
        let screenshotID = UUID()
        let marker = SessionMarker(
            id: markerID,
            index: 1,
            elapsedTime: 12,
            createdAt: Date(timeIntervalSince1970: 100),
            title: "Checkout failed",
            note: "Clicked Pay.",
            screenshotID: screenshotID
        )
        let screenshot = SessionScreenshot(
            id: screenshotID,
            createdAt: Date(timeIntervalSince1970: 101),
            elapsedTime: 12,
            filePath: "/tmp/capture.png",
            associatedMarkerID: markerID
        )

        let draft = RecordingSessionDraft(
            sessionID: sessionID,
            artifactsDirectoryURL: URL(fileURLWithPath: "/tmp/session", isDirectory: true),
            markers: [marker],
            screenshots: [screenshot]
        )

        XCTAssertEqual(draft.sessionID, sessionID)
        XCTAssertEqual(draft.artifactsDirectoryURL.path, "/tmp/session")
        XCTAssertEqual(draft.markers, [marker])
        XCTAssertEqual(draft.screenshots, [screenshot])
    }

    func testDraftRoundTripsThroughJSONSoAnInterruptedRunCanBeRecovered() throws {
        let marker = SessionMarker(
            id: UUID(),
            index: 1,
            elapsedTime: 12,
            createdAt: Date(timeIntervalSince1970: 100),
            title: "Checkout failed",
            note: "Clicked Pay.",
            screenshotID: nil
        )
        let draft = RecordingSessionDraft(
            sessionID: UUID(),
            artifactsDirectoryURL: URL(fileURLWithPath: "/tmp/session", isDirectory: true),
            markers: [marker]
        )

        let data = try JSONEncoder().encode(draft)
        let decoded = try JSONDecoder().decode(RecordingSessionDraft.self, from: data)

        XCTAssertEqual(decoded, draft)
    }

    // Recovery planner (#1480)

    private func makeDraft(sessionID: UUID = UUID()) -> RecordingSessionDraft {
        let screenshot = SessionScreenshot(
            id: UUID(),
            createdAt: Date(timeIntervalSince1970: 5),
            elapsedTime: 5,
            filePath: "/tmp/capture-1-00-05.png",
            associatedMarkerID: nil
        )
        return RecordingSessionDraft(
            sessionID: sessionID,
            artifactsDirectoryURL: URL(fileURLWithPath: "/tmp/\(sessionID.uuidString)", isDirectory: true),
            markers: [],
            screenshots: [screenshot]
        )
    }

    func testASyntheticDraftWithAudioIsRecoveredAndReadyToRetry() {
        let draft = makeDraft()
        let audio = draft.artifactsDirectoryURL.appendingPathComponent("recording.m4a")

        let recovered = InterruptedRecordingRecovery.recover(
            drafts: [draft],
            completedSessionIDs: [],
            audioFileURL: { _ in audio }
        )

        XCTAssertEqual(recovered.count, 1)
        XCTAssertTrue(recovered[0].audioAvailable)
        XCTAssertEqual(recovered[0].draft.screenshots, draft.screenshots,
                       "The screenshot references are retained")
        XCTAssertEqual(InterruptedRecordingRecovery.retry(for: recovered[0]), .ready(audioFileURL: audio))
    }

    func testAMissingAudioFileIsReportedButTheDraftAndItsScreenshotsAreKept() {
        let draft = makeDraft()

        let recovered = InterruptedRecordingRecovery.recover(
            drafts: [draft],
            completedSessionIDs: [],
            audioFileURL: { _ in nil }
        )

        XCTAssertEqual(recovered.count, 1)
        XCTAssertFalse(recovered[0].audioAvailable)
        XCTAssertEqual(recovered[0].draft, draft)
        XCTAssertEqual(InterruptedRecordingRecovery.retry(for: recovered[0]), .missingAudio)
    }

    func testAFailedRetryKeepsTheDraftAndOnlySuccessRetiresIt() {
        XCTAssertTrue(InterruptedRecordingRecovery.keepsDraft(after: .failed))
        XCTAssertFalse(InterruptedRecordingRecovery.keepsDraft(after: .succeeded))
    }

    func testADraftWhoseSessionAlreadyCompletedIsNotOffered() {
        let completed = UUID()
        let recovered = InterruptedRecordingRecovery.recover(
            drafts: [makeDraft(sessionID: completed), makeDraft()],
            completedSessionIDs: [completed],
            audioFileURL: { _ in nil }
        )

        XCTAssertEqual(recovered.count, 1)
        XCTAssertNotEqual(recovered[0].draft.sessionID, completed)
    }

    func testRecoveryOrdersDraftsDeterministically() {
        let first = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let second = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!

        let recovered = InterruptedRecordingRecovery.recover(
            drafts: [makeDraft(sessionID: second), makeDraft(sessionID: first)],
            completedSessionIDs: [],
            audioFileURL: { _ in nil }
        )

        XCTAssertEqual(recovered.map(\.draft.sessionID), [first, second])
    }
}
