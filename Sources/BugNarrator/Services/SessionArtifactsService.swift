import Foundation

/// What `removeArtifactsDirectory` actually did (#960).
enum ArtifactsRemovalOutcome: Equatable {
    case removed
    case nothingToRemove
    case rejectedUnmanagedDirectory
    case failed(String)
}

struct SessionArtifactsService: SessionArtifactsManaging {
    private let fileManager: FileManager
    private let rootDirectoryURL: URL
    /// Where the recorders write while recording: next to the session folders.
    private var recordingsDirectoryURL: URL {
        rootDirectoryURL.deletingLastPathComponent()
            .appendingPathComponent("RecoveredRecordings", isDirectory: true)
    }
    private let logger = DiagnosticsLogger(category: .sessionLibrary)

    init(fileManager: FileManager = .default, rootDirectoryURL: URL? = nil) {
        self.fileManager = fileManager
        self.rootDirectoryURL = rootDirectoryURL ?? AppSupportLocation.appDirectory(fileManager: fileManager)
            .appendingPathComponent("SessionAssets", isDirectory: true)

        if !fileManager.fileExists(atPath: self.rootDirectoryURL.path) {
            try? fileManager.createDirectory(at: self.rootDirectoryURL, withIntermediateDirectories: true)
        }
    }

    func createArtifactsDirectory(for sessionID: UUID) throws -> URL {
        let directoryURL = rootDirectoryURL.appendingPathComponent(sessionID.uuidString, isDirectory: true)

        if fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.removeItem(at: directoryURL)
        }

