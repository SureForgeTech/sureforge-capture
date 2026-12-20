import Foundation
import XCTest
@testable import BugNarrator

final class InterruptedRecordingRecoveryTests: XCTestCase {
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
}
