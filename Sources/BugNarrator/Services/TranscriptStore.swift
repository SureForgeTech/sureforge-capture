import CryptoKit
import Foundation

final class TranscriptStore: ObservableObject {
    @Published private(set) var sessions: [TranscriptSession] = []
    @Published private(set) var libraryEntries: [SessionLibraryEntry] = []
    @Published private(set) var lastLoadRecoveryEvent: TranscriptStoreRecoveryEvent?
    private let logger = DiagnosticsLogger(category: .sessionLibrary)

    var pendingTranscriptionSessions: [TranscriptSession] {
        libraryEntries
            .filter(\.isPendingTranscription)
            .compactMap { session(with: $0.id) }
    }

    var pendingTranscriptionSessionCount: Int {
        libraryEntries.filter(\.isPendingTranscription).count
    }

    var latestPendingTranscriptionSession: TranscriptSession? {
        guard let pendingEntry = libraryEntries.first(where: \.isPendingTranscription) else {
            return nil
        }
        return session(with: pendingEntry.id)
    }

    var sessionCount: Int {
        libraryEntries.count
    }

    private enum StoragePolicy {
        static let maximumStoredSessions = 500
    }

    private let fileManager: FileManager
    /// Injected so eviction can delete a dropped session's screenshots and
    /// audio. Without it the retention cap deleted the session JSON and left
    /// its artifacts directory on disk, unreachable and invisible (#960).
    private let artifactsRemover: ((URL) -> ArtifactsRemovalOutcome)?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let storageURL: URL
    private let backupStorageURL: URL
    private let indexURL: URL
    private let backupIndexURL: URL
    private let sessionsDirectoryURL: URL
    private let sessionDataProtector: any SessionDataProtecting
    private var hasPartitionedBodies: Bool {
        // An unreadable directory is not evidence that it is empty.
        guard fileManager.fileExists(atPath: sessionsDirectoryURL.path) else { return false }
        return (try? fileManager.contentsOfDirectory(atPath: sessionsDirectoryURL.path).isEmpty) != true
    }
    private var hasPartitionedHistory: Bool {
        hasPartitionedBodies || [indexURL, backupIndexURL].contains { url in
            var isDirectory: ObjCBool = false
            return fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
    }
    private var writesAllowed = false
    /// The file that postponed a rebuild since the app started.
    private var postponingFileURL: URL?
    /// Sessions the user deleted, or the history limit dropped, whose file may still be
    /// on disk. Kept in the index: only these files are ever deleted. Any other session
    /// file that the index does not name may be the only copy of something.
    private var pendingDeletionIDs: Set<UUID> = []
    /// A file of the last deleted sessions could not be deleted.
    private(set) var lastRemovalLeftFiles = false
    private var migrationMarkerURL: URL { storageURL.deletingLastPathComponent().appendingPathComponent("sessions.migrated") }
    private var sessionLookup: [UUID: TranscriptSession] = [:]

    init(
        fileManager: FileManager = .default,
        storageURL: URL? = nil,
        sessionDataProtector: (any SessionDataProtecting)? = nil,
        artifactsRemover: ((URL) -> ArtifactsRemovalOutcome)? = nil
    ) {
        self.fileManager = fileManager
        self.artifactsRemover = artifactsRemover
        self.sessionDataProtector = sessionDataProtector ?? SessionDataProtectorFactory.automatic()

        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupportDirectory = Self.makeAppSupportDirectory(fileManager: fileManager)
            self.storageURL = appSupportDirectory.appendingPathComponent("sessions.json")
        }
        self.backupStorageURL = Self.makeBackupURL(for: self.storageURL)
        self.indexURL = self.storageURL.deletingLastPathComponent().appendingPathComponent("sessions.index.json")
        self.backupIndexURL = self.storageURL.deletingLastPathComponent().appendingPathComponent("sessions.index.backup.json")
        self.sessionsDirectoryURL = self.storageURL.deletingLastPathComponent().appendingPathComponent("Sessions", isDirectory: true)

        load()
    }

