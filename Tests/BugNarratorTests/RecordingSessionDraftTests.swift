import AVFAudio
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
            audioFileURLs: { _ in [audio] }
        )

        XCTAssertEqual(recovered.count, 1)
        XCTAssertTrue(recovered[0].audioAvailable)
        XCTAssertEqual(recovered[0].draft.screenshots, draft.screenshots,
                       "The screenshot references are retained")
        XCTAssertEqual(InterruptedRecordingRecovery.retry(for: recovered[0]), .ready(audioFileURLs: [audio]))
    }

    func testAMissingAudioFileIsReportedButTheDraftAndItsScreenshotsAreKept() {
        let draft = makeDraft()

        let recovered = InterruptedRecordingRecovery.recover(
            drafts: [draft],
            completedSessionIDs: [],
            audioFileURLs: { _ in [] }
        )

        XCTAssertEqual(recovered.count, 1)
        XCTAssertFalse(recovered[0].audioAvailable)
        XCTAssertEqual(recovered[0].draft, draft)
        XCTAssertEqual(InterruptedRecordingRecovery.retry(for: recovered[0]), .missingAudio)
    }

    func testAFailedRetryKeepsTheDraftAndOnlySuccessRetiresIt() {
        XCTAssertTrue(InterruptedRecordingRecovery.keepsDraft(after: .failed(AppError.networkFailure)))
        XCTAssertFalse(InterruptedRecordingRecovery.keepsDraft(after: .succeeded()))
    }

    func testADraftWhoseSessionAlreadyCompletedIsNotOffered() {
        let completed = UUID()
        let recovered = InterruptedRecordingRecovery.recover(
            drafts: [makeDraft(sessionID: completed), makeDraft()],
            completedSessionIDs: [completed],
            audioFileURLs: { _ in [] }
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
            audioFileURLs: { _ in [] }
        )

        XCTAssertEqual(recovered.map(\.draft.sessionID), [first, second])
    }

    @MainActor
    func testRecoveredDraftsShowAudioAvailabilityAndRetireCompletedDrafts() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-Recovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let artifacts = MockArtifactsService(rootDirectoryURL: root)
        let withAudio = UUID()
        let withoutAudio = UUID()
        let completed = UUID()
        let audioDirectory = try artifacts.createArtifactsDirectory(for: withAudio)
        try Data("synthetic audio".utf8).write(to: audioDirectory.appendingPathComponent("recording.m4a"))
        let silentDirectory = try artifacts.createArtifactsDirectory(for: withoutAudio)
        let completedDirectory = try artifacts.createArtifactsDirectory(for: completed)
        try artifacts.saveDraft(RecordingSessionDraft(sessionID: withAudio, artifactsDirectoryURL: audioDirectory))
        try artifacts.saveDraft(RecordingSessionDraft(sessionID: withoutAudio, artifactsDirectoryURL: silentDirectory))
        try artifacts.saveDraft(RecordingSessionDraft(sessionID: completed, artifactsDirectoryURL: completedDirectory))

        let recovery = RecoveredRecordingDraftRecovery(artifactsService: artifacts)
        let recovered = recovery.recoveredDrafts(completedSessionIDs: [completed])

        XCTAssertEqual(Set(recovered.map(\.draft.sessionID)), [withAudio, withoutAudio])
        XCTAssertTrue(recovered.first { $0.draft.sessionID == withAudio }?.audioAvailable == true)
        XCTAssertFalse(recovered.first { $0.draft.sessionID == withoutAudio }?.audioAvailable == true)
        XCTAssertEqual(artifacts.removedDraftSessionIDs, [completed])
    }

    @MainActor
    func testARetryThatFailsKeepsTheDraftAndASuccessRetiresIt() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-Recovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let artifacts = MockArtifactsService(rootDirectoryURL: root)
        let sessionID = UUID()
        let directory = try artifacts.createArtifactsDirectory(for: sessionID)
        try writeWAV(to: directory.appendingPathComponent("recording.wav"))
        let draft = RecordingSessionDraft(sessionID: sessionID, artifactsDirectoryURL: directory)
        try artifacts.saveDraft(draft)
        let recovery = RecoveredRecordingDraftRecovery(artifactsService: artifacts)
        let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)

        let failed = await recovery.retry(recovered) { _ in
            throw AppError.transcriptionFailure("synthetic")
        }
        guard case .failed(let error) = failed else { return XCTFail("Expected a failure.") }
        XCTAssertEqual(error as? AppError, .transcriptionFailure("synthetic"), "The reason reaches the caller")
        XCTAssertEqual(artifacts.loadDrafts(), [draft])
        XCTAssertEqual(artifacts.removedDraftSessionIDs, [])

        var retriedURL: URL?
        let succeeded = await recovery.retry(recovered) { url in
            retriedURL = url
        }
        guard case .succeeded = succeeded else { return XCTFail("Expected success.") }
        XCTAssertEqual(retriedURL?.lastPathComponent, "recording.wav")
        XCTAssertEqual(artifacts.loadDrafts(), [])
        XCTAssertEqual(artifacts.removedDraftSessionIDs, [sessionID])
    }

    @MainActor
    func testARetryWhoseAudioCannotBeMovedKeepsTheDraftThatNamesIt() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("DraftMove-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let artifacts = MockArtifactsService(rootDirectoryURL: base.appendingPathComponent("SessionAssets"))
        let sessionID = UUID()
        let folder = try artifacts.createArtifactsDirectory(for: sessionID)
        try writeWAV(to: base.appendingPathComponent("mic.wav"))
        // The name is taken, so the move fails.
        try Data("x".utf8).write(to: folder.appendingPathComponent("mic.wav"))
        let draft = RecordingSessionDraft(sessionID: sessionID, artifactsDirectoryURL: folder, audioFileNames: ["mic.wav"])
        try artifacts.saveDraft(draft)
        let recovery = RecoveredRecordingDraftRecovery(artifactsService: artifacts)
        let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)

        guard case .succeeded = await recovery.retry(recovered, using: { _ in }) else {
            return XCTFail("Expected success.")
        }

        XCTAssertEqual(artifacts.loadDrafts(), [draft])
        XCTAssertEqual(recovery.recoveredDrafts(completedSessionIDs: [sessionID]), [])
    }

    @MainActor
    func testMissingAudioRetryFailsWithoutTranscribingOrRemovingTheDraft() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-Recovery-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let artifacts = MockArtifactsService(rootDirectoryURL: root)
        let sessionID = UUID()
        let directory = try artifacts.createArtifactsDirectory(for: sessionID)
        let draft = RecordingSessionDraft(sessionID: sessionID, artifactsDirectoryURL: directory)
        try artifacts.saveDraft(draft)
        let recovery = RecoveredRecordingDraftRecovery(artifactsService: artifacts)
        let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)

        var called = false
        let outcome = await recovery.retry(recovered) { _ in
            called = true
        }

        guard case .missingAudio = outcome else { return XCTFail("Expected missing audio.") }
        XCTAssertFalse(called)
        XCTAssertEqual(artifacts.loadDrafts(), [draft])
        XCTAssertEqual(artifacts.removedDraftSessionIDs, [])
    }

    // Recordings interrupted before a stop

    /// Starts a session with the real storage service, writes the audio where the
    /// recorders write it, and never stops: what a crash leaves on disk.
    @MainActor
    private func interruptRecording(
        in root: URL,
        fileNames: [String],
        writeAudio: (URL) throws -> Void
    ) async throws -> (service: SessionArtifactsService, audioURLs: [URL]) {
        let recordings = root.appendingPathComponent("RecoveredRecordings", isDirectory: true)
        try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
        let audioURLs = fileNames.map { recordings.appendingPathComponent($0) }
        try audioURLs.forEach(writeAudio)

        let sessionAssets = root.appendingPathComponent("SessionAssets", isDirectory: true)
        let audioRecorder = MockAudioRecorder()
        audioRecorder.activeRecordingFileURLs = audioURLs
        let controller = RecordingSessionController(
            audioRecorder: audioRecorder,
            microphonePermissionService: MicrophonePermissionService(permissionAccess: audioRecorder),
            artifactsService: SessionArtifactsService(rootDirectoryURL: sessionAssets),
            recordingTimer: RecordingTimerViewModel()
        )
        guard case .started = await controller.startSession(statusPhase: .idle, activityReason: "Test") else {
            throw AppError.recordingFailure("The test recording did not start.")
        }
        controller.stopTimer(resetElapsed: true)
        controller.endActivity()
        return (SessionArtifactsService(rootDirectoryURL: sessionAssets), audioURLs)
    }

    private func makeRoot() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-Interrupted-\(UUID().uuidString)", isDirectory: true)
    }

    private func writeWAV(to url: URL, seconds: Int = 1) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100))
        buffer.frameLength = 44_100
        let file = try AVAudioFile(forWriting: url, settings: AudioRecorderCaptureFormat.wavPCM.recordingSettings)
        for _ in 0..<seconds { try file.write(from: buffer) }
    }

    /// A WAV file whose writer was killed: all the audio is there, but the sizes at
    /// the front still say it is empty.
    private func writeUnfinishedWAV(to url: URL, seconds: Int = 1) throws {
        try writeWAV(to: url, seconds: seconds)
        var bytes = try Data(contentsOf: url)
        let dataChunk = try XCTUnwrap(bytes.range(of: Data("data".utf8)))
        bytes.replaceSubrange(dataChunk.upperBound..<dataChunk.upperBound + 4, with: Data(count: 4))
        try bytes.write(to: url)
        XCTAssertEqual(try? AVAudioFile(forReading: url).length, 0, "The fixture must read as empty")
    }

    @MainActor
    func testARecordingInterruptedBeforeAStopIsFoundRepairedAndKept() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (service, audioURLs) = try await interruptRecording(in: root, fileNames: ["interrupted.wav"]) {
            try writeUnfinishedWAV(to: $0, seconds: 2)
        }
        let original = try Data(contentsOf: audioURLs[0])
        let recovery = RecoveredRecordingDraftRecovery(artifactsService: service)
        let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)
        XCTAssertTrue(recovered.audioAvailable)

        let failed = await recovery.retry(recovered) { _ in throw AppError.networkFailure }
        guard case .failed = failed else { return XCTFail("Expected a failure.") }
        XCTAssertEqual(try Data(contentsOf: audioURLs[0]), original, "A failed retry must not touch the recording")
        XCTAssertEqual(service.loadDrafts().count, 1)

        var frames: AVAudioFramePosition = 0
        let succeeded = await recovery.retry(recovered) { url in
            frames = try AVAudioFile(forReading: url).length
        }
        guard case .succeeded = succeeded else { return XCTFail("Expected success, got \(succeeded)") }
        XCTAssertEqual(frames, 88_200)
        let kept = recovered.draft.artifactsDirectoryURL.appendingPathComponent("interrupted.wav")
        XCTAssertEqual(try Data(contentsOf: kept), original, "The recording is kept with its session")
        XCTAssertEqual(service.loadDrafts(), [])
    }

    @MainActor
    func testInterruptedMicrophoneAndSystemAudioAreMixedForTheRetry() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (service, audioURLs) = try await interruptRecording(in: root, fileNames: ["mic.wav", "system.wav"]) {
            try writeUnfinishedWAV(to: $0)
        }
        let recovery = RecoveredRecordingDraftRecovery(artifactsService: service)
        let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)
        XCTAssertEqual(recovered.audioFileURLs, audioURLs)

        var frames: AVAudioFramePosition = 0
        let outcome = await recovery.retry(recovered) { url in
            frames = try AVAudioFile(forReading: url).length
        }
        guard case .succeeded = outcome else { return XCTFail("Expected success, got \(outcome)") }
        XCTAssertGreaterThan(frames, 0)
    }

    @MainActor
    func testAnUnreadableInterruptedRecordingSaysWhyAndIsNotDeleted() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (service, audioURLs) = try await interruptRecording(in: root, fileNames: ["cut-off.m4a"]) {
            try Data("no index was written".utf8).write(to: $0)
        }
        let recovery = RecoveredRecordingDraftRecovery(artifactsService: service)
        let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)

        let outcome = await recovery.retry(recovered) { _ in XCTFail("Nothing playable to transcribe") }

        guard case .failed(let error) = outcome else { return XCTFail("Expected a failure.") }
        XCTAssertTrue(((error as? AppError)?.userMessage ?? "").contains("cut-off.m4a"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: audioURLs[0].path))
        XCTAssertEqual(service.loadDrafts().count, 1)
    }

    @MainActor
    func testAnEmptyOrMissingTrackDoesNotBlockTheOtherAndIsReported() async throws {
        for emptyTrackExists in [true, false] {
            let root = makeRoot()
            defer { try? FileManager.default.removeItem(at: root) }
            let (service, _) = try await interruptRecording(in: root, fileNames: ["mic.wav", "system.wav"]) { url in
                if url.lastPathComponent == "mic.wav" {
                    try writeUnfinishedWAV(to: url)
                } else if emptyTrackExists {
                    try Data().write(to: url)
                }
            }
            let recovery = RecoveredRecordingDraftRecovery(artifactsService: service)
            let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)

            var frames: AVAudioFramePosition = 0
            let outcome = await recovery.retry(recovered) { frames = try AVAudioFile(forReading: $0).length }

            guard case .succeeded(let unused) = outcome else { return XCTFail("Expected success, got \(outcome)") }
            XCTAssertEqual(frames, 44_100)
            XCTAssertEqual(unused, ["system.wav"])
        }
    }

    @MainActor
    func testAnInterruptedRecordingOver4GBIsReadToItsEnd() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileSize: UInt64 = 4_500_000_000
        var audioStart: UInt64 = 0
        let (service, _) = try await interruptRecording(in: root, fileNames: ["long.wav"]) { url in
            try writeUnfinishedWAV(to: url)
            audioStart = UInt64(try Data(contentsOf: url).count - 88_200)
            // Extended without writing: the added silence takes no disk space.
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: fileSize)
            try handle.close()
        }
        let recovery = RecoveredRecordingDraftRecovery(artifactsService: service)
        let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)

        var frames: AVAudioFramePosition = 0
        let outcome = await recovery.retry(recovered) { frames = try AVAudioFile(forReading: $0).length }

        guard case .succeeded = outcome else { return XCTFail("Expected success, got \(outcome)") }
        XCTAssertEqual(UInt64(frames), (fileSize - audioStart) / 2)
    }

    @MainActor
    func testARecordingOver4GBThatCannotBeReadInFullFailsAndIsKept() async throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (service, audioURLs) = try await interruptRecording(in: root, fileNames: ["long.wav"]) { url in
            try writeUnfinishedWAV(to: url)
            let handle = try FileHandle(forWritingTo: url)
            try handle.seek(toOffset: 12)
            try handle.write(contentsOf: Data("LIST".utf8))
            try handle.truncate(atOffset: 4_500_000_000)
            try handle.close()
        }
        let recovery = RecoveredRecordingDraftRecovery(artifactsService: service)
        let recovered = try XCTUnwrap(recovery.recoveredDrafts(completedSessionIDs: []).first)

        let outcome = await recovery.retry(recovered) { _ in XCTFail("A cut-off recording must not be transcribed") }

        guard case .failed(let error) = outcome else { return XCTFail("Expected a failure, got \(outcome)") }
        XCTAssertTrue(error.localizedDescription.contains("4 GB"), error.localizedDescription)
        XCTAssertTrue(FileManager.default.fileExists(atPath: audioURLs[0].path))
        XCTAssertEqual(service.loadDrafts().count, 1)
    }

    func testADraftCannotPointOutsideTheRecordingsFolder() throws {
        let root = makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = SessionArtifactsService(rootDirectoryURL: root.appendingPathComponent("SessionAssets"))
        try Data("private".utf8).write(to: root.appendingPathComponent("private.wav"))

        let draft = RecordingSessionDraft(
            sessionID: UUID(),
            artifactsDirectoryURL: root,
            audioFileNames: ["../private.wav"]
        )
        XCTAssertEqual(service.interruptedAudioURLs(for: draft), [])
    }

    func testADraftSavedBeforeAudioFilesWereRecordedStillLoads() throws {
        let draft = RecordingSessionDraft(sessionID: UUID(), artifactsDirectoryURL: URL(fileURLWithPath: "/tmp/session"))
        let data = try JSONEncoder().encode(draft)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("audioFileNames"))
        XCTAssertNil(try JSONDecoder().decode(RecordingSessionDraft.self, from: data).audioFileNames)
    }
}
