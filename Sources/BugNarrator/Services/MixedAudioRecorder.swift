@preconcurrency import AVFoundation
import Foundation
import os

@MainActor
final class MixedAudioRecorder: AudioRecording {
    private let recordingLogger = DiagnosticsLogger(category: .recording)
    private let microphoneRecorder: any AudioRecording
    private let systemAudioRecorder: any AudioRecording
    private let outputDirectoryURL: URL
    private let mixTimeLimit: (TimeInterval) -> TimeInterval

    private var isRecording = false
    private var isStopping = false
    private var sourceStartTimes: MixedAudioSourceStartTimes?

    init(
        microphoneRecorder: any AudioRecording,
        systemAudioRecorder: any AudioRecording,
        outputDirectoryURL: URL = AppSupportLocation.appDirectory()
            .appendingPathComponent("RecoveredRecordings", isDirectory: true),
        mixTimeLimit: @escaping (TimeInterval) -> TimeInterval = MixedAudioRecorder.defaultMixTimeLimit
    ) {
        self.microphoneRecorder = microphoneRecorder
        self.systemAudioRecorder = systemAudioRecorder
        self.outputDirectoryURL = outputDirectoryURL
        self.mixTimeLimit = mixTimeLimit
    }

    var currentDuration: TimeInterval {
        max(microphoneRecorder.currentDuration, systemAudioRecorder.currentDuration)
    }

    var activeRecordingFileURLs: [URL] {
        microphoneRecorder.activeRecordingFileURLs + systemAudioRecorder.activeRecordingFileURLs
    }

    var requiresMicrophonePermission: Bool {
        true
    }

    func validateRecordingPrerequisites() async -> AppError? {
        if let microphoneError = await microphoneRecorder.validateRecordingPrerequisites() {
            return microphoneError
        }

        return await systemAudioRecorder.validateRecordingPrerequisites()
    }

    func validateRecordingActivation() async -> AppError? {
        if let microphoneError = await microphoneRecorder.validateRecordingActivation() {
            return microphoneError
        }

        return await systemAudioRecorder.validateRecordingActivation()
    }

    func startRecording() async throws {
        guard !isRecording else {
            throw AppError.recordingFailure("A recording session is already active.")
        }

        do {
            try await systemAudioRecorder.startRecording()
            let systemAudioStartedAt = ProcessInfo.processInfo.systemUptime
            do {
                try await microphoneRecorder.startRecording()
            } catch {
                await systemAudioRecorder.cancelRecording(preserveFile: false)
                sourceStartTimes = nil
                throw error
            }
            let microphoneStartedAt = ProcessInfo.processInfo.systemUptime
            sourceStartTimes = MixedAudioSourceStartTimes(
                microphoneStartedAt: microphoneStartedAt,
                systemAudioStartedAt: systemAudioStartedAt
            )
            isRecording = true
            recordingLogger.info(
                "mixed_recording_started",
                "Microphone and system audio recording started successfully.",
                metadata: [
                    "microphone_start_offset_seconds": String(
                        format: "%.3f",
                        sourceStartTimes?.insertionOffsets.microphoneOffset ?? 0
                    )
                ]
            )
        } catch let error as AppError {
            recordingLogger.error("mixed_recording_start_failed", error.userMessage)
            throw error
        } catch {
            recordingLogger.error("mixed_recording_start_failed", error.localizedDescription)
            throw AppError.recordingFailure(error.localizedDescription)
        }
    }

