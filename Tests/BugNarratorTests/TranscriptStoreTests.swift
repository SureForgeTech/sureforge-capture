import Foundation
import XCTest
@testable import BugNarrator

final class TranscriptStoreTests: XCTestCase {
    func testFailedRecoveryRejectsMutationsAndPreservesBodiesUntilIndexesAreRestored() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("sessions.json")
        let session = makeSampleTranscriptSession(index: 1)
        try TranscriptStore(storageURL: storage).add(session)
        let indexes = ["sessions.index.json", "sessions.index.backup.json"].map { root.appendingPathComponent($0) }
        let originalIndex = try Data(contentsOf: indexes[0])
        let body = root.appendingPathComponent("Sessions/\(session.id).json")
        let originalBody = try Data(contentsOf: body)
        let corrupt = Data("corrupt".utf8)
        for index in indexes { try corrupt.write(to: index) }
        var artifactRemovals = 0
        let store = TranscriptStore(storageURL: storage, artifactsRemover: { _ in
            artifactRemovals += 1
            return .removed
        })
        XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)))
        XCTAssertThrowsError(try store.removeSessions(withIDs: [session.id]))
        XCTAssertEqual(try Data(contentsOf: body), originalBody)
        for index in indexes { XCTAssertEqual(try Data(contentsOf: index), corrupt) }
        XCTAssertEqual(artifactRemovals, 0)
        XCTAssertEqual(store.lastLoadRecoveryEvent?.source, .failed)

        for index in indexes { try originalIndex.write(to: index) }
        let newSession = makeSampleTranscriptSession(index: 3)
        try store.add(newSession)
        XCTAssertEqual(Set(store.allStoredSessionIDs()), [session.id, newSession.id])
        XCTAssertEqual(store.session(with: session.id), session)
    }

    func testUnreadableBodyDirectoryDoesNotEnableWrites() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("sessions.json")
        let session = makeSampleTranscriptSession(index: 1)
        try TranscriptStore(storageURL: storage).add(session)
        for name in ["sessions.index.json", "sessions.index.backup.json"] {
            try FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
        let files = UnreadableSessionDirectoryFileManager()
        let store = TranscriptStore(fileManager: files, storageURL: storage)
        XCTAssertEqual(store.lastLoadRecoveryEvent?.source, .failed)
        XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)))
        files.denyEnumeration = false
        try store.add(makeSampleTranscriptSession(index: 2))
        XCTAssertEqual(store.sessionCount, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sessions/\(session.id).json").path))
    }

    func testMissingIndexesAreRebuiltFromTheSessionFiles() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("sessions.json")
        let session = makeSampleTranscriptSession(index: 1)
        try TranscriptStore(storageURL: storage).add(session)
        for name in ["sessions.index.json", "sessions.index.backup.json"] {
            try FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
        let store = TranscriptStore(storageURL: storage)
        try store.add(makeSampleTranscriptSession(index: 2))
        XCTAssertEqual(store.sessionCount, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sessions/\(session.id).json").path))
    }

    /// The first save writes the folder, the session file, the index and its backup.
    /// Each case is what is on disk when the app stops at that point.
    @MainActor
    func testACrashAtAnyStepOfTheFirstSaveLeavesAWorkingLibrary() throws {
        let body = "Sessions/<id>.json", temporary = ".dat.nosync1234.AbCdEf"
        let index = "sessions.index.json", backup = "sessions.index.backup.json"
        let steps: [(files: [String], saved: Bool)] = [
            ([], false),
            (["Sessions/"], false),
            (["Sessions/\(temporary)"], false),
            ([body], true),
            ([body, temporary], true),
            ([body, index], true),
            ([body, index, temporary], true),
            ([body, index, backup], true)
        ]
        for step in steps {
            let root = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let artifacts = SessionArtifactsService(rootDirectoryURL: root.appendingPathComponent("SessionAssets"))
            let recovery = RecoveredRecordingDraftRecovery(artifactsService: artifacts)
            let id = UUID()
            let folder = try artifacts.createArtifactsDirectory(for: id)
            let screenshotURL = folder.appendingPathComponent("shot.png")
            try Data("shot".utf8).write(to: screenshotURL)
            let audioURL = root.appendingPathComponent("RecoveredRecordings/a.wav")
            try FileManager.default.createDirectory(
                at: audioURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data("audio".utf8).write(to: audioURL)
            try artifacts.saveDraft(RecordingSessionDraft(
                sessionID: id, artifactsDirectoryURL: folder, audioFileNames: ["a.wav"]
            ))
            let session = TranscriptSession(
                id: id, createdAt: Date(timeIntervalSince1970: 1), transcript: "First.", duration: 1,
                model: "whisper-1", languageHint: nil, prompt: nil, artifactsDirectoryPath: folder.path
            )
            let complete = root.appendingPathComponent("complete")
            try TranscriptStore(storageURL: complete.appendingPathComponent("sessions.json")).add(session)
            let library = root.appendingPathComponent("library")
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
            for file in step.files.map({ $0.replacingOccurrences(of: "<id>", with: id.uuidString) }) {
                let url = library.appendingPathComponent(file)
                try FileManager.default.createDirectory(
                    at: file.hasSuffix("/") ? url : url.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                if file.hasSuffix(temporary) {
                    try Data("half".utf8).write(to: url)
                } else if !file.hasSuffix("/") {
                    try FileManager.default.copyItem(at: complete.appendingPathComponent(file), to: url)
                }
            }
            func open() -> TranscriptStore {
                TranscriptStore(
                    storageURL: library.appendingPathComponent("sessions.json"),
                    artifactsRemover: AppBootstrap.makeArtifactsRemover(artifactsService: artifacts)
                )
            }

            let store = open()
            XCTAssertEqual(store.allStoredSessionIDs(), step.saved ? [id] : [], "\(step.files)")
            XCTAssertEqual(
                recovery.recoveredDrafts(completedSessionIDs: Set(store.allStoredSessionIDs())).map(\.draft.sessionID),
                step.saved ? [] : [id],
                "It is listed once, as saved or as unfinished: \(step.files)"
            )
            let second = makeSampleTranscriptSession(index: 2)
            XCTAssertNoThrow(try store.add(second), "\(step.files)")

            let reopened = open()
            XCTAssertNil(reopened.lastLoadRecoveryEvent)
            XCTAssertEqual(Set(reopened.allStoredSessionIDs()), step.saved ? [id, second.id] : [second.id])
            XCTAssertEqual(reopened.session(with: id), step.saved ? session : nil)
            XCTAssertTrue(FileManager.default.fileExists(atPath: screenshotURL.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: audioURL.path))
            XCTAssertEqual(artifacts.loadDrafts().map(\.sessionID), [id], "The draft still names the audio.")
        }
    }

    func testARebuildLeavesOtherFilesAloneAndListsNoSessionTwice() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        let damagedName = "\(UUID().uuidString).json"
        _ = try library.write(Data("damaged".utf8), damagedName)
        _ = try library.write(Data("earlier".utf8), damagedName + ".unreadable")
        _ = try library.write(Data(contentsOf: library.bodyURL), "\(UUID().uuidString).json")
        let others = try library.sessionFiles().filter { $0.key != library.bodyURL.lastPathComponent }

        let store = library.open()

        XCTAssertEqual(store.allStoredSessionIDs(), [library.session.id])
        XCTAssertEqual(store.lastLoadRecoveryEvent, TranscriptStoreRecoveryEvent(
            source: .rebuiltIndex, recoveredSessionCount: 1, unreadableFileCount: 1, misnamedFileCount: 1
        ))
        let message = try XCTUnwrap(store.lastLoadRecoveryEvent?.userMessage)
        XCTAssertTrue(message.contains("1 session file could not be read."))
        XCTAssertTrue(message.contains("1 session file, such as a copy,"))
        XCTAssertTrue(message.contains("A session you deleted is listed again if"))
        try store.add(makeSampleTranscriptSession(index: 2))
        try store.removeSessions(withIDs: Set(store.allStoredSessionIDs()))
        XCTAssertEqual(try library.sessionFiles(), others)
    }

    func testAFileThatCannotBeReadNowPostponesTheRebuild() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        let other = makeSampleTranscriptSession(index: 3)
        let otherURL = try library.write(JSONEncoder().encode(other), "\(other.id.uuidString).json")
        let before = try library.sessionFiles()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: otherURL.path)

        let store = library.open()
        XCTAssertEqual(store.lastLoadRecoveryEvent?.source, .rebuildPostponed)
        XCTAssertEqual(store.lastLoadRecoveryEvent?.blockingFileURL?.path, otherURL.path)
        XCTAssertTrue(store.lastLoadRecoveryEvent?.userMessage.contains(otherURL.lastPathComponent) == true)
        XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)))
        XCTAssertFalse(library.hasIndex)

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: otherURL.path)
        XCTAssertEqual(try library.sessionFiles(), before)
        try store.add(makeSampleTranscriptSession(index: 2))
        XCTAssertEqual(store.sessionCount, 3)
        XCTAssertEqual(store.session(with: other.id), other)
    }

    func testAMissingOrWrongKeyPostponesTheRebuild() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        let rightKey = MockKeychainService(), wrongKey = MockKeychainService(), noKey = MockKeychainService()
        let encrypted = makeSampleTranscriptSession(index: 3)
        let encryptedURL = try library.write(
            KeychainSessionDataProtector(keychainService: rightKey).protect(JSONEncoder().encode(encrypted)),
            "\(encrypted.id.uuidString).json"
        )
        _ = try KeychainSessionDataProtector(keychainService: wrongKey).protect(Data())
        let before = try library.sessionFiles()

        for keychain in [noKey, wrongKey] {
            let store = library.open(KeychainSessionDataProtector(keychainService: keychain))
            XCTAssertEqual(store.lastLoadRecoveryEvent?.source, .rebuildPostponed)
            let message = store.lastLoadRecoveryEvent?.userMessage ?? ""
            if keychain === noKey {
                // No button and no advice to move files that are fine.
                XCTAssertNil(store.lastLoadRecoveryEvent?.blockingFileURL)
                XCTAssertTrue(message.hasSuffix("Unlock the login keychain, then reopen the app."), message)
                XCTAssertFalse(message.contains("Finder") || message.contains("move"), message)
            } else {
                // The key is there, so the file may be damaged.
                XCTAssertEqual(store.lastLoadRecoveryEvent?.blockingFileURL?.path, encryptedURL.path)
            }
            XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)))
            XCTAssertEqual(try library.sessionFiles(), before)
            XCTAssertFalse(library.hasIndex)
        }
        XCTAssertTrue(noKey.values.isEmpty, "Reading must not replace a missing key.")

        // The key opens one file, so the other one is damaged.
        let lastByte = try XCTUnwrap(before[encryptedURL.lastPathComponent]?.last)
        _ = try library.write(Data(contentsOf: encryptedURL).dropLast() + [lastByte ^ 1], "\(UUID().uuidString).json")
        let store = library.open(KeychainSessionDataProtector(keychainService: rightKey))
        XCTAssertEqual(Set(store.allStoredSessionIDs()), [library.session.id, encrypted.id])
        XCTAssertEqual(store.lastLoadRecoveryEvent?.unreadableFileCount, 1)
    }

    func testNoNewKeyIsCreatedWhileEncryptedFilesExist() throws {
        let encrypted = try KeychainSessionDataProtector(keychainService: MockKeychainService()).protect(Data("{}".utf8))
        // The index is readable and does not name the file.
        for name in ["Sessions/\(UUID().uuidString).json", "Sessions/copy.old", "sessions.index.v3.json"] {
            let library = try LibraryWithoutIndex()
            defer { library.cleanup() }
            _ = library.open()
            XCTAssertTrue(library.hasIndex)
            let url = library.root.appendingPathComponent(name)
            try encrypted.write(to: url)
            let before = try library.sessionFiles()
            let index = try Data(contentsOf: library.root.appendingPathComponent("sessions.index.json"))
            let keychain = MockKeychainService()
            let store = library.open(KeychainSessionDataProtector(keychainService: keychain))
            XCTAssertEqual(store.allStoredSessionIDs(), [library.session.id])

            XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)), name) {
                XCTAssertTrue($0.localizedDescription.contains("Unlock the login keychain, then reopen the app."))
            }
            XCTAssertThrowsError(try store.removeSessions(withIDs: [library.session.id]), name)

            XCTAssertTrue(keychain.values.isEmpty, name)
            XCTAssertEqual(try library.sessionFiles(), before, name)
            XCTAssertEqual(try Data(contentsOf: library.root.appendingPathComponent("sessions.index.json")), index, name)

            // An unreadable file may be encrypted too.
            try Data("plain".utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
            XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)), name)
            XCTAssertTrue(keychain.values.isEmpty, name)

            // Without encrypted files there is nothing that a new key could lock out.
            try FileManager.default.removeItem(at: url)
            try store.add(makeSampleTranscriptSession(index: 2))
            XCTAssertEqual(keychain.values.count, 1, name)
        }
    }

    func testAnEncryptedSessionCanBeDeletedWithoutItsKey() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        _ = library.open()
        try KeychainSessionDataProtector(keychainService: MockKeychainService())
            .protect(JSONEncoder().encode(library.session)).write(to: library.bodyURL)
        let store = library.open(KeychainSessionDataProtector(keychainService: MockKeychainService()))

        XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)))
        try store.removeSessions(withIDs: [library.session.id])

        XCTAssertEqual(try library.sessionFiles(), [:])
        XCTAssertEqual(store.sessionCount, 0)
    }

    func testMovingTheOnlyUnreadableFileAwayOpensAMigratedLibrary() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        try Data("partitioned".utf8).write(to: library.root.appendingPathComponent("sessions.migrated"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: library.bodyURL.path)
        let store = library.open()
        XCTAssertEqual(store.lastLoadRecoveryEvent?.blockingFileURL?.path, library.bodyURL.path)
        XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)))

        let movedURL = library.root.appendingPathComponent("moved.json")
        try FileManager.default.moveItem(at: library.bodyURL, to: movedURL)
        let added = makeSampleTranscriptSession(index: 2)
        try store.add(added)

        XCTAssertNil(store.lastLoadRecoveryEvent)
        XCTAssertEqual(library.open().allStoredSessionIDs(), [added.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: movedURL.path))
    }

    func testARebuildThatCannotFinishChangesNothingAndRunsAgain() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        _ = try library.write(Data("damaged".utf8), "\(UUID().uuidString).json")
        let before = try library.sessionFiles()

        // The key or the index fails, as when the app stops at that point.
        for failsToRead in [true, false] {
            let store = library.open(FailingProtector(failsToRead: failsToRead))
            XCTAssertEqual(store.lastLoadRecoveryEvent?.source, failsToRead ? .rebuildPostponed : .failed)
            XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)))
            XCTAssertEqual(try library.sessionFiles(), before)
            XCTAssertFalse(library.hasIndex)
        }
        XCTAssertEqual(library.open().allStoredSessionIDs(), [library.session.id])
    }

    func testTheMigrationMarkerAllowsARebuildButNotAnEmptyLibrary() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        try Data("partitioned".utf8).write(to: library.root.appendingPathComponent("sessions.migrated"))
        let body = try Data(contentsOf: library.bodyURL)
        try FileManager.default.removeItem(at: library.bodyURL)
        _ = try library.write(Data("half".utf8), ".dat.nosync1234.AbCdEf")

        // There was a history, and all of it is gone. It must not look like a first start.
        XCTAssertEqual(library.open().lastLoadRecoveryEvent?.source, .failed)

        try body.write(to: library.bodyURL)
        XCTAssertEqual(library.open().allStoredSessionIDs(), [library.session.id])
    }

    func testASaveNeverDeletesASessionThatTheIndexDoesNotKnow() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        var removedFolders: [URL] = []
        let store = TranscriptStore(
            storageURL: library.root.appendingPathComponent("sessions.json"),
            artifactsRemover: { removedFolders.append($0); return .removed }
        )
        let unknown = TranscriptSession(
            id: UUID(), createdAt: Date(), transcript: "Unknown.", duration: 1, model: "whisper-1",
            languageHint: nil, prompt: nil, artifactsDirectoryPath: library.root.appendingPathComponent("Shots").path
        )
        let unknownURL = try library.write(JSONEncoder().encode(unknown), "\(unknown.id.uuidString).json")

        try store.add(makeSampleTranscriptSession(index: 2))
        try store.removeSessions(withIDs: [library.session.id])

        XCTAssertTrue(FileManager.default.fileExists(atPath: unknownURL.path))
        XCTAssertEqual(removedFolders, [])
        // Nor does a save of that session that fails.
        let indexURL = library.root.appendingPathComponent("sessions.index.json")
        try FileManager.default.removeItem(at: indexURL)
        try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.add(unknown))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unknownURL.path))
    }

    func testADeletedSessionWhoseFileStayedIsDeletedLater() throws {
        for hasDraft in [false, true] {
            let library = try LibraryWithoutIndex()
            defer { library.cleanup() }
            var removedFolders: [URL] = []
            func open() -> TranscriptStore {
                TranscriptStore(
                    storageURL: library.root.appendingPathComponent("sessions.json"),
                    artifactsRemover: { removedFolders.append($0); return .removed }
                )
            }
            let folder = library.root.appendingPathComponent("Shots")
            let session = TranscriptSession(
                id: UUID(), createdAt: Date(), transcript: "Delete me.", duration: 1, model: "whisper-1",
                languageHint: nil, prompt: nil, artifactsDirectoryPath: folder.path
            )
            let bodyURL = library.root.appendingPathComponent("Sessions/\(session.id.uuidString).json")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if hasDraft {
                try Data().write(to: folder.appendingPathComponent(SessionArtifactsService.draftFileName))
            }
            let store = TranscriptStore(storageURL: library.root.appendingPathComponent("sessions.json"))
            try store.add(session)

            try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: bodyURL.path)
            try store.removeSessions(withIDs: [session.id])
            XCTAssertTrue(store.lastRemovalLeftFiles)
            XCTAssertNotEqual(store.lastLoadRecoveryEvent?.source, .retentionEviction)
            XCTAssertEqual(open().allStoredSessionIDs(), [library.session.id])
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: bodyURL.path)
            removedFolders = []

            let reopened = open()
            XCTAssertFalse(FileManager.default.fileExists(atPath: bodyURL.path))
            XCTAssertNil(reopened.lastLoadRecoveryEvent)
            XCTAssertEqual(removedFolders.map(\.path), hasDraft ? [] : [folder.path], "A draft is an unfinished recording.")

            // Saved again by the run that still wants to delete it, it stays.
            try store.add(session)
            XCTAssertEqual(open().session(with: session.id), session)
            try store.removeSessions(withIDs: [session.id])
            XCTAssertFalse(store.lastRemovalLeftFiles)
        }
    }

    func testARebuildSaysWhenOlderSessionsAreNotListed() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        for index in 2...502 {
            let session = makeSampleTranscriptSession(index: index)
            _ = try library.write(JSONEncoder().encode(session), "\(session.id.uuidString).json")
        }

        let store = library.open()

        XCTAssertEqual(store.sessionCount, 500)
        XCTAssertTrue(store.lastLoadRecoveryEvent?.userMessage.contains(
            "Only the newest 500 sessions are listed. The files of 2 older sessions are still"
        ) == true)
        XCTAssertEqual(try library.sessionFiles().count, 502)
    }

    func testAnOlderBackupDoesNotDeleteASessionThatWasSavedAgain() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        let indexURL = library.root.appendingPathComponent("sessions.index.json")
        let store = library.open()
        let session = makeSampleTranscriptSession(index: 2)
        let bodyURL = library.root.appendingPathComponent("Sessions/\(session.id.uuidString).json")
        try store.add(session)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: bodyURL.path)
        try store.removeSessions(withIDs: [session.id])
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: bodyURL.path)
        let olderIndex = try Data(contentsOf: indexURL)
        try store.add(session)
        // The last write of the backup failed, and then the index was lost.
        try olderIndex.write(to: library.root.appendingPathComponent("sessions.index.backup.json"))
        try FileManager.default.removeItem(at: indexURL)

        let recovered = library.open()
        XCTAssertEqual(recovered.lastLoadRecoveryEvent?.source, .backup)
        try recovered.add(makeSampleTranscriptSession(index: 3))

        XCTAssertTrue(FileManager.default.fileExists(atPath: bodyURL.path))
    }

    func testAListedSessionIsNotDeletedWhenTheIndexAlsoCallsItDeleted() throws {
        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        XCTAssertEqual(library.open().sessionCount, 1)
        let indexURL = library.root.appendingPathComponent("sessions.index.json")
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
        index["deletedIDs"] = [library.session.id.uuidString]
        try JSONSerialization.data(withJSONObject: index).write(to: indexURL)

        XCTAssertEqual(library.open().session(with: library.session.id), library.session)
    }

    func testNoIndexIsRebuiltWhenThatIsNotClearlySafe() throws {
        let newer = Data("BNENC2\nx".utf8)
        let cases: [(name: String, contents: Data)] = [
            ("sessions.index.json", newer),
            ("sessions.index.backup.json", Data("damaged".utf8)),
            ("sessions.index.v3.json", newer),
            ("sessions.json", try JSONEncoder().encode([makeSampleTranscriptSession(index: 5)])),
            ("Sessions/\(UUID().uuidString).json", Data(#"{"id":"1","format":3}"#.utf8))
        ]
        for (name, contents) in cases {
            let library = try LibraryWithoutIndex()
            defer { library.cleanup() }
            let url = library.root.appendingPathComponent(name)
            try contents.write(to: url)

            let store = library.open()

            XCTAssertEqual(store.lastLoadRecoveryEvent?.source, .failed, name)
            XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)), name)
            XCTAssertEqual(try Data(contentsOf: url), contents, name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: library.bodyURL.path), name)
        }

        let library = try LibraryWithoutIndex()
        defer { library.cleanup() }
        try Data("damaged".utf8).write(to: library.bodyURL)
        XCTAssertThrowsError(try library.open().add(makeSampleTranscriptSession(index: 2)), "Nothing can be read.")
        XCTAssertEqual(try Data(contentsOf: library.bodyURL), Data("damaged".utf8))
    }

    func testASessionFromANewerVersionIsNeitherListedNorHidden() throws {
        let newer = TranscriptSession(
            id: UUID(), createdAt: Date(), transcript: "Newer.", duration: 1, model: "whisper-1",
            languageHint: nil, prompt: nil, schemaVersion: TranscriptSession.currentSchemaVersion + 1
        )
        let contents = [
            try JSONEncoder().encode(newer),
            Data(#"{"id":"1","schemaVersion":2}"#.utf8),
            Data("BNENC2\nx".utf8)
        ]
        for (index, data) in contents.enumerated() {
            let library = try LibraryWithoutIndex()
            defer { library.cleanup() }
            let url = try library.write(data, "\(newer.id.uuidString).json")
            let before = try library.sessionFiles()

            let store = library.open()

            XCTAssertEqual(store.lastLoadRecoveryEvent?.source, .newerVersion, "\(index)")
            XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2))) {
                XCTAssertTrue($0.localizedDescription.contains("saved by a newer version of SureForge Capture. Update the app"))
            }
            XCTAssertEqual(try library.sessionFiles(), before)
            XCTAssertFalse(library.hasIndex)

            try FileManager.default.removeItem(at: url)
            XCTAssertEqual(library.open().allStoredSessionIDs(), [library.session.id])
        }
    }

    func testLegacyCopiesAreRetiredAndCannotResurrectDeletedSessions() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("sessions.json")
        let backup = root.appendingPathComponent("sessions.backup.json")
        let session = makeSampleTranscriptSession(index: 1)
        let legacy = try JSONEncoder().encode([session])
        try legacy.write(to: storage)
        try legacy.write(to: backup)
        let store = TranscriptStore(storageURL: storage)
        XCTAssertEqual(store.session(with: session.id), session)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: backup.path))
        try store.removeSessions(withIDs: [session.id])
        // Even a stale source restored externally must not cross the committed format boundary.
        try legacy.write(to: backup)
        for name in ["sessions.index.json", "sessions.index.backup.json"] {
            try Data("corrupt".utf8).write(to: root.appendingPathComponent(name))
        }
        let reloaded = TranscriptStore(storageURL: storage)
        XCTAssertTrue(reloaded.libraryEntries.isEmpty)
        XCTAssertEqual(reloaded.lastLoadRecoveryEvent?.source, .failed)
        XCTAssertThrowsError(try reloaded.add(makeSampleTranscriptSession(index: 2)))
    }

    func testStaleLegacyCannotResurrectAnEmptyPartitionedHistory() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("sessions.json")
        let session = makeSampleTranscriptSession(index: 1)
        let store = TranscriptStore(storageURL: storage)
        try store.add(session)
        try store.removeSessions(withIDs: [session.id])
        try JSONEncoder().encode([session]).write(to: storage)
        for name in ["sessions.index.json", "sessions.index.backup.json"] {
            try Data("corrupt".utf8).write(to: root.appendingPathComponent(name))
        }
        let reloaded = TranscriptStore(storageURL: storage)
        XCTAssertTrue(reloaded.libraryEntries.isEmpty)
        XCTAssertEqual(reloaded.lastLoadRecoveryEvent?.source, .failed)
        XCTAssertThrowsError(try reloaded.add(makeSampleTranscriptSession(index: 2)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sessions/\(session.id).json").path))
    }

    func testStaleLegacyCannotReplaceUnreadablePartitionedHistory() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("sessions.json")
        let older = makeSampleTranscriptSession(index: 1)
        let newer = makeSampleTranscriptSession(index: 2)
        let store = TranscriptStore(storageURL: storage)
        try store.add(older)
        try store.add(newer)
        let legacy = try JSONEncoder().encode([older])
        try legacy.write(to: storage)
        for name in ["sessions.index.json", "sessions.index.backup.json"] {
            try Data("corrupt".utf8).write(to: root.appendingPathComponent(name))
        }
        let reloaded = TranscriptStore(storageURL: storage)
        XCTAssertEqual(reloaded.lastLoadRecoveryEvent?.source, .failed)
        XCTAssertThrowsError(try reloaded.add(makeSampleTranscriptSession(index: 3)))
        XCTAssertEqual(try Data(contentsOf: storage), legacy)
        for session in [older, newer] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sessions/\(session.id).json").path))
        }
    }

    func testExistingPartitionedStoreRetiresLeftoverLegacyCopies() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("sessions.json")
        let session = makeSampleTranscriptSession(index: 1)
        try TranscriptStore(storageURL: storage).add(session)
        try JSONEncoder().encode([session]).write(to: storage)
        // Older indexes used preview-only search metadata; it is not body identity.
        let indexURL = root.appendingPathComponent("sessions.index.json")
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? [String: Any])
        var entries = try XCTUnwrap(index["entries"] as? [[String: Any]])
        entries[0]["searchIndexText"] = "old preview-only search text"
        index["entries"] = entries
        try JSONSerialization.data(withJSONObject: index).write(to: indexURL)
        try Data("corrupt".utf8).write(to: root.appendingPathComponent("sessions.index.backup.json"))
        let reloaded = TranscriptStore(storageURL: storage)
        XCTAssertEqual(reloaded.session(with: session.id), session)
        XCTAssertFalse(FileManager.default.fileExists(atPath: storage.path))
        try reloaded.add(makeSampleTranscriptSession(index: 2))
    }

    func testTranscriptStorePersistsSessionsAcrossReloads() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let keychain = MockKeychainService()
        let protector = KeychainSessionDataProtector(keychainService: keychain)
        let firstStore = TranscriptStore(storageURL: storageURL, sessionDataProtector: protector)
        let session = makeSampleTranscriptSession(index: 1)

        try firstStore.add(session)

        let secondStore = TranscriptStore(storageURL: storageURL, sessionDataProtector: protector)
        let sessionData = try Data(
            contentsOf: rootDirectoryURL
                .appendingPathComponent("Sessions", isDirectory: true)
                .appendingPathComponent(session.id.uuidString)
                .appendingPathExtension("json")
        )

        XCTAssertTrue(secondStore.sessions.isEmpty)
        XCTAssertEqual(secondStore.libraryEntries.map(\.id), [session.id])
        XCTAssertEqual(secondStore.session(with: session.id), session)
        XCTAssertNil(sessionData.range(of: Data("Transcript 1".utf8)))
        XCTAssertTrue(FileManager.default.fileExists(atPath: rootDirectoryURL.appendingPathComponent("sessions.index.json").path))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: rootDirectoryURL
                    .appendingPathComponent("Sessions", isDirectory: true)
                    .appendingPathComponent(session.id.uuidString)
                    .appendingPathExtension("json")
                    .path
            )
        )
    }

    func testTranscriptStoreKeepsMostRecentFiveHundredSessions() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let store = TranscriptStore(storageURL: storageURL)

        for index in 0..<505 {
            try store.add(makeSampleTranscriptSession(index: index))
        }

        XCTAssertEqual(store.sessions.count, 500)
        XCTAssertEqual(store.sessions.first?.transcript, "Transcript 504")
        XCTAssertEqual(store.sessions.last?.transcript, "Transcript 5")
    }

    func testTranscriptStoreRemovesSessionsAndPersistsDeletion() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let store = TranscriptStore(storageURL: storageURL)
        let firstSession = makeSampleTranscriptSession(index: 1)
        let secondSession = makeSampleTranscriptSession(index: 2)

        try store.add(firstSession)
        try store.add(secondSession)

        let removedSessions = try store.removeSessions(withIDs: [firstSession.id])
        let reloadedStore = TranscriptStore(storageURL: storageURL)

        XCTAssertEqual(removedSessions, [firstSession])
        XCTAssertEqual(reloadedStore.libraryEntries.map(\.id), [secondSession.id])
        XCTAssertEqual(reloadedStore.session(with: secondSession.id), secondSession)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: rootDirectoryURL
                    .appendingPathComponent("Sessions", isDirectory: true)
                    .appendingPathComponent(firstSession.id.uuidString)
                    .appendingPathExtension("json")
                    .path
            )
        )
    }

    func testTranscriptStoreMigratesLegacyMonolithicSessionsOnLoad() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let session = makeSampleTranscriptSession(index: 1)
        let data = try JSONEncoder().encode([session])
        try data.write(to: storageURL, options: [.atomic])

        let store = TranscriptStore(storageURL: storageURL)

        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertEqual(store.libraryEntries.map(\.id), [session.id])
        XCTAssertEqual(store.session(with: session.id), session)
        XCTAssertTrue(FileManager.default.fileExists(atPath: rootDirectoryURL.appendingPathComponent("sessions.index.json").path))
    }

    func testTranscriptStoreReportsFailedRecoveryWhenPartitionedIndexIsCorrupt() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let store = TranscriptStore(storageURL: storageURL)
        try store.add(makeSampleTranscriptSession(index: 1))

        try Data("not-json".utf8).write(
            to: rootDirectoryURL.appendingPathComponent("sessions.index.json"),
            options: [.atomic]
        )
        try Data("not-json".utf8).write(
            to: rootDirectoryURL.appendingPathComponent("sessions.index.backup.json"),
            options: [.atomic]
        )

        let reloadedStore = TranscriptStore(storageURL: storageURL)

        XCTAssertTrue(reloadedStore.sessions.isEmpty)
        XCTAssertEqual(
            reloadedStore.lastLoadRecoveryEvent,
            TranscriptStoreRecoveryEvent(source: .failed, recoveredSessionCount: 0)
        )
    }

    func testTranscriptStoreRecoversFromBackupWhenPrimaryFileIsCorrupt() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let backupURL = storageURL.deletingPathExtension().appendingPathExtension("backup.json")
        let session = makeSampleTranscriptSession(index: 1)

        try Data("not-json".utf8).write(to: storageURL, options: [.atomic])
        try JSONEncoder().encode([session]).write(to: backupURL, options: [.atomic])

        let recoveredStore = TranscriptStore(storageURL: storageURL)

        XCTAssertTrue(recoveredStore.sessions.isEmpty)
        XCTAssertEqual(recoveredStore.libraryEntries.map(\.id), [session.id])
        XCTAssertEqual(recoveredStore.session(with: session.id), session)
        XCTAssertEqual(
            recoveredStore.lastLoadRecoveryEvent,
            TranscriptStoreRecoveryEvent(source: .backup, recoveredSessionCount: 1)
        )
    }

    func testTranscriptStoreStillSurfacesRecoveredSessionsWhenDurableRepairFails() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let backupURL = storageURL.deletingPathExtension().appendingPathExtension("backup.json")
        let session = makeSampleTranscriptSession(index: 1)

        try Data("not-json".utf8).write(to: storageURL, options: [.atomic])
        try JSONEncoder().encode([session]).write(to: backupURL, options: [.atomic])

        // Occupy the partitioned index path with a directory so the durable
        // repair write during recovery fails. Previously this was swallowed with
        // try?; now it is logged, but the recovered session must still be surfaced
        // (not silently lost) for the rest of the run.
        let indexURL = rootDirectoryURL.appendingPathComponent("sessions.index.json")
        try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)

        let store = TranscriptStore(storageURL: storageURL)

        XCTAssertEqual(store.libraryEntries.map(\.id), [session.id])
        XCTAssertEqual(store.session(with: session.id), session)
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertThrowsError(try store.removeSessions(withIDs: [session.id]))
        XCTAssertThrowsError(try store.add(makeSampleTranscriptSession(index: 2)))
        XCTAssertEqual(store.session(with: session.id), session)
        XCTAssertEqual(
            store.lastLoadRecoveryEvent,
            TranscriptStoreRecoveryEvent(source: .backup, recoveredSessionCount: 1)
        )
    }

    func testTranscriptStoreReportsFailedRecoveryWhenPrimaryAndBackupAreCorrupt() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let backupURL = storageURL.deletingPathExtension().appendingPathExtension("backup.json")
        try Data("not-json".utf8).write(to: storageURL, options: [.atomic])
        try Data("not-json".utf8).write(to: backupURL, options: [.atomic])

        let store = TranscriptStore(storageURL: storageURL)

        XCTAssertTrue(store.sessions.isEmpty)
        XCTAssertEqual(
            store.lastLoadRecoveryEvent,
            TranscriptStoreRecoveryEvent(source: .failed, recoveredSessionCount: 0)
        )
    }

    func testTranscriptStoreUpdatesLookupAndLibraryEntriesTogether() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let store = TranscriptStore(storageURL: storageURL)
        var session = makeSampleTranscriptSession(index: 1)

        try store.add(session)

        XCTAssertEqual(store.session(with: session.id), session)
        XCTAssertEqual(store.libraryEntries.first?.id, session.id)
        XCTAssertEqual(store.libraryEntries.first?.title, session.title)

        session.issueExtraction = IssueExtractionResult(summary: "Updated summary", issues: [])
        try store.add(session)

        XCTAssertEqual(store.session(with: session.id)?.summaryText, "Updated summary")
        XCTAssertEqual(store.libraryEntries.first?.summaryText, "Updated summary")
    }

    func testTranscriptStorePersistsPendingTranscriptionMetadataAcrossReloads() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let store = TranscriptStore(storageURL: storageURL)
        let session = TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            transcript: "",
            duration: 12,
            model: "gpt-4o-transcribe",
            languageHint: nil,
            prompt: nil,
            pendingTranscription: PendingTranscription(
                audioFileName: "recording.m4a",
                failureReason: .missingAPIKey,
                preservedAt: Date(timeIntervalSince1970: 1_700_000_100)
            ),
            artifactsDirectoryPath: "/tmp/bugnarrator/session-1"
        )

        try store.add(session)

        let reloadedStore = TranscriptStore(storageURL: storageURL)
        let reloadedSession = try XCTUnwrap(reloadedStore.session(with: session.id))

        XCTAssertEqual(reloadedSession.pendingTranscription?.audioFileName, "recording.m4a")
        XCTAssertEqual(reloadedStore.libraryEntries.first?.isPendingTranscription, true)
    }

    func testTranscriptStoreTracksPendingTranscriptionSessionsForRecoverySurfacing() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let store = TranscriptStore(storageURL: storageURL)
        let completedSession = makeSampleTranscriptSession(index: 1)
        let pendingSession = TranscriptSession(
            createdAt: Date(timeIntervalSince1970: 1_700_000_500),
            transcript: "",
            duration: 18,
            model: "gpt-4o-transcribe",
            languageHint: nil,
            prompt: nil,
            pendingTranscription: PendingTranscription(
                audioFileName: "recording.m4a",
                failureReason: .missingAPIKey,
                preservedAt: Date(timeIntervalSince1970: 1_700_000_600)
            ),
            artifactsDirectoryPath: "/tmp/bugnarrator/session-pending"
        )

        try store.add(completedSession)
        try store.add(pendingSession)

        XCTAssertEqual(store.pendingTranscriptionSessionCount, 1)
        XCTAssertEqual(store.latestPendingTranscriptionSession?.id, pendingSession.id)
    }

    private func makeTempDirectory() -> URL {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-TranscriptStoreTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        return directoryURL
    }

    /// #957 put the full transcript into the library index so mid-session words
    /// are searchable. That is only acceptable because the index is protected
    /// at rest — a plaintext index would have traded a search bug for a much
    /// larger disclosure than the 160-character preview it used to leak.
    func testSessionIndexIsProtectedAtRestAndStillLoads() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let protector = KeychainSessionDataProtector(keychainService: MockKeychainService())
        let store = TranscriptStore(storageURL: storageURL, sessionDataProtector: protector)

        let secret = "the checkout button renders offscreen"
        try store.add(
            TranscriptSession(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: 1_000),
                transcript: String(repeating: "narrating steadily. ", count: 20) + secret,
                duration: 60,
                model: "whisper-1",
                languageHint: nil,
                prompt: nil
            )
        )

        let indexURL = rootDirectoryURL.appendingPathComponent("sessions.index.json")
        let indexData = try Data(contentsOf: indexURL)
        XCTAssertNil(
            indexData.range(of: Data(secret.utf8)),
            "The search index must not carry transcript text in the clear."
        )

        let reloaded = TranscriptStore(storageURL: storageURL, sessionDataProtector: protector)
        XCTAssertEqual(reloaded.libraryEntries.count, 1, "A protected index must still load.")
        XCTAssertTrue(
            reloaded.libraryEntries[0].searchIndexText.contains("offscreen"),
            "And it must still carry the full-transcript search text."
        )
    }


    /// A save that stops between the session file and the index must not cost the
    /// unfinished recording its folder when another session is saved or deleted.
    func testAnInterruptedSaveKeepsTheFolderOfItsUnfinishedRecording() throws {
        for crashed in [true, false] {
            let root = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: root) }
            let artifacts = SessionArtifactsService(rootDirectoryURL: root.appendingPathComponent("SessionAssets"))
            func makeStore() -> TranscriptStore {
                TranscriptStore(
                    storageURL: root.appendingPathComponent("sessions.json"),
                    artifactsRemover: { artifacts.removeArtifactsDirectory(at: $0) }
                )
            }
            func makeSession(_ id: UUID = UUID(), folder: URL? = nil) -> TranscriptSession {
                TranscriptSession(
                    id: id, createdAt: Date(), transcript: "t", duration: 1, model: "whisper-1",
                    languageHint: nil, prompt: nil, artifactsDirectoryPath: folder?.path
                )
            }
            var store = makeStore()
            let other = makeSession()
            try store.add(other)
            let id = UUID()
            let folder = try artifacts.createArtifactsDirectory(for: id)
            try artifacts.saveDraft(RecordingSessionDraft(sessionID: id, artifactsDirectoryURL: folder))
            let session = makeSession(id, folder: folder)
            let bodyURL = root.appendingPathComponent("Sessions/\(id.uuidString).json")
            let indexURL = root.appendingPathComponent("sessions.index.json")
            let index = try Data(contentsOf: indexURL)

            if crashed {
                // The session file is written, and the index is still the old one.
                try store.add(session)
                try index.write(to: indexURL)
                store = makeStore()
                XCTAssertTrue(FileManager.default.fileExists(atPath: bodyURL.path))
            } else {
                try FileManager.default.removeItem(at: indexURL)
                try FileManager.default.createDirectory(at: indexURL, withIntermediateDirectories: true)
                XCTAssertThrowsError(try store.add(session))
                XCTAssertFalse(FileManager.default.fileExists(atPath: bodyURL.path))
                try FileManager.default.removeItem(at: indexURL)
            }
            try store.add(makeSession())
            _ = try store.removeSessions(withIDs: [other.id])

            XCTAssertEqual(artifacts.loadDrafts().map(\.sessionID), [id])

            // Retrying it completes the save.
            try store.add(session)
            XCTAssertEqual(store.session(with: id)?.transcript, "t")
        }
    }

    /// #960: the 500-session retention cap dropped the oldest session's JSON but
    /// left its artifacts directory — screenshots and preserved audio — on disk
    /// with nothing referencing it, and told the user nothing.
    ///
    /// This drives the real eviction path (adding past the cap), not explicit
    /// deletion. Explicit deletion removes the session file before the orphan
    /// sweep runs, and already cleans artifacts via SessionLibraryController.
    func testRetentionEvictionRemovesArtifactsAndSurfacesTheCap() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let artifactsRootURL = rootDirectoryURL.appendingPathComponent("SessionAssets", isDirectory: true)
        let artifactsService = SessionArtifactsService(rootDirectoryURL: artifactsRootURL)

        let store = TranscriptStore(
            storageURL: storageURL,
            artifactsRemover: { artifactsService.removeArtifactsDirectory(at: $0) }
        )

        // The oldest session owns an artifacts directory; it is the one the cap
        // will drop once we exceed 500.
        let evictedID = UUID()
        let evictedArtifactsURL = artifactsRootURL.appendingPathComponent(evictedID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: evictedArtifactsURL, withIntermediateDirectories: true)
        try Data("screenshot".utf8).write(to: evictedArtifactsURL.appendingPathComponent("shot.png"))

        try store.add(
            TranscriptSession(
                id: evictedID,
                createdAt: Date(timeIntervalSince1970: 1),
                transcript: "oldest",
                duration: 1,
                model: "whisper-1",
                languageHint: nil,
                prompt: nil,
                artifactsDirectoryPath: evictedArtifactsURL.path
            )
        )

        for index in 1...500 {
            try store.add(
                TranscriptSession(
                    id: UUID(),
                    createdAt: Date(timeIntervalSince1970: TimeInterval(1_000 + index)),
                    transcript: "s\(index)",
                    duration: 1,
                    model: "whisper-1",
                    languageHint: nil,
                    prompt: nil
                )
            )
        }

        XCTAssertEqual(store.sessionCount, 500, "Precondition: the cap held.")
        XCTAssertNil(
            store.libraryEntries.first(where: { $0.id == evictedID }),
            "Precondition: the oldest session was the one evicted."
        )

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: evictedArtifactsURL.path),
            "Eviction must take the dropped session's screenshots and audio with it."
        )
        XCTAssertEqual(
            store.lastLoadRecoveryEvent?.source,
            .retentionEviction,
            "The cap must be visible to the user, not silent data loss."
        )
    }


    func testAnIndexThatNamesTheSameSessionTwiceKeepsTheNewestRecord() async throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = root.appendingPathComponent("sessions.json")
        let duplicatedID = UUID()
        let older = TranscriptSession(
            id: duplicatedID,
            createdAt: Date(timeIntervalSince1970: 1_000),
            transcript: "Older transcript.",
            duration: 1,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil
        )
        let newer = TranscriptSession(
            id: duplicatedID,
            createdAt: Date(timeIntervalSince1970: 2_000),
            transcript: "Newer transcript.",
            duration: 2,
            model: "whisper-1",
            languageHint: nil,
            prompt: nil
        )
        let other = makeSampleTranscriptSession(index: 3)

        let sessionsDirectory = root.appendingPathComponent("Sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDirectory, withIntermediateDirectories: true)
        let duplicatedBodyURL = sessionsDirectory.appendingPathComponent("\(duplicatedID.uuidString).json")
        let otherBodyURL = sessionsDirectory.appendingPathComponent("\(other.id.uuidString).json")
        try JSONEncoder().encode(newer).write(to: duplicatedBodyURL)
        try JSONEncoder().encode(other).write(to: otherBodyURL)

        let index = SessionIndexFixture(
            version: 2,
            entries: [
                SessionLibraryEntry(session: older),
                SessionLibraryEntry(session: newer),
                SessionLibraryEntry(session: other)
            ],
            sessionIDs: [duplicatedID, duplicatedID, other.id])
        try JSONEncoder().encode(index).write(to: root.appendingPathComponent("sessions.index.json"))

        let store = TranscriptStore(
            storageURL: storage,
            sessionDataProtector: PlaintextSessionDataProtector())

        // The repeated id is kept once, as the newest record of it.
        XCTAssertEqual(store.libraryEntries.count, 2)
        XCTAssertEqual(store.libraryEntries.first { $0.id == duplicatedID }?.createdAt, newer.createdAt)
        XCTAssertEqual(store.session(with: duplicatedID)?.transcript, "Newer transcript.")

        // No session file is lost.
        XCTAssertTrue(FileManager.default.fileExists(atPath: duplicatedBodyURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: otherBodyURL.path))
        XCTAssertNotNil(store.session(with: other.id))

        // The duplicate is logged.
        var logged = false
        for _ in 0..<50 {
            let entries = await BugNarratorDiagnostics.store.recentEntries(limit: 200)
            if entries.contains(where: { $0.event == "session_store_duplicate_session_ids" }) {
                logged = true
                break
            }

            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertTrue(logged)
    }
}