    func add(_ session: TranscriptSession) throws {
        try requireWritableStorage()
        var updatedEntries = libraryEntries
        updatedEntries.removeAll { $0.id == session.id }
        updatedEntries.insert(SessionLibraryEntry(session: session), at: 0)
        updatedEntries = normalizedEntries(updatedEntries)
        let retainedIDs = Set(updatedEntries.map(\.id))
        let evictedIDs = Set(libraryEntries.map(\.id)).union([session.id]).subtracting(retainedIDs)
        let earlierPendingIDs = pendingDeletionIDs
        let fileExisted = fileManager.fileExists(atPath: sessionFileURL(for: session.id).path)

        do {
            try persistSessionFile(for: session)
            pendingDeletionIDs = pendingDeletionIDs.subtracting([session.id]).union(evictedIDs)
            do {
                try persistIndex(updatedEntries)
            } catch {
                pendingDeletionIDs = earlierPendingIDs
                // The caller still has the session, and it is not in the history.
                if !fileExisted {
                    try? fileManager.removeItem(at: sessionFileURL(for: session.id))
                }
                throw error
            }
            deletePendingSessionFiles(entries: updatedEntries, evictedIDs: evictedIDs)
            replaceState(
                with: updatedEntries,
                loadedSessions: upsertLoadedSession(session, retainedIDs: retainedIDs)
            )
            logger.debug(
                "session_saved",
                "Saved session history entry.",
                metadata: [
                    "session_id": session.id.uuidString,
                    "stored_sessions": "\(libraryEntries.count)"
                ]
            )
        } catch {
            logger.error(
                "session_save_failed",
                "Saving session history failed.",
                metadata: ["session_id": session.id.uuidString]
            )
            throw AppError.storageFailure(error.localizedDescription)
        }
    }

    @discardableResult
    func removeSessions(withIDs ids: Set<UUID>) throws -> [TranscriptSession] {
        lastRemovalLeftFiles = false
        guard !ids.isEmpty else {
            return []
        }

        try requireWritableStorage()
        let removedSessions = ids.compactMap { session(with: $0) }
        let remainingEntries = libraryEntries.filter { !ids.contains($0.id) }
        let earlierPendingIDs = pendingDeletionIDs

        do {
            pendingDeletionIDs.formUnion(ids)
            do {
                try persistIndex(remainingEntries)
            } catch {
                pendingDeletionIDs = earlierPendingIDs
                throw error
            }
            // The caller deletes their screenshots and audio.
            deletePendingSessionFiles(entries: remainingEntries, keepingArtifactsOf: ids)
            lastRemovalLeftFiles = !pendingDeletionIDs.isDisjoint(with: ids)
            replaceState(
                with: remainingEntries,
                loadedSessions: sessions.filter { !ids.contains($0.id) }
            )
            logger.info(
                "sessions_deleted",
                "Removed sessions from local history.",
                metadata: [
                    "removed_count": "\(removedSessions.count)",
                    "remaining_sessions": "\(remainingEntries.count)"
                ]
            )
            return removedSessions
        } catch {
            logger.error(
                "session_delete_failed",
                "Removing sessions from local history failed.",
                metadata: ["requested_count": "\(ids.count)"]
            )
            throw AppError.storageFailure(error.localizedDescription)
        }
    }

    func session(with id: UUID) -> TranscriptSession? {
        guard libraryEntries.contains(where: { $0.id == id }) else {
            return nil
        }

        if let session = sessionLookup[id] {
            return session
        }

        guard let session = loadSessionFile(with: id) else {
            return nil
        }

        cacheLoadedSession(session)
        return session
    }

    func allStoredSessionIDs() -> [UUID] {
        libraryEntries.map(\.id)
    }

    func allStoredSessions() -> [TranscriptSession] {
        libraryEntries.compactMap { session(with: $0.id) }
    }

    /// Streams every stored session for export, loading each body lazily and
    /// WITHOUT populating the in-memory cache, so peak memory stays bounded by a
    /// single session rather than the whole library (#508). Already-cached
    /// sessions are reused as-is; uncached ones are read from disk, handed to
    /// `body`, and released. Sessions whose body can no longer be decoded are
    /// skipped, matching `allStoredSessions()`.
    func forEachStoredSessionForExport(_ body: (TranscriptSession) throws -> Void) rethrows {
        for entry in libraryEntries {
            let session = sessionLookup[entry.id] ?? loadSessionFile(with: entry.id)
            if let session {
                try body(session)
            }
        }
    }

    /// A lazy export source over the stored sessions; see
    /// `forEachStoredSessionForExport`.
    func privacyExportSessionStream() -> PrivacyDataSessionStream {
        PrivacyDataSessionStream(count: libraryEntries.count) { body in
            try self.forEachStoredSessionForExport(body)
        }
    }