    /// Throws without deleting anything that was captured: when a source fails to
    /// stop or the mix fails, every source file stays where the session's draft
    /// says it is, so the recording can be retried from the session library.
    func stopRecording() async throws -> RecordedAudio {
        guard isRecording, !isStopping else {
            throw AppError.recordingFailure("There is no active recording.")
        }

        isStopping = true
        defer {
            isStopping = false
            isRecording = false
            sourceStartTimes = nil
        }

        async let systemStopResult = stopSystemAudioRecorder()
        async let microphoneStopResult = stopMicrophoneRecorder()
        let (systemResult, microphoneResult) = await (systemStopResult, microphoneStopResult)

        if case .failure(let sysErr) = systemResult, case .failure(let micErr) = microphoneResult {
            recordingLogger.error(
                "mixed_recording_both_failed",
                "Both audio sources failed to stop.",
                metadata: [
                    "system_error": sysErr.localizedDescription,
                    "microphone_error": micErr.localizedDescription,
                ]
            )
        }

        let systemAudio = try systemResult.get()
        let microphoneAudio = try microphoneResult.get()

        let outputURL = makeMixedRecordingURL()
        let insertionOffsets = sourceStartTimes?.insertionOffsets ?? .zero
        let sourceFileURLs = [microphoneAudio.fileURL, systemAudio.fileURL]
        let mixedAudio = try await Self.mixAudioFiles(
            microphoneAudio: microphoneAudio,
            systemAudio: systemAudio,
            outputURL: outputURL,
            insertionOffsets: insertionOffsets,
            timeLimit: mixTimeLimit
        )

        removeSourceAudioFiles(sourceFileURLs, preserving: mixedAudio.fileURL)

        recordingLogger.info(
            "mixed_recording_stopped",
            "Microphone and system audio recording finished successfully.",
            metadata: [
                "file_name": mixedAudio.fileURL.lastPathComponent,
                "duration_seconds": String(format: "%.2f", mixedAudio.duration)
            ]
        )

        return mixedAudio
    }

    private func stopSystemAudioRecorder() async -> Result<RecordedAudio, Error> {
        do {
            return .success(try await systemAudioRecorder.stopRecording())
        } catch {
            return .failure(error)
        }
    }

    private func stopMicrophoneRecorder() async -> Result<RecordedAudio, Error> {
        do {
            return .success(try await microphoneRecorder.stopRecording())
        } catch {
            return .failure(error)
        }
    }

    private func removeSourceAudioFiles(_ sourceURLs: [URL], preserving outputURL: URL) {
        let preservedURL = outputURL.standardizedFileURL
        for sourceURL in sourceURLs where sourceURL.standardizedFileURL != preservedURL {
            try? FileManager.default.removeItem(at: sourceURL)
        }
    }

    func cancelRecording(preserveFile: Bool) async {
        guard isRecording else {
            return
        }

        // Allow cancel to override a hung stop so the user is never trapped.
        isStopping = false
        isRecording = false
        sourceStartTimes = nil
        await microphoneRecorder.cancelRecording(preserveFile: preserveFile)
        await systemAudioRecorder.cancelRecording(preserveFile: preserveFile)
    }

    /// How long a mix may take. An hour of audio took up to 50 seconds on a busy
    /// Mac; this allows it 8 minutes, and still ends an export that is stuck.
    nonisolated static func defaultMixTimeLimit(forDuration duration: TimeInterval) -> TimeInterval {
        120 + max(0, duration) * 0.1
    }

    /// Returns only a mix that was read back and has the full length, so a caller
    /// may delete the sources afterwards. The sources themselves are only read.
    static func mixAudioFiles(
        microphoneAudio: RecordedAudio,
        systemAudio: RecordedAudio,
        outputURL: URL,
        insertionOffsets: MixedAudioTrackInsertionOffsets,
        timeLimit: (TimeInterval) -> TimeInterval = MixedAudioRecorder.defaultMixTimeLimit
    ) async throws -> RecordedAudio {
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: outputURL)

        var mixSucceeded = false
        defer {
            if !mixSucceeded {
                try? FileManager.default.removeItem(at: outputURL)
            }
        }

        let composition = AVMutableComposition()
        var mixParameters: [AVAudioMixInputParameters] = []

        try await addAudioTrack(
            fileURL: systemAudio.fileURL,
            to: composition,
            volume: 1.0,
            insertionTime: insertionOffsets.systemAudioInsertionTime,
            mixParameters: &mixParameters
        )
        try await addAudioTrack(
            fileURL: microphoneAudio.fileURL,
            to: composition,
            volume: 1.0,
            insertionTime: insertionOffsets.microphoneInsertionTime,
            mixParameters: &mixParameters
        )

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = mixParameters

        guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw AppError.recordingFailure("The mixed audio file could not be prepared.")
        }

        exportSession.outputURL = outputURL
        exportSession.outputFileType = .m4a
        exportSession.audioMix = audioMix

        let exportBridge = MixedAssetExportSessionBridge(exportSession)
        let expectedDuration = composition.duration.seconds
        try await runExport(
            timeLimit: timeLimit(expectedDuration),
            start: { finish in
                exportBridge.session.exportAsynchronously {
                    switch exportBridge.session.status {
                    case .completed:
                        finish(.success(()))
                    case .cancelled:
                        // Only the time limit cancels an export.
                        finish(.failure(mixTimedOutError))
                    default:
                        finish(.failure(
                            exportBridge.session.error ?? AppError.recordingFailure("The mixed audio export did not complete.")
                        ))
                    }
                }
            },
            cancel: { exportBridge.session.cancelExport() }
        )
        try verifyMix(at: outputURL, expectedDuration: expectedDuration)

        mixSucceeded = true
        return RecordedAudio(
            fileURL: outputURL,
            duration: max(microphoneAudio.duration, systemAudio.duration)
        )
    }

    private nonisolated static let mixTimedOutError = AppError.recordingFailure(
        "Combining the microphone and system audio took too long and was stopped."
    )

    /// Runs an export that may never call back. When the time limit passes it is
    /// cancelled, and abandoned if even the cancellation is not answered.
    static func runExport(
        timeLimit: TimeInterval,
        cancelGracePeriod: TimeInterval = 5,
        start: (@escaping @Sendable (Result<Void, Error>) -> Void) -> Void,
        cancel: @escaping @Sendable () -> Void
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let pending = OSAllocatedUnfairLock<CheckedContinuation<Void, Error>?>(initialState: continuation)
            let finish: @Sendable (Result<Void, Error>) -> Void = { result in
                let continuation = pending.withLock { pending in
                    defer { pending = nil }
                    return pending
                }
                continuation?.resume(with: result)
            }
            // The suspending clock does not count time the Mac spends asleep.
            let timer = Task.detached {
                try await Task.sleep(for: .seconds(timeLimit), clock: .suspending)
                cancel()
                try await Task.sleep(for: .seconds(cancelGracePeriod), clock: .suspending)
                finish(.failure(mixTimedOutError))
            }
            start { result in
                timer.cancel()
                finish(result)
            }
        }
    }

    /// A mix is good when it opens, is as long as the sources, and its end decodes.
    static func verifyMix(at url: URL, expectedDuration: TimeInterval) throws {
        let incomplete = AppError.recordingFailure("The combined microphone and system audio file was incomplete.")
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              Double(file.length) / file.processingFormat.sampleRate >= expectedDuration - 0.5,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4_096) else {
            throw incomplete
        }
        file.framePosition = max(0, file.length - 4_096)
        guard (try? file.read(into: buffer)) != nil, buffer.frameLength > 0 else {
            throw incomplete
        }
    }

    private static func addAudioTrack(
        fileURL: URL,
        to composition: AVMutableComposition,
        volume: Float,
        insertionTime: CMTime,
        mixParameters: inout [AVAudioMixInputParameters]
    ) async throws {
        // A file whose sizes were never finalized reads as shorter than it is.
        guard try InterruptedRecordingAudio.unfinishedWAVDataSize(at: fileURL) == nil else {
            throw AppError.recordingFailure("The recording at \(fileURL.lastPathComponent) was not finished properly.")
        }
        let asset = AVURLAsset(url: fileURL)
        guard let sourceTrack = try await asset.loadTracks(withMediaType: .audio).first else {
            throw AppError.recordingFailure("The recording at \(fileURL.lastPathComponent) did not contain an audio track.")
        }
        let duration = try await asset.load(.duration)

        guard let compositionTrack = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw AppError.recordingFailure("The mixed audio track could not be created.")
        }

        try compositionTrack.insertTimeRange(
            CMTimeRange(start: .zero, duration: duration),
            of: sourceTrack,
            at: insertionTime
        )

        let parameters = AVMutableAudioMixInputParameters(track: compositionTrack)
        parameters.setVolume(volume, at: insertionTime)
        mixParameters.append(parameters)
    }

    private func makeMixedRecordingURL() -> URL {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        let timestamp = formatter
            .string(from: Date())
            .replacingOccurrences(of: ":", with: "-")

        return outputDirectoryURL
            .appendingPathComponent("\(timestamp)-mixed-recording-\(UUID().uuidString)")
            .appendingPathExtension("m4a")
    }
}
// Thread-safety invariant: a bridge instance wraps one AVAssetExportSession used
// by exactly one mixed-audio export. The session is fully configured before
// `exportAsynchronously` starts; thereafter the only concurrent touch is
// `cancelExport()` from the time limit task, which Apple documents as safe to
// call while an export is in flight. No other aliasing exists, so `@unchecked`
// holds.
private final class MixedAssetExportSessionBridge: @unchecked Sendable {
    let session: AVAssetExportSession

    init(_ session: AVAssetExportSession) {
        self.session = session
    }
}