        try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        logger.debug(
            "artifacts_directory_created",
            "Prepared a session artifacts directory.",
            metadata: ["session_id": sessionID.uuidString]
        )
        return directoryURL
    }

    func makeRecordedAudioURL(
        in directoryURL: URL,
        sourceFileURL: URL
    ) -> URL {
        let fileExtension = sourceFileURL.pathExtension.isEmpty ? "m4a" : sourceFileURL.pathExtension
        return directoryURL
            .appendingPathComponent("recording")
            .appendingPathExtension(fileExtension)
    }

    func makeScreenshotURL(
        in directoryURL: URL,
        prefix: String,
        index: Int,
        elapsedTime: TimeInterval
    ) -> URL {
        let formattedElapsed = ElapsedTimeFormatter.string(from: elapsedTime).replacingOccurrences(of: ":", with: "-")
        let sanitizedPrefix = sanitizeFileNameComponent(prefix)
        return directoryURL
            .appendingPathComponent("\(sanitizedPrefix)-\(index)-\(formattedElapsed)")
            .appendingPathExtension("png")
    }

    /// Returns what actually happened. This used to swallow the error with
    /// `try?` and then log "Removed an app-managed artifacts directory"
    /// unconditionally — so a failed deletion produced a success log, while the
    /// product spec promises deletion removes managed screenshots (#960).
    @discardableResult
    func removeArtifactsDirectory(at directoryURL: URL) -> ArtifactsRemovalOutcome {
        guard isManagedArtifactsDirectory(directoryURL) else {
            logger.warning(
                "artifacts_directory_rejected",
                "Skipped cleanup for a directory outside app-managed artifacts storage.",
                metadata: ["directory_name": directoryURL.lastPathComponent]
            )
            return .rejectedUnmanagedDirectory
        }

        guard fileManager.fileExists(atPath: directoryURL.path) else {
            return .nothingToRemove
        }

        do {
            try fileManager.removeItem(at: directoryURL)
        } catch {
            logger.error(
                "artifacts_directory_remove_failed",
                "Failed to remove an app-managed artifacts directory; its screenshots and audio are still on disk.",
                metadata: [
                    "directory_name": directoryURL.lastPathComponent,
                    "error": error.localizedDescription
                ]
            )
            return .failed(error.localizedDescription)
        }

        logger.debug(
            "artifacts_directory_removed",
            "Removed an app-managed artifacts directory.",
            metadata: ["directory_name": directoryURL.lastPathComponent]
        )
        return .removed
    }

    /// The draft file lives inside the session's own artifacts directory, so it
    /// is removed with that directory and never outlives its session.
    static let draftFileName = "draft.json"

    func saveDraft(_ draft: RecordingSessionDraft) throws {
        let directoryURL = draft.artifactsDirectoryURL
        guard isManagedArtifactsDirectory(directoryURL) else {
            throw AppError.recordingFailure("The recording draft is outside app-managed storage.")
        }

        if !fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(draft)
        try data.write(to: directoryURL.appendingPathComponent(Self.draftFileName), options: .atomic)
    }

    func loadDrafts() -> [RecordingSessionDraft] {
        let decoder = JSONDecoder()
        let directories = (try? fileManager.contentsOfDirectory(
            at: rootDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        return directories
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { directoryURL -> RecordingSessionDraft? in
                let draftURL = directoryURL.appendingPathComponent(Self.draftFileName)
                guard let data = try? Data(contentsOf: draftURL) else { return nil }
                return try? decoder.decode(RecordingSessionDraft.self, from: data)
            }
    }

    func removeDraft(for sessionID: UUID) {
        let draftURL = rootDirectoryURL
            .appendingPathComponent(sessionID.uuidString, isDirectory: true)
            .appendingPathComponent(Self.draftFileName)
        guard fileManager.fileExists(atPath: draftURL.path) else { return }
        do {
            try fileManager.removeItem(at: draftURL)
        } catch {
            logger.warning(
                "recording_draft_remove_failed",
                "Could not remove a handled recording draft; it may be offered for recovery again.",
                metadata: ["session_id": sessionID.uuidString, "error": error.localizedDescription]
            )
        }
    }

    func deleteDraft(_ draft: RecordingSessionDraft) throws {
        // Audio first: if it cannot be deleted, the draft is still there to try again.
        for audioFileURL in interruptedAudioURLs(for: draft) {
            try fileManager.removeItem(at: audioFileURL)
        }
        // Built from the ID, because the path stored in the draft is data.
        let directoryURL = rootDirectoryURL.appendingPathComponent(draft.sessionID.uuidString, isDirectory: true)
        if fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.removeItem(at: directoryURL)
        }
    }

    func recordedAudioURL(in directoryURL: URL) -> URL? {
        let files = (try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return files
            .filter {
                $0.lastPathComponent.hasPrefix("recording.")
                    && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .first
    }

    func interruptedAudioURLs(for draft: RecordingSessionDraft) -> [URL] {
        // A draft is data: only accept plain file names inside the recordings folder.
        (draft.audioFileNames ?? [])
            .filter { !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("/") }
            .map { recordingsDirectoryURL.appendingPathComponent($0) }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    private func sanitizeFileNameComponent(_ value: String) -> String {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowedCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))

        let normalized = String(trimmedValue.unicodeScalars.map { scalar in
            if allowedCharacters.contains(scalar) {
                return Character(scalar)
            }

            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                return "-"
            }

            return "-"
        })

        let collapsed = normalized
            .components(separatedBy: CharacterSet(charactersIn: "-"))
            .filter { !$0.isEmpty }
            .joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))

        return collapsed.isEmpty ? "capture" : collapsed
    }

    private func isManagedArtifactsDirectory(_ directoryURL: URL) -> Bool {
        guard directoryURL.isFileURL else { return false }
        let lexicalDirectory = directoryURL.standardizedFileURL
        let lexicalRoot = rootDirectoryURL.standardizedFileURL
        guard lexicalDirectory != lexicalRoot,
              lexicalDirectory.path.hasPrefix(lexicalRoot.path + "/") else { return false }
        // Stored paths are data. A lexical child can pass through a folder
        // link into unrelated files, so check its actual destination too.
        let standardizedDirectoryURL = directoryURL.standardizedFileURL.resolvingSymlinksInPath()
        let standardizedRootURL = rootDirectoryURL.standardizedFileURL.resolvingSymlinksInPath()

        guard standardizedDirectoryURL != standardizedRootURL else {
            return false
        }

        return standardizedDirectoryURL.path.hasPrefix(standardizedRootURL.path + "/")
    }
}

extension SessionArtifactsManaging {
    /// Copies a finished recording from its temp location into a session artifacts
    /// directory and returns the durable URL, so a successful-but-low-quality
    /// transcript session keeps its audio available for re-transcription (#466).
    /// The source is left untouched; the caller decides when to delete the temp.
    func preserveRecordedAudio(_ recordedAudio: RecordedAudio, in directoryURL: URL) throws -> URL {
        let fileManager = FileManager.default
        let destinationURL = makeRecordedAudioURL(in: directoryURL, sourceFileURL: recordedAudio.fileURL)

        if recordedAudio.fileURL.standardizedFileURL != destinationURL.standardizedFileURL {
            if !fileManager.fileExists(atPath: directoryURL.path) {
                try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            }
            if fileManager.fileExists(atPath: destinationURL.path) {
                try fileManager.removeItem(at: destinationURL)
            }
            do {
                try fileManager.copyItem(at: recordedAudio.fileURL, to: destinationURL)
            } catch {
                // Recovery prefers this file, so a partial copy must not stay.
                try? fileManager.removeItem(at: destinationURL)
                throw error
            }
        }

        let attributes = try fileManager.attributesOfItem(atPath: destinationURL.path)
        let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
        guard fileSize > 0 else {
            try? fileManager.removeItem(at: destinationURL)
            throw AppError.recordingFailure("The preserved audio file was empty.")
        }

        return destinationURL
    }
}