    private func load() {
        writesAllowed = false
        pendingDeletionIDs = []
        if let state = loadPartitionedState(from: indexURL) {
            replaceState(with: state.entries, loadedSessions: state.loadedSessions)
            finishRecovery()
            if writesAllowed {
                deletePendingSessionFiles(entries: state.entries)
            }
            lastLoadRecoveryEvent = nil
            logger.info(
                "session_store_loaded",
                "Loaded partitioned session history from primary storage.",
                metadata: ["session_count": "\(libraryEntries.count)"]
            )
            return
        }

        if let backupState = loadPartitionedState(from: backupIndexURL) {
            replaceState(with: backupState.entries, loadedSessions: backupState.loadedSessions)
            // The backup can be older: a session it calls deleted may have been saved again.
            pendingDeletionIDs = []
            do {
                try persistIndex(backupState.entries)
            } catch {
                logStorageFailure(
                    "session_store_repair_failed",
                    "Recovered from the backup index but could not re-persist the primary index; recovery will repeat on the next launch.",
                    error: error
                )
            }
            finishRecovery()
            lastLoadRecoveryEvent = TranscriptStoreRecoveryEvent(
                source: .backup,
                recoveredSessionCount: backupState.entries.count
            )
            logger.warning(
                "session_store_recovered_from_backup",
                "Recovered partitioned session history from the backup index after the primary index failed to load.",
                metadata: ["session_count": "\(libraryEntries.count)"]
            )
            return
        }

        if !hasPartitionedHistory, !fileManager.fileExists(atPath: migrationMarkerURL.path),
           let storedSessions = loadSessions(from: storageURL) {
            let normalizedStoredSessions = normalizedSessions(storedSessions)
            let entries = normalizedStoredSessions.map(SessionLibraryEntry.init(session:))
            do {
                try persist(normalizedStoredSessions)
                writesAllowed = true
            } catch {
                logStorageFailure(
                    "session_store_migration_failed",
                    "Loaded legacy primary session history but could not migrate it to partitioned storage; migration will repeat on the next launch.",
                    error: error
                )
            }
            replaceState(with: entries, loadedSessions: writesAllowed ? [] : normalizedStoredSessions)
            lastLoadRecoveryEvent = nil
            logger.info(
                "session_store_loaded",
                "Loaded legacy session history from primary storage and migrated it to partitioned storage.",
                metadata: ["session_count": "\(libraryEntries.count)"]
            )
            return
        }

        if !hasPartitionedHistory, !fileManager.fileExists(atPath: migrationMarkerURL.path),
           let backupSessions = loadSessions(from: backupStorageURL) {
            let normalizedBackupSessions = normalizedSessions(backupSessions)
            let entries = normalizedBackupSessions.map(SessionLibraryEntry.init(session:))
            do {
                try persist(normalizedBackupSessions)
                writesAllowed = true
            } catch {
                logStorageFailure(
                    "session_store_migration_failed",
                    "Recovered legacy backup session history but could not migrate it to partitioned storage; migration will repeat on the next launch.",
                    error: error
                )
            }
            replaceState(with: entries, loadedSessions: writesAllowed ? [] : normalizedBackupSessions)
            lastLoadRecoveryEvent = TranscriptStoreRecoveryEvent(
                source: .backup,
                recoveredSessionCount: normalizedBackupSessions.count
            )
            logger.warning(
                "session_store_recovered_from_backup",
                "Recovered session history from the backup store after the primary store failed to load.",
                metadata: ["session_count": "\(libraryEntries.count)"]
            )
            return
        }

        switch rebuildMissingIndex() {
        case .rebuilt(let entries, let event):
            replaceState(with: entries, loadedSessions: [])
            writesAllowed = true
            lastLoadRecoveryEvent = event
            logger.warning(
                "session_index_rebuilt",
                "The session index was missing and was rebuilt from the session files.",
                metadata: ["session_count": "\(entries.count)"]
            )
            return
        case .postponed(let fileURL):
            postponingFileURL = fileURL
            replaceState(with: [], loadedSessions: [])
            lastLoadRecoveryEvent = TranscriptStoreRecoveryEvent(
                source: .rebuildPostponed, recoveredSessionCount: 0, blockingFileURL: fileURL
            )
            logger.warning(
                "session_index_rebuild_postponed",
                "The session index is missing, and a session file or its key cannot be read now. Nothing was changed."
            )
            return
        case .newerVersion:
            replaceState(with: [], loadedSessions: [])
            lastLoadRecoveryEvent = TranscriptStoreRecoveryEvent(source: .newerVersion, recoveredSessionCount: 0)
            logger.warning(
                "session_index_rebuild_newer_version",
                "The session index is missing, and a session file is from a newer version. Nothing was changed."
            )
            return
        case .notPossible:
            break
        }

        replaceState(with: [], loadedSessions: [])
        if fileManager.fileExists(atPath: storageURL.path) ||
            fileManager.fileExists(atPath: indexURL.path) ||
            fileManager.fileExists(atPath: backupStorageURL.path) ||
            fileManager.fileExists(atPath: backupIndexURL.path) ||
            fileManager.fileExists(atPath: migrationMarkerURL.path) ||
            hasPartitionedBodies {
            lastLoadRecoveryEvent = TranscriptStoreRecoveryEvent(source: .failed, recoveredSessionCount: 0)
        } else {
            writesAllowed = true
            lastLoadRecoveryEvent = nil
        }
        logger.info("session_store_empty", "No existing session history was found on disk.")
    }

