import AVFoundation
import XCTest
@testable import BugNarrator

@MainActor
final class MixedAudioRecorderTests: XCTestCase {
    func testTrackInsertionOffsetsDelayLaterMicrophoneStart() {
        let offsets = MixedAudioTrackInsertionOffsets(
            microphoneStartedAt: 42.150,
            systemAudioStartedAt: 42.000
        )

        XCTAssertEqual(offsets.systemAudioOffset, 0, accuracy: 0.000_001)
        XCTAssertEqual(offsets.microphoneOffset, 0.150, accuracy: 0.000_001)
        XCTAssertEqual(offsets.systemAudioInsertionTime.seconds, 0, accuracy: 0.000_001)
        XCTAssertEqual(offsets.microphoneInsertionTime.seconds, 0.150, accuracy: 0.000_01)
    }

    func testTrackInsertionOffsetsDelayLaterSystemAudioStart() {
        let offsets = MixedAudioTrackInsertionOffsets(
            microphoneStartedAt: 10.000,
            systemAudioStartedAt: 10.080
        )

        XCTAssertEqual(offsets.microphoneOffset, 0, accuracy: 0.000_001)
        XCTAssertEqual(offsets.systemAudioOffset, 0.080, accuracy: 0.000_001)
        XCTAssertEqual(offsets.microphoneInsertionTime.seconds, 0, accuracy: 0.000_001)
        XCTAssertEqual(offsets.systemAudioInsertionTime.seconds, 0.080, accuracy: 0.000_001)
    }

    func testStopRecordingLeavesTheSourcesForTheCallerToDelete() async throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let microphoneURL = rootDirectoryURL.appendingPathComponent("microphone.wav")
        let systemAudioURL = rootDirectoryURL.appendingPathComponent("system.wav")
        try writeSilentAudioFile(to: microphoneURL)
        try writeSilentAudioFile(to: systemAudioURL)

        let microphoneRecorder = MockAudioRecorder()
        microphoneRecorder.stopResults = [
            .success(RecordedAudio(fileURL: microphoneURL, duration: 0.1))
        ]
        let systemAudioRecorder = MockAudioRecorder()
        systemAudioRecorder.stopResults = [
            .success(RecordedAudio(fileURL: systemAudioURL, duration: 0.1))
        ]
        let recorder = MixedAudioRecorder(
            microphoneRecorder: microphoneRecorder,
            systemAudioRecorder: systemAudioRecorder,
            outputDirectoryURL: rootDirectoryURL
        )

        try await recorder.startRecording()
        let mixedAudio = try await recorder.stopRecording()

