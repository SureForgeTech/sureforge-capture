import AVFAudio
import Foundation

/// An in-progress recording. It is persisted inside its artifacts directory
/// (`draft.json`) so an interrupted run can be recovered from the session library
/// instead of being lost with the process (#1480). It carries the timeline markers
/// and screenshots captured so far, which are the transcript and screenshot
/// references of the unfinished session.
struct RecordingSessionDraft: Codable, Equatable {
    let sessionID: UUID
    let artifactsDirectoryURL: URL
    var markers: [SessionMarker]
    var screenshots: [SessionScreenshot]
    /// Names of the files being recorded, inside the app's recordings folder. The
    /// audio only reaches the artifacts directory after a stop, so without these an
    /// interrupted recording could not be found. Absent in older drafts.
    var audioFileNames: [String]?

    init(
        sessionID: UUID,
        artifactsDirectoryURL: URL,
        markers: [SessionMarker] = [],
        screenshots: [SessionScreenshot] = [],
        audioFileNames: [String]? = nil
    ) {
        self.sessionID = sessionID
        self.artifactsDirectoryURL = artifactsDirectoryURL
        self.markers = markers
        self.screenshots = screenshots
        self.audioFileNames = audioFileNames
    }
}

/// A persisted draft found after an interrupted run, with what is still on disk.
/// The draft keeps its timeline markers and screenshot references either way; only
/// the audio can be missing (#1480). Microphone and system audio recorded together
/// are two files until the recording is stopped.
struct RecoveredRecordingDraft: Equatable {
    let draft: RecordingSessionDraft
    let audioFileURLs: [URL]

    var audioAvailable: Bool {
        !audioFileURLs.isEmpty
    }
}

/// What an explicit retry of a recovered draft can do.
enum RecordingRecoveryRetry: Equatable {
    case ready(audioFileURLs: [URL])
    case missingAudio
}

enum RecordingRecoveryRetryOutcome {
    case succeeded
    case missingAudio
    case failed(any Error)
}

enum InterruptedRecordingRecovery {
    /// Drafts whose session has not completed, in a stable order. A draft is kept
    /// even when its audio is gone: the screenshots and markers are still the
    /// evidence the tester collected.
    static func recover(
        drafts: [RecordingSessionDraft],
        completedSessionIDs: Set<UUID>,
        audioFileURLs: (RecordingSessionDraft) -> [URL]
    ) -> [RecoveredRecordingDraft] {
        drafts
            .filter { !completedSessionIDs.contains($0.sessionID) }
            .map { RecoveredRecordingDraft(draft: $0, audioFileURLs: audioFileURLs($0)) }
            .sorted { $0.draft.sessionID.uuidString < $1.draft.sessionID.uuidString }
    }

    static func retry(for recovered: RecoveredRecordingDraft) -> RecordingRecoveryRetry {
        guard recovered.audioAvailable else {
            return .missingAudio
        }
        return .ready(audioFileURLs: recovered.audioFileURLs)
    }

    /// Only a successful retry retires the draft. A failed attempt keeps it, so the
    /// tester can retry again or read the screenshots.
    static func keepsDraft(after outcome: RecordingRecoveryRetryOutcome) -> Bool {
        if case .succeeded = outcome { return false }
        return true
    }
}

/// Reconstructs the drafts an interrupted run left in storage and runs an
/// explicit retry of one. Completed sessions' drafts are retired when the
/// library reads them, and a retry retires the draft only on success (#1480).
@MainActor
struct RecoveredRecordingDraftRecovery {
    let artifactsService: any SessionArtifactsManaging

    func recoveredDrafts(completedSessionIDs: Set<UUID>) -> [RecoveredRecordingDraft] {
        let drafts = artifactsService.loadDrafts()
        for draft in drafts where completedSessionIDs.contains(draft.sessionID) {
            artifactsService.removeDraft(for: draft.sessionID)
        }
        return InterruptedRecordingRecovery.recover(
            drafts: drafts,
            completedSessionIDs: completedSessionIDs,
            audioFileURLs: { draft in
                artifactsService.recordedAudioURL(in: draft.artifactsDirectoryURL).map { [$0] }
                    ?? artifactsService.interruptedAudioURLs(for: draft)
            }
        )
    }

    func retry(
        _ recovered: RecoveredRecordingDraft,
        using operation: (URL) async throws -> Void
    ) async -> RecordingRecoveryRetryOutcome {
        switch InterruptedRecordingRecovery.retry(for: recovered) {
        case .missingAudio:
            return .missingAudio
        case .ready(let audioFileURLs):
            do {
                try await InterruptedRecordingAudio.withPlayableFile(from: audioFileURLs, perform: operation)
            } catch {
                return .failed(error)
            }
            keepAudio(audioFileURLs, with: recovered.draft)
            if !InterruptedRecordingRecovery.keepsDraft(after: .succeeded) {
                artifactsService.removeDraft(for: recovered.draft.sessionID)
            }
            return .succeeded
        }
    }