    private enum IndexRebuild {
        case rebuilt([SessionLibraryEntry], TranscriptStoreRecoveryEvent?)
        /// This file, or without one the key, could not be read now, which says nothing
        /// about the sessions.
        case postponed(URL?)
        /// Listed, a session of a newer version could be dropped by the history limit.
        /// Left out, it would stay unlisted after the app is updated.
        case newerVersion
        case notPossible
    }

    /// Rebuilds a missing index from the session files. A crash during the first save
    /// leaves such a library: the session file is written before the index.
    ///
    /// The index is the only file written here. Files that are left out stay as they are:
    /// a save never deletes a session file that the index does not name.
    private func rebuildMissingIndex() -> IndexRebuild {
        // An index or another history file may be damaged, older or from a newer version.
        guard let libraryFiles = try? fileManager.contentsOfDirectory(atPath: indexURL.deletingLastPathComponent().path),
              !libraryFiles.contains(where: { $0.hasPrefix("sessions.") && $0 != migrationMarkerURL.lastPathComponent }),
              let allNames = try? fileManager.contentsOfDirectory(atPath: sessionsDirectoryURL.path) else { return .notPossible }
        // An interrupted atomic write leaves a hidden temporary file, never a session.
        let names = allNames.filter { !$0.hasPrefix(".") }
        if names.isEmpty, !allNames.isEmpty, !libraryFiles.contains(migrationMarkerURL.lastPathComponent) {
            return .rebuilt([], nil)
        }
        // The user moved the last file out of the folder, as the message says.
        if names.isEmpty, postponingFileURL != nil { return .rebuilt([], nil) }

        var entries: [SessionLibraryEntry] = []
        var notSessions = 0, misnamed = 0
        var undecryptable: [URL] = []
        var keyIsRight = false
        for name in names where name.hasSuffix(".json") {
            let fileURL = sessionsDirectoryURL.appendingPathComponent(name)
            guard let stored = try? Data(contentsOf: fileURL) else { return .postponed(fileURL) }
            guard !KeychainSessionDataProtector.isFromNewerVersion(stored) else { return .newerVersion }
            let data: Data
            do {
                data = try sessionDataProtector.unprotect(stored)
            } catch is CryptoKitError {
                undecryptable.append(fileURL)
                continue
            } catch {
                return .postponed(nil)
            }
            keyIsRight = keyIsRight || data != stored
            if let session = try? decoder.decode(TranscriptSession.self, from: data) {
                guard session.schemaVersion <= TranscriptSession.currentSchemaVersion else { return .newerVersion }
                // Sessions are looked up by file name. A copy under another name would
                // list a session twice.
                if name == sessionFileURL(for: session.id).lastPathComponent {
                    entries.append(SessionLibraryEntry(session: session))
                } else {
                    misnamed += 1
                }
            } else if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], object["id"] != nil {
                // It may be a session from a newer version.
                let version = object["schemaVersion"] as? Int ?? 0
                return version > TranscriptSession.currentSchemaVersion ? .newerVersion : .notPossible
            } else {
                notSessions += 1
            }
        }
        // Without one file that opens, the key may be the wrong one, not the files damaged.
        if let fileURL = undecryptable.first, !keyIsRight { return .postponed(fileURL) }
        guard !entries.isEmpty else { return .notPossible }