        XCTAssertTrue(FileManager.default.fileExists(atPath: mixedAudio.fileURL.path))
        XCTAssertEqual(mixedAudio.fileURL.pathExtension, "m4a")
        XCTAssertEqual(mixedAudio.replacedFileURLs, [microphoneURL, systemAudioURL])
        XCTAssertTrue(FileManager.default.fileExists(atPath: microphoneURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: systemAudioURL.path))
    }

    func testAMixThatFailsItsCheckIsNotReturnedAndNotLeftBehind() async throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }
        let urls = ["microphone.wav", "system.wav"].map { rootDirectoryURL.appendingPathComponent($0) }
        for url in urls { try writeSilentAudioFile(to: url) }
        let outputURL = rootDirectoryURL.appendingPathComponent("mix.m4a")
        var checkedAFile = false

        do {
            _ = try await MixedAudioRecorder.mixAudioFiles(
                microphoneAudio: RecordedAudio(fileURL: urls[0], duration: 0.1),
                systemAudio: RecordedAudio(fileURL: urls[1], duration: 0.1),
                outputURL: outputURL,
                insertionOffsets: .zero,
                verify: { url, _ in
                    checkedAFile = FileManager.default.fileExists(atPath: url.path)
                    throw AppError.recordingFailure("Too short.")
                }
            )
            XCTFail("Expected the check to stop the mix.")
        } catch {
            XCTAssertEqual(error as? AppError, .recordingFailure("Too short."))
        }

        XCTAssertTrue(checkedAFile)
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))
    }

    func testStopRecordingKeepsMicrophoneFileWhenSystemAudioStopFails() async throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let microphoneURL = rootDirectoryURL.appendingPathComponent("microphone.wav")
        try writeSilentAudioFile(to: microphoneURL)

        let microphoneRecorder = MockAudioRecorder()
        microphoneRecorder.stopResults = [
            .success(RecordedAudio(fileURL: microphoneURL, duration: 0.1))
        ]
        let systemAudioRecorder = MockAudioRecorder()
        systemAudioRecorder.stopResults = [
            .failure(AppError.recordingFailure("System audio failed to stop."))
        ]
        let recorder = MixedAudioRecorder(
            microphoneRecorder: microphoneRecorder,
            systemAudioRecorder: systemAudioRecorder,
            outputDirectoryURL: rootDirectoryURL
        )

        try await recorder.startRecording()
        do {
            _ = try await recorder.stopRecording()
            XCTFail("Expected stop to throw when system audio failed.")
        } catch {
            // Expected
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: microphoneURL.path))
    }

    func testStopRecordingLeavesNoMixOutputBehindWhenMixingFails() async throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let corruptURL = rootDirectoryURL.appendingPathComponent("corrupt.wav")
        try Data("not audio".utf8).write(to: corruptURL)

        let microphoneRecorder = MockAudioRecorder()
        microphoneRecorder.stopResults = [
            .success(RecordedAudio(fileURL: corruptURL, duration: 0.1))
        ]
        let systemAudioRecorder = MockAudioRecorder()
        systemAudioRecorder.stopResults = [
            .success(RecordedAudio(fileURL: corruptURL, duration: 0.1))
        ]
        let recorder = MixedAudioRecorder(
            microphoneRecorder: microphoneRecorder,
            systemAudioRecorder: systemAudioRecorder,
            outputDirectoryURL: rootDirectoryURL
        )

        try await recorder.startRecording()
        do {
            _ = try await recorder.stopRecording()
            XCTFail("Expected mixed recording stop to throw on a corrupt source.")
        } catch {
            // Expected — mixing should not succeed on a corrupt source.
        }

        let contents = try FileManager.default.contentsOfDirectory(
            at: rootDirectoryURL,
            includingPropertiesForKeys: nil
        )
        let leftoverMixFiles = contents.filter { $0.pathExtension == "m4a" }
        XCTAssertTrue(
            leftoverMixFiles.isEmpty,
            "Expected no mixed-recording artifact after a failed stop, found: \(leftoverMixFiles)"
        )
        XCTAssertTrue(contents.contains { $0.lastPathComponent == "corrupt.wav" }, "The source must be kept")
    }

    func testStopRecordingKeepsSystemAudioFileWhenMicrophoneStopFails() async throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let systemAudioURL = rootDirectoryURL.appendingPathComponent("system.wav")
        try writeSilentAudioFile(to: systemAudioURL)

        let microphoneRecorder = MockAudioRecorder()
        microphoneRecorder.stopResults = [
            .failure(AppError.recordingFailure("Microphone failed to stop."))
        ]
        let systemAudioRecorder = MockAudioRecorder()
        systemAudioRecorder.stopResults = [
            .success(RecordedAudio(fileURL: systemAudioURL, duration: 0.1))
        ]
        let recorder = MixedAudioRecorder(
            microphoneRecorder: microphoneRecorder,
            systemAudioRecorder: systemAudioRecorder,
            outputDirectoryURL: rootDirectoryURL
        )

        try await recorder.startRecording()
        do {
            _ = try await recorder.stopRecording()
            XCTFail("Expected stop to throw when microphone failed.")
        } catch {
            // Expected
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: systemAudioURL.path))
    }

    func testStopRecordingStartsBothSourceStopsBeforeEitherCompletes() async throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let microphoneURL = rootDirectoryURL.appendingPathComponent("microphone.wav")
        let systemAudioURL = rootDirectoryURL.appendingPathComponent("system.wav")
        try writeSilentAudioFile(to: microphoneURL)
        try writeSilentAudioFile(to: systemAudioURL)

        let microphoneRecorder = MockAudioRecorder()
        microphoneRecorder.suspendStop = true
        let systemAudioRecorder = MockAudioRecorder()
        systemAudioRecorder.suspendStop = true
        let recorder = MixedAudioRecorder(
            microphoneRecorder: microphoneRecorder,
            systemAudioRecorder: systemAudioRecorder,
            outputDirectoryURL: rootDirectoryURL
        )

        try await recorder.startRecording()
        let stopTask = Task {
            try await recorder.stopRecording()
        }

        await waitForStopCalls(microphoneRecorder: microphoneRecorder, systemAudioRecorder: systemAudioRecorder)

        XCTAssertEqual(microphoneRecorder.stopCallCount, 1)
        XCTAssertEqual(systemAudioRecorder.stopCallCount, 1)

        microphoneRecorder.resumeStop(with: .success(RecordedAudio(fileURL: microphoneURL, duration: 0.1)))
        systemAudioRecorder.resumeStop(with: .success(RecordedAudio(fileURL: systemAudioURL, duration: 0.1)))

        let mixedAudio = try await stopTask.value
        XCTAssertTrue(FileManager.default.fileExists(atPath: mixedAudio.fileURL.path))
    }

    func testStopRecordingKeepsBothSourcesWhenTheMixTimesOut() async throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }
        let urls = ["microphone.wav", "system.wav"].map { rootDirectoryURL.appendingPathComponent($0) }
        // Long enough that the export cannot finish before the limit cancels it.
        for url in urls { try writeSilentAudioFile(to: url, repeats: 3_000) }
        let recorders = urls.map { url in
            let recorder = MockAudioRecorder()
            recorder.stopResults = [.success(RecordedAudio(fileURL: url, duration: 300))]
            return recorder
        }
        let recorder = MixedAudioRecorder(
            microphoneRecorder: recorders[0],
            systemAudioRecorder: recorders[1],
            outputDirectoryURL: rootDirectoryURL,
            mixTimeLimit: { _ in 0.001 }
        )

        try await recorder.startRecording()
        do {
            _ = try await recorder.stopRecording()
            XCTFail("Expected the mix to time out.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("took too long"), error.localizedDescription)
        }

        let left = try FileManager.default.contentsOfDirectory(atPath: rootDirectoryURL.path)
        XCTAssertEqual(left.sorted(), ["microphone.wav", "system.wav"])
    }

    func testStopRecordingKeepsWhateverIsOnDiskWhenBothSourcesFail() async throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }
        let url = rootDirectoryURL.appendingPathComponent("microphone.wav")
        try writeSilentAudioFile(to: url)
        let recorder = MixedAudioRecorder(
            microphoneRecorder: MockAudioRecorder(), // No stop result: the stop fails.
            systemAudioRecorder: MockAudioRecorder(),
            outputDirectoryURL: rootDirectoryURL
        )

        try await recorder.startRecording()
        let result = try? await recorder.stopRecording()

        XCTAssertNil(result)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testAnExportThatNeverAnswersIsStillEnded() async {
        do {
            try await MixedAudioRecorder.runExport(timeLimit: 0.01, cancelGracePeriod: 0.01, start: { _ in }, cancel: {})
            XCTFail("Expected the export to time out.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("took too long"), error.localizedDescription)
        }
    }

    func testTheMixTimeLimitGrowsWithTheRecordingAndHasAFloor() {
        XCTAssertGreaterThanOrEqual(MixedAudioRecorder.defaultMixTimeLimit(forDuration: 0), 60)
        // 50 seconds was measured for an hour of audio on a busy Mac.
        XCTAssertGreaterThanOrEqual(MixedAudioRecorder.defaultMixTimeLimit(forDuration: 3_600), 50 * 5)
    }

    func testAMixShorterThanItsSourcesIsNotAccepted() throws {
        let rootDirectoryURL = temporaryDirectoryURL()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }
        let url = rootDirectoryURL.appendingPathComponent("mix.wav")
        try writeSilentAudioFile(to: url, repeats: 20)

        XCTAssertNoThrow(try MixedAudioRecorder.verifyMix(at: url, expectedDuration: 2))
        XCTAssertThrowsError(try MixedAudioRecorder.verifyMix(at: url, expectedDuration: 3))
    }

    private func temporaryDirectoryURL() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func writeSilentAudioFile(to url: URL, repeats: Int = 1) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4_410))
        buffer.frameLength = 4_410
        for _ in 0..<repeats { try file.write(from: buffer) }
    }

    private func waitForStopCalls(
        microphoneRecorder: MockAudioRecorder,
        systemAudioRecorder: MockAudioRecorder,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        for _ in 0..<20 {
            if microphoneRecorder.stopCallCount == 1, systemAudioRecorder.stopCallCount == 1 {
                return
            }

            await Task.yield()
        }

        XCTFail(
            "Expected both mixed recorder sources to begin stopping.",
            file: file,
            line: line
        )
    }
}