    /// The session now owns its audio: it is kept with the session's other files
    /// and goes when the user deletes the session. A move never replaces a file.
    private func keepAudio(_ audioFileURLs: [URL], with draft: RecordingSessionDraft) {
        for url in audioFileURLs {
            let destinationURL = draft.artifactsDirectoryURL.appendingPathComponent(url.lastPathComponent)
            guard url.standardizedFileURL != destinationURL.standardizedFileURL else { continue }
            do {
                try FileManager.default.moveItem(at: url, to: destinationURL)
            } catch {
                DiagnosticsLogger(category: .recording).warning(
                    "recovered_audio_move_failed",
                    "Recovered audio stays in the recordings folder; it could not be moved to its session.",
                    metadata: ["file_name": url.lastPathComponent, "error": error.localizedDescription]
                )
            }
        }
    }
}

/// Makes the files of an interrupted recording playable. The originals are only
/// read: repairs and mixing happen on copies in a temporary folder.
@MainActor
enum InterruptedRecordingAudio {
    static func withPlayableFile(
        from sourceURLs: [URL],
        perform operation: (URL) async throws -> Void
    ) async throws {
        let workURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-Recovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workURL) }

        let playable = try sourceURLs.map { try playableFile(for: $0, workDirectoryURL: workURL) }
        guard playable.count == 2 else {
            guard let file = playable.first else { return }
            return try await operation(file.fileURL)
        }

        // The two start times are lost with the process. The recorders start one
        // right after the other, so both tracks are placed at zero.
        let mixed = try await MixedAudioRecorder.mixAudioFiles(
            microphoneAudio: playable[0],
            systemAudio: playable[1],
            outputURL: workURL.appendingPathComponent("recording.m4a"),
            insertionOffsets: .zero
        )
        try await operation(mixed.fileURL)
    }

    private static func playableFile(for sourceURL: URL, workDirectoryURL: URL) throws -> RecordedAudio {
        var fileURL = sourceURL
        if let dataSize = try unfinishedWAVDataSize(at: sourceURL) {
            fileURL = workDirectoryURL.appendingPathComponent(sourceURL.lastPathComponent)
            try FileManager.default.copyItem(at: sourceURL, to: fileURL)
            try writeSizes(dataSize, to: fileURL)
        }
        guard let audioFile = try? AVAudioFile(forReading: fileURL), audioFile.length > 0 else {
            throw AppError.transcriptionFailure(
                "SureForge Capture stopped before \(sourceURL.lastPathComponent) was finished, and the file cannot be read. It has not been deleted; an audio repair tool may be able to open it."
            )
        }
        return RecordedAudio(
            fileURL: fileURL,
            duration: Double(audioFile.length) / audioFile.processingFormat.sampleRate
        )
    }

    private struct WAVDataSize {
        let sizeFieldOffset: UInt64
        let dataSize: UInt32
        let riffSize: UInt32
    }

    /// A WAV file stores its sizes at the front and they are only final once the
    /// file is closed. Returns the sizes the file should have, or nil when it is
    /// not a WAV file or was closed properly.
    private static func unfinishedWAVDataSize(at url: URL) throws -> WAVDataSize? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()

        func read(_ count: Int, at offset: UInt64) throws -> [UInt8] {
            try handle.seek(toOffset: offset)
            return [UInt8](try handle.read(upToCount: count) ?? Data())
        }

        let riff = try read(12, at: 0)
        guard riff.count == 12, riff[0..<4].elementsEqual("RIFF".utf8), riff[8..<12].elementsEqual("WAVE".utf8) else {
            return nil
        }

        var offset: UInt64 = 12
        var unfinished: WAVDataSize?
        while offset < fileSize {
            let header = try read(8, at: offset)
            // Leftover bytes that are not a chunk are audio written after the last
            // size update.
            guard header.count == 8, header[0..<4].allSatisfy({ (0x20...0x7E).contains($0) }) else {
                return unfinished
            }
            let size = header[4..<8].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            let end = offset + 8 + size
            if header[0..<4].elementsEqual("data".utf8) {
                unfinished = WAVDataSize(
                    sizeFieldOffset: offset + 4,
                    dataSize: UInt32(clamping: fileSize - offset - 8),
                    riffSize: UInt32(clamping: fileSize - 8)
                )
                guard size > 0 else { return unfinished }
            }
            guard end <= fileSize else { return unfinished }
            offset = end + size % 2
        }
        return nil
    }

    private static func writeSizes(_ sizes: WAVDataSize, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        for (value, offset) in [(sizes.riffSize, UInt64(4)), (sizes.dataSize, sizes.sizeFieldOffset)] {
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: withUnsafeBytes(of: value.littleEndian) { Data($0) })
        }
    }
}