        let readableCount = entries.count
        entries = normalizedEntries(entries)
        do {
            try persistIndex(entries)
        } catch {
            logStorageFailure("session_index_rebuild_failed", "The missing session index could not be rebuilt.", error: error)
            return .notPossible
        }
        return .rebuilt(entries, TranscriptStoreRecoveryEvent(
            source: .rebuiltIndex,
            recoveredSessionCount: entries.count,
            unreadableFileCount: notSessions + undecryptable.count,
            misnamedFileCount: misnamed,
            unlistedOlderCount: readableCount - entries.count
        ))
    }

    private func protect(_ data: Data) throws -> Data {
        try sessionDataProtector.protect(data) { !hasEncryptedFiles() }
    }

    /// A new key could not open these files, and would take the place of the missing one.
    /// The index does not have to name them. Files of deleted sessions do not count, so
    /// that sessions can be deleted without their key.
    private func hasEncryptedFiles() -> Bool {
        let deletedNames = Set(pendingDeletionIDs.map { sessionFileURL(for: $0).lastPathComponent })
        for (folderURL, prefix) in [(indexURL.deletingLastPathComponent(), "sessions."), (sessionsDirectoryURL, "")] {
            guard fileManager.fileExists(atPath: folderURL.path) else { continue }
            // What cannot be read may be encrypted.
            guard let names = try? fileManager.contentsOfDirectory(atPath: folderURL.path) else { return true }
            for name in names where name.hasPrefix(prefix) && !name.hasPrefix(".") && !deletedNames.contains(name) {
                let fileURL = folderURL.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                if fileManager.fileExists(atPath: fileURL.path, isDirectory: &isDirectory), isDirectory.boolValue { continue }
                do {
                    let file = try FileHandle(forReadingFrom: fileURL)
                    defer { try? file.close() }
                    if KeychainSessionDataProtector.isEncrypted(try file.read(upToCount: 8) ?? Data()) { return true }
                } catch {
                    return true
                }
            }
        }
        return false
    }

    private func persist(_ sessions: [TranscriptSession]) throws {
        let parentDirectoryURL = indexURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentDirectoryURL.path) {
            try fileManager.createDirectory(at: parentDirectoryURL, withIntermediateDirectories: true)
        }
        if !fileManager.fileExists(atPath: sessionsDirectoryURL.path) {
            try fileManager.createDirectory(at: sessionsDirectoryURL, withIntermediateDirectories: true)
        }

        let normalizedSessions = normalizedSessions(sessions)
        for session in normalizedSessions {
            let data = try protect(encoder.encode(session))
            try data.write(to: sessionFileURL(for: session.id), options: [.atomic])
        }

        try persistIndex(normalizedSessions.map(SessionLibraryEntry.init(session:)))
        try retireLegacyStorage(entries: normalizedSessions.map(SessionLibraryEntry.init(session:)))
    }

    /// Retry recovery before a mutation, including after a temporarily locked keychain.
    /// An unreadable library must never be treated as an empty retention set.
    private func requireWritableStorage() throws {
        if !writesAllowed {
            let recoveredEntries = libraryEntries
            let recoveredSessions = sessions
            let recoveryEvent = lastLoadRecoveryEvent
            load()
            if !writesAllowed && !recoveredEntries.isEmpty {
                // A retry must not hide a legacy snapshot already recovered in memory.
                replaceState(with: recoveredEntries, loadedSessions: recoveredSessions)
                lastLoadRecoveryEvent = recoveryEvent
            }
        }
        guard writesAllowed else {
            if lastLoadRecoveryEvent?.source == .newerVersion {
                throw AppError.storageFailure("A session was saved by a newer version of SureForge Capture. Update the app, then open it again.")
            }
            throw AppError.storageFailure("Session history could not be recovered safely. Restore access to the existing history before saving or deleting sessions.")
        }
    }

    private func finishRecovery() {
        do {
            try retireLegacyStorage(entries: libraryEntries)
            writesAllowed = true
        } catch {
            logStorageFailure("session_store_migration_failed", "Legacy storage could not be safely retired; writes remain disabled.", error: error)
        }
    }

    private func retireLegacyStorage(entries: [SessionLibraryEntry]) throws {
        let legacyURLs = [storageURL, backupStorageURL].filter { fileManager.fileExists(atPath: $0.path) }
        guard !legacyURLs.isEmpty else { return }

        // Read back both indexes and every retained body before retiring the source.
        // This also repairs installations migrated by older versions which left plaintext behind.
        let primaryData = try Data(contentsOf: indexURL)
        let index = try decoder.decode(TranscriptStoreIndex.self, from: sessionDataProtector.unprotect(primaryData))
        guard index.entries == entries else {
            throw AppError.storageFailure("The migrated session index could not be verified.")
        }
        for entry in entries {
            guard let session = loadSessionFile(with: entry.id), session.id == entry.id else {
                throw AppError.storageFailure("A migrated session body could not be verified.")
            }
        }
        // A valid primary is authoritative. Repair a missing or stale backup instead
        // of permanently blocking retirement on damage we can recover safely.
        try primaryData.write(to: backupIndexURL, options: [.atomic])
        let backup = try decoder.decode(TranscriptStoreIndex.self, from: sessionDataProtector.unprotect(Data(contentsOf: backupIndexURL)))
        guard backup.entries == entries else {
            throw AppError.storageFailure("The migrated backup index could not be verified.")
        }
        // Commit the format boundary before deleting either source. A crash or removal
        // failure cannot make a stale legacy copy authoritative on a subsequent launch.
        try Data("partitioned\n".utf8).write(to: migrationMarkerURL, options: [.atomic])
        for url in legacyURLs { try fileManager.removeItem(at: url) }
    }

    private func loadSessions(from url: URL) -> [TranscriptSession]? {
        guard fileManager.fileExists(atPath: url.path) else {
            return nil
        }

        do {
            let data = try Data(contentsOf: url)
            return try decoder.decode([TranscriptSession].self, from: data)
        } catch {
            logger.warning(
                "session_store_decode_failed",
                "Session history could not be decoded from disk.",
                metadata: ["file": url.lastPathComponent]
            )
            return nil
        }
    }

    private func loadPartitionedState(from indexURL: URL) -> (entries: [SessionLibraryEntry], loadedSessions: [TranscriptSession])? {
        guard fileManager.fileExists(atPath: indexURL.path) else {
            return nil
        }

        do {
            // `unprotect` passes non-prefixed payloads straight through, so an
            // index written by an older build still loads and is rewritten
            // protected on the next save. No migration step needed.
            let indexData = try sessionDataProtector.unprotect(try Data(contentsOf: indexURL))
            let index = try decoder.decode(TranscriptStoreIndex.self, from: indexData)
            pendingDeletionIDs = Set(index.deletedIDs ?? []).subtracting(index.sessionIDs + index.entries.map(\.id))

            if !index.entries.isEmpty {
                return (normalizedEntries(index.entries), [])
            }

            let storedSessions = index.sessionIDs.compactMap { id in
                loadSessionFile(with: id)
            }
            guard storedSessions.count == index.sessionIDs.count else {
                return nil
            }

            let normalizedStoredSessions = normalizedSessions(storedSessions)
            let entries = normalizedStoredSessions.map(SessionLibraryEntry.init(session:))
            do {
                try persistIndex(entries)
            } catch {
                logStorageFailure(
                    "session_store_repair_failed",
                    "Loaded partitioned session history but could not re-persist the index; recovery will repeat on the next launch.",
                    error: error
                )
            }
            return (entries, [])
        } catch {
            logger.warning(
                "session_store_partitioned_decode_failed",
                "Partitioned session history could not be decoded from disk.",
                metadata: ["file": indexURL.lastPathComponent]
            )
            return nil
        }
    }

    private func loadSessionFile(with id: UUID) -> TranscriptSession? {
        let fileURL = sessionFileURL(for: id)
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return nil
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let unprotectedData = try sessionDataProtector.unprotect(data)
            return try decoder.decode(TranscriptSession.self, from: unprotectedData)
        } catch {
            logger.warning(
                "session_body_decode_failed",
                "A stored session body could not be decoded from disk.",
                metadata: [
                    "session_id": id.uuidString,
                    "file": fileURL.lastPathComponent
                ]
            )
            return nil
        }
    }

    /// Keeps one record per session id.
    ///
    /// A session index that names the same session twice - a merged library, a hand
    /// edit, or a writer that did not deduplicate - must not stop the app from
    /// starting, so the newest record of a repeated id wins and the duplicate is
    /// logged. No session file is removed: only the in-memory list is deduplicated.
    private func newestPerID<T>(
        _ records: [T],
        id: (T) -> UUID,
        updatedAt: (T) -> Date,
        createdAt: (T) -> Date
    ) -> [UUID: T] {
        var newest: [UUID: T] = [:]
        var duplicateCount = 0

        for record in records {
            guard let existing = newest[id(record)] else {
                newest[id(record)] = record
                continue
            }

            duplicateCount += 1
            let recordIsNewer = updatedAt(record) > updatedAt(existing)
                || (updatedAt(record) == updatedAt(existing) && createdAt(record) > createdAt(existing))
            if recordIsNewer {
                newest[id(record)] = record
            }
        }

        if duplicateCount > 0 {
            logger.warning(
                "session_store_duplicate_session_ids",
                "The session history named the same session more than once; the newest record of each was kept.",
                metadata: ["duplicate_count": "\(duplicateCount)"]
            )
        }

        return newest
    }

    private func normalizedSessions(_ sessions: [TranscriptSession]) -> [TranscriptSession] {
        let uniqueSessions = newestPerID(sessions, id: { $0.id }, updatedAt: { $0.updatedAt }, createdAt: { $0.createdAt }).values
        return Array(uniqueSessions)
            .sorted { lhs, rhs in
                if lhs.createdAt == rhs.createdAt {
                    return lhs.id.uuidString > rhs.id.uuidString
                }

                return lhs.createdAt > rhs.createdAt
            }
            .prefix(StoragePolicy.maximumStoredSessions)
            .map { $0 }
    }

    private func normalizedEntries(_ entries: [SessionLibraryEntry]) -> [SessionLibraryEntry] {
        let uniqueEntries = newestPerID(entries, id: { $0.id }, updatedAt: { $0.updatedAt }, createdAt: { $0.createdAt }).values
        return Array(uniqueEntries)
            .sorted { lhs, rhs in
                if lhs.createdAt == rhs.createdAt {
                    return lhs.id.uuidString > rhs.id.uuidString
                }

                return lhs.createdAt > rhs.createdAt
            }
            .prefix(StoragePolicy.maximumStoredSessions)
            .map { $0 }
    }

    private func replaceState(with entries: [SessionLibraryEntry], loadedSessions: [TranscriptSession]) {
        libraryEntries = normalizedEntries(entries)
        let retainedIDs = Set(libraryEntries.map(\.id))
        sessions = normalizedSessions(loadedSessions).filter { retainedIDs.contains($0.id) }
        sessionLookup = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { _, newest in newest })
    }

    private func persistIndex(_ entries: [SessionLibraryEntry]) throws {
        let parentDirectoryURL = indexURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentDirectoryURL.path) {
            try fileManager.createDirectory(at: parentDirectoryURL, withIntermediateDirectories: true)
        }

        let normalizedEntries = normalizedEntries(entries)
        let index = TranscriptStoreIndex(entries: normalizedEntries, deletedIDs: pendingDeletionIDs.sorted { $0.uuidString < $1.uuidString })
        // Protected at rest like the session bodies. The index carries the
        // full-transcript search text since #957; before that it held a
        // 160-character preview and was written in the clear. Either way it is
        // transcript content, and it sat unencrypted beside encrypted session
        // files — the inconsistency #954 names.
        let indexData = try protect(encoder.encode(index))
        try indexData.write(to: indexURL, options: [.atomic])
        do {
            try indexData.write(to: backupIndexURL, options: [.atomic])
        } catch {
            logStorageFailure(
                "session_backup_index_write_failed",
                "Wrote the primary session index but failed to write the backup index.",
                error: error,
                fileName: backupIndexURL.lastPathComponent
            )
        }
    }

    /// Logs a non-fatal storage failure (no PII beyond an optional file name) so
    /// swallowed I/O errors are observable instead of silently dropped.
    private func logStorageFailure(
        _ event: String,
        _ message: String,
        error: Error,
        fileName: String? = nil
    ) {
        var metadata: [String: String] = ["error": String(describing: type(of: error))]
        if let fileName {
            metadata["file_name"] = fileName
        }
        logger.warning(event, message, metadata: metadata)
    }

    private func persistSessionFile(for session: TranscriptSession) throws {
        let parentDirectoryURL = indexURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: parentDirectoryURL.path) {
            try fileManager.createDirectory(at: parentDirectoryURL, withIntermediateDirectories: true)
        }
        if !fileManager.fileExists(atPath: sessionsDirectoryURL.path) {
            try fileManager.createDirectory(at: sessionsDirectoryURL, withIntermediateDirectories: true)
        }

        let data = try protect(encoder.encode(session))
        try data.write(to: sessionFileURL(for: session.id), options: [.atomic])
    }

    /// Deletes the files of sessions that were deleted or dropped, including those that
    /// an earlier attempt or a crash left behind.
    private func deletePendingSessionFiles(
        entries: [SessionLibraryEntry],
        evictedIDs: Set<UUID> = [],
        keepingArtifactsOf deletedIDs: Set<UUID> = []
    ) {
        guard !pendingDeletionIDs.isEmpty else { return }
        for id in pendingDeletionIDs {
            let fileURL = sessionFileURL(for: id)
            guard fileManager.fileExists(atPath: fileURL.path) else {
                pendingDeletionIDs.remove(id)
                continue
            }

            // Read the session before deleting its file: the artifacts
            // directory path lives inside it, and once the JSON is gone the
            // screenshots and audio are unreachable forever.
            // A draft found later belongs to a recording that is listed as unfinished.
            if let artifactsRemover, !deletedIDs.contains(id),
               let artifactsDirectoryURL = loadSessionFile(with: id)?.artifactsDirectoryURL,
               evictedIDs.contains(id) || !fileManager.fileExists(
                   atPath: artifactsDirectoryURL.appendingPathComponent(SessionArtifactsService.draftFileName).path
               ),
               case .failed(let message) = artifactsRemover(artifactsDirectoryURL) {
                logStorageFailure(
                    "session_artifacts_evict_failed",
                    "Removed a dropped session but could not remove its artifacts.",
                    error: AppError.storageFailure(message),
                    fileName: artifactsDirectoryURL.lastPathComponent
                )
            }

            do {
                try fileManager.removeItem(at: fileURL)
                pendingDeletionIDs.remove(id)
            } catch {
                logStorageFailure(
                    "session_file_delete_failed",
                    "Failed to delete the file of a deleted session; it is tried again later.",
                    error: error,
                    fileName: fileURL.lastPathComponent
                )
            }
        }
        // Without this the index only names files that are gone, which is harmless.
        try? persistIndex(entries)

        // Surface the retention cap. It is documented nowhere in the UI and the
        // spec frames deletion as user-driven only, so dropping sessions
        // without saying so is data loss the user never agreed to.
        if !evictedIDs.isEmpty {
            lastLoadRecoveryEvent = TranscriptStoreRecoveryEvent(
                source: .retentionEviction,
                recoveredSessionCount: evictedIDs.count
            )
        }
    }

    private func cacheLoadedSession(_ session: TranscriptSession) {
        guard libraryEntries.contains(where: { $0.id == session.id }) else {
            return
        }

        sessionLookup[session.id] = session
        sessions = upsertLoadedSession(session, retainedIDs: Set(libraryEntries.map(\.id)))
    }

    private func upsertLoadedSession(_ session: TranscriptSession, retainedIDs: Set<UUID>) -> [TranscriptSession] {
        var updatedSessions = sessions.filter { retainedIDs.contains($0.id) }
        updatedSessions.removeAll { $0.id == session.id }
        updatedSessions.insert(session, at: 0)
        return normalizedSessions(updatedSessions)
    }

    private static func makeAppSupportDirectory(fileManager: FileManager) -> URL {
        AppSupportLocation.appDirectory(fileManager: fileManager)
    }

    private static func makeBackupURL(for storageURL: URL) -> URL {
        storageURL.deletingPathExtension().appendingPathExtension("backup.json")
    }

    private func sessionFileURL(for id: UUID) -> URL {
        sessionsDirectoryURL.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }
}