/// A saved session whose index and backup index are missing.
private struct LibraryWithoutIndex {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("NoIndex-\(UUID().uuidString)")
    let session = makeSampleTranscriptSession(index: 1)
    var bodyURL: URL { root.appendingPathComponent("Sessions/\(session.id.uuidString).json") }

    init() throws {
        try open().add(session)
        for name in ["sessions.index.json", "sessions.index.backup.json"] {
            try FileManager.default.removeItem(at: root.appendingPathComponent(name))
        }
    }

    func open(_ protector: any SessionDataProtecting = PlaintextSessionDataProtector()) -> TranscriptStore {
        TranscriptStore(storageURL: root.appendingPathComponent("sessions.json"), sessionDataProtector: protector)
    }

    func write(_ data: Data, _ name: String) throws -> URL {
        let url = root.appendingPathComponent("Sessions").appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    var hasIndex: Bool {
        ["sessions.index.json", "sessions.index.backup.json"].contains {
            FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path)
        }
    }

    func sessionFiles() throws -> [String: Data] {
        let folder = root.appendingPathComponent("Sessions")
        return try FileManager.default.contentsOfDirectory(atPath: folder.path).reduce(into: [:]) {
            $0[$1] = try Data(contentsOf: folder.appendingPathComponent($1))
        }
    }

    func cleanup() { try? FileManager.default.removeItem(at: root) }
}

private struct FailingProtector: SessionDataProtecting {
    let writesEncryptedPayloads = false
    let failsToRead: Bool

    func protect(_ data: Data) throws -> Data { throw KeychainError.interactionRequired }
    func unprotect(_ data: Data) throws -> Data {
        // Older files are plain text, so the others can still be read.
        if failsToRead, data.starts(with: Data("damaged".utf8)) { throw KeychainError.interactionRequired }
        return data
    }
}

private final class UnreadableSessionDirectoryFileManager: FileManager {
    var denyEnumeration = true

    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        if denyEnumeration && URL(fileURLWithPath: path).lastPathComponent == "Sessions" {
            throw CocoaError(.fileReadNoPermission)
        }
        return try super.contentsOfDirectory(atPath: path)
    }
}

/// The on-disk shape of the session index, so a test can write one the app did not.
private struct SessionIndexFixture: Encodable {
    let version: Int
    let entries: [SessionLibraryEntry]
    let sessionIDs: [UUID]
}
