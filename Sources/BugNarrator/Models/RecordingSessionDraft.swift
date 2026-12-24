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
    /// Names the tracks that were empty, unreadable or gone, and so are not in the
    /// transcript.
    case succeeded(unusedAudioFileNames: [String] = [])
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
        // While audio is still in the recordings folder, only the draft says whose it
        // is. It stays, unlisted, so deleting the session deletes that audio too.
        for draft in drafts where completedSessionIDs.contains(draft.sessionID)
            && artifactsService.interruptedAudioURLs(for: draft).isEmpty {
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

    /// A session saved after a first failure takes the audio that was kept for it.
    func keepAudio(ofSavedSession sessionID: UUID) {
        for draft in artifactsService.loadDrafts() where draft.sessionID == sessionID {
            keepAudio(artifactsService.interruptedAudioURLs(for: draft), with: draft)
        }
    }

    /// Deletes the audio that was kept for a session that is being deleted. When
    /// some is left, the session's folder must stay: its draft names that audio.
    func deleteAudio(ofSession sessionID: UUID) -> Bool {
        var allDeleted = true
        for draft in artifactsService.loadDrafts() where draft.sessionID == sessionID {
            for url in artifactsService.interruptedAudioURLs(for: draft) {
                do {
                    try FileManager.default.removeItem(at: url)
                } catch {
                    allDeleted = false
                    DiagnosticsLogger(category: .recording).error(
                        "deleted_session_audio_remove_failed",
                        "The audio of a deleted session is still on disk; it could not be removed.",
                        metadata: ["file_name": url.lastPathComponent, "error": error.localizedDescription]
                    )
                }
            }
        }
        return allDeleted
    }

    func retry(
        _ recovered: RecoveredRecordingDraft,
        using operation: (URL) async throws -> Void
    ) async -> RecordingRecoveryRetryOutcome {
        switch InterruptedRecordingRecovery.retry(for: recovered) {
        case .missingAudio:
            return .missingAudio
        case .ready(let audioFileURLs):
            var unused: [String]
            do {
                unused = try await InterruptedRecordingAudio.withPlayableFile(from: audioFileURLs, perform: operation)
            } catch {
                return .failed(error)
            }
            let names = recovered.draft.audioFileNames ?? []
            let usedNames = audioFileURLs.map(\.lastPathComponent)
            if names.contains(where: usedNames.contains) {
                unused += names.filter { !usedNames.contains($0) }
            }
            keepAudio(audioFileURLs, with: recovered.draft)
            if !InterruptedRecordingRecovery.keepsDraft(after: .succeeded()),
               artifactsService.interruptedAudioURLs(for: recovered.draft).isEmpty {
                artifactsService.removeDraft(for: recovered.draft.sessionID)
            }
            return .succeeded(unusedAudioFileNames: unused)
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
    /// Runs the operation on the tracks that hold audio and returns the names of
    /// those that do not. Fails when none does.
    static func withPlayableFile(
        from sourceURLs: [URL],
        perform operation: (URL) async throws -> Void
    ) async throws -> [String] {
        let workURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-Recovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workURL) }

        var playable: [RecordedAudio] = []
        var unusable: [String] = []
        for url in sourceURLs {
            if let file = try playableFile(for: url, workDirectoryURL: workURL) {
                playable.append(file)
            } else {
                unusable.append(url.lastPathComponent)
            }
        }
        guard let first = playable.first else {
            throw AppError.transcriptionFailure(
                "SureForge Capture stopped before \(unusable.joined(separator: " and ")) was finished, and the file cannot be read. It has not been deleted; an audio repair tool may be able to open it."
            )
        }
        guard playable.count == 2 else {
            try await operation(first.fileURL)
            return unusable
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
        return unusable
    }

    /// False only for a file that certainly holds no audio: missing, empty, or a
    /// recording that ended before its first sample. An unreadable file may hold some.
    nonisolated static func mayHoldAudio(at url: URL) -> Bool {
        guard let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber,
              size.intValue > 0 else { return false }
        if let unfinished = try? unfinishedWAVDataSize(at: url) { return unfinished.dataSize > 0 }
        guard let file = try? AVAudioFile(forReading: url) else { return true }
        return file.length > 0
    }

    /// Nil when the file holds no readable audio.
    private static func playableFile(for sourceURL: URL, workDirectoryURL: URL) throws -> RecordedAudio? {
        var fileURL = sourceURL
        if let dataSize = try unfinishedWAVDataSize(at: sourceURL) {
            fileURL = workDirectoryURL.appendingPathComponent(sourceURL.lastPathComponent)
            try FileManager.default.copyItem(at: sourceURL, to: fileURL)
            try writeSizes(dataSize, to: fileURL)
        }
        guard let audioFile = try? AVAudioFile(forReading: fileURL), audioFile.length > 0 else {
            return nil
        }
        return RecordedAudio(
            fileURL: fileURL,
            duration: Double(audioFile.length) / audioFile.processingFormat.sampleRate
        )
    }

    struct WAVDataSize {
        let sizeFieldOffset: UInt64
        let dataSize: UInt64
        let riffSize: UInt64
        /// A chunk the system's WAV writer leaves at the front for 64-bit sizes.
        let hasRoomFor64BitSizes: Bool
    }

    /// A WAV file stores its sizes at the front and they are only final once the
    /// file is closed. Returns the sizes the file should have, or nil when it is
    /// not a WAV file or was closed properly.
    nonisolated static func unfinishedWAVDataSize(at url: URL) throws -> WAVDataSize? {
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

        let hasRoomFor64BitSizes = try read(8, at: 12) == Array("JUNK".utf8) + [28, 0, 0, 0]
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
                    dataSize: fileSize - offset - 8,
                    riffSize: fileSize - 8,
                    hasRoomFor64BitSizes: hasRoomFor64BitSizes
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
        func write(_ bytes: [UInt8], at offset: UInt64) throws {
            try handle.seek(toOffset: offset)
            try handle.write(contentsOf: Data(bytes))
        }
        func littleEndian(_ value: some FixedWidthInteger) -> [UInt8] {
            withUnsafeBytes(of: value.littleEndian) { Array($0) }
        }

        if let riffSize = UInt32(exactly: sizes.riffSize) {
            try write(littleEndian(riffSize), at: 4)
            try write(littleEndian(UInt32(sizes.dataSize)), at: sizes.sizeFieldOffset)
            return
        }

        // Over 4 GB the sizes need 64 bits. RF64 is WAV with those sizes in a "ds64"
        // chunk at the front; without room for it only a part would be read.
        guard sizes.hasRoomFor64BitSizes else {
            throw AppError.transcriptionFailure(
                "\(url.lastPathComponent) is larger than 4 GB, and SureForge Capture cannot read all of it. It has not been deleted; an audio repair tool may be able to open it."
            )
        }
        let marker = littleEndian(UInt32.max)
        try write(Array("RF64".utf8) + marker, at: 0)
        try write(
            Array("ds64".utf8) + littleEndian(UInt32(28))
                + littleEndian(sizes.riffSize) + littleEndian(sizes.dataSize) + littleEndian(UInt64(0)),
            at: 12
        )
        try write(marker, at: sizes.sizeFieldOffset)
    }
}