private struct TranscriptStoreIndex: Codable {
    let version: Int
    let entries: [SessionLibraryEntry]
    let sessionIDs: [UUID]
    let deletedIDs: [UUID]?

    private enum CodingKeys: String, CodingKey {
        case version
        case entries
        case sessionIDs
        case deletedIDs
    }

    /// Lenient on purpose (#1017).
    ///
    /// A v1 index wrote only `sessionIDs`. With `entries` decoded strictly, that
    /// file threw `keyNotFound` and `loadPartitionedState` returned nil for both
    /// the primary and backup index — which made the `sessionIDs` recovery path
    /// directly below it unreachable for the exact file it was written to
    /// recover. The library then read as empty while every session JSON sat
    /// intact on disk, and `load()` fell through to a legacy path that deletes
    /// unreferenced sessions and (since #960) their artifacts.
    ///
    /// A missing key here is a format we can still recover from; refusing to
    /// parse it is what turns an old file into a lost library.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        let decodedEntries = try container.decodeIfPresent([SessionLibraryEntry].self, forKey: .entries)
        let decodedSessionIDs = try container.decodeIfPresent([UUID].self, forKey: .sessionIDs)

        // Lenient about a MISSING key, not about a file that names no sessions
        // at all. `{}` must still throw.
        //
        // Both reviewers caught this in the first cut of the fix: defaulting
        // both to [] made an empty or unrecognized object parse as a valid
        // EMPTY library. `loadPartitionedState` then passed its `0 == 0` guard,
        // called `persistIndex([])` — which overwrites the good BACKUP index
        // too — and returned success, so neither the backup nor the legacy
        // fallback could run. The next save would then treat every intact
        // session file as unreferenced and delete it with its artifacts.
        //
        // Throwing here keeps that path exactly as loud as it was before.
        guard decodedEntries != nil || decodedSessionIDs != nil else {
            throw DecodingError.keyNotFound(
                CodingKeys.entries,
                DecodingError.Context(
                    codingPath: container.codingPath,
                    debugDescription: "session index names neither entries nor sessionIDs; treating as corrupt so backup recovery still runs"
                )
            )
        }

        entries = decodedEntries ?? []
        sessionIDs = decodedSessionIDs ?? []
        deletedIDs = try container.decodeIfPresent([UUID].self, forKey: .deletedIDs)
    }

    init(version: Int = 2, entries: [SessionLibraryEntry], sessionIDs: [UUID]? = nil, deletedIDs: [UUID] = []) {
        self.version = version
        self.entries = entries
        self.sessionIDs = sessionIDs ?? entries.map(\.id)
        self.deletedIDs = deletedIDs.isEmpty ? nil : deletedIDs
    }
}
