import Foundation
import XCTest
@testable import BugNarrator

/// A folder in place of an audio file, with a part that cannot be read: copying it
/// fails halfway and leaves a partial copy, as a failing disk can.
func makePartlyUnreadableAudio(in directoryURL: URL) throws -> RecordedAudio {
    let url = directoryURL.appendingPathComponent("partial-source.m4a", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    for name in ["1", "2"] { try Data("audio".utf8).write(to: url.appendingPathComponent(name)) }
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.appendingPathComponent("2").path)
    return RecordedAudio(fileURL: url, duration: 1)
}

final class SessionArtifactsServiceTests: XCTestCase {
    func testDeletingADraftRemovesOnlyItsOwnFolderAndNamedAudio() throws {
        let manager = FileManager.default
        let base = makeTempDirectory()
        defer { try? manager.removeItem(at: base) }
        let recordings = base.appendingPathComponent("RecoveredRecordings")
        try manager.createDirectory(at: recordings, withIntermediateDirectories: true)
        for name in ["mic.wav", "system.wav", "other.wav"] {
            // Not real audio: a file that cannot be read must be deletable too.
            try Data("unreadable".utf8).write(to: recordings.appendingPathComponent(name))
        }
        try Data("x".utf8).write(to: base.appendingPathComponent("outside.wav"))
        let service = SessionArtifactsService(rootDirectoryURL: base.appendingPathComponent("SessionAssets"))
        let other = RecordingSessionDraft(sessionID: UUID(), artifactsDirectoryURL: try service.createArtifactsDirectory(for: UUID()))
        let sessionID = UUID()
        let folder = try service.createArtifactsDirectory(for: sessionID)
        // The stored folder and names are data and must not lead anywhere else.
        let draft = RecordingSessionDraft(
            sessionID: sessionID,
            artifactsDirectoryURL: other.artifactsDirectoryURL,
            audioFileNames: ["mic.wav", "system.wav", "../outside.wav"]
        )

        try service.deleteDraft(draft)

        XCTAssertFalse(manager.fileExists(atPath: folder.path))
        XCTAssertTrue(manager.fileExists(atPath: other.artifactsDirectoryURL.path))
        XCTAssertEqual(try manager.contentsOfDirectory(atPath: recordings.path), ["other.wav"])
        XCTAssertTrue(manager.fileExists(atPath: base.appendingPathComponent("outside.wav").path))
    }

    func testRemoveArtifactsDirectoryOnlyDeletesManagedDirectories() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let managedRootURL = rootDirectoryURL.appendingPathComponent("SessionAssets", isDirectory: true)
        let externalDirectoryURL = rootDirectoryURL.appendingPathComponent("External", isDirectory: true)
        let managedDirectoryURL = managedRootURL.appendingPathComponent("session", isDirectory: true)

        try FileManager.default.createDirectory(at: managedDirectoryURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDirectoryURL, withIntermediateDirectories: true)

        let service = SessionArtifactsService(rootDirectoryURL: managedRootURL)
        service.removeArtifactsDirectory(at: managedDirectoryURL)
        service.removeArtifactsDirectory(at: externalDirectoryURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: managedDirectoryURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: externalDirectoryURL.path))
    }

    func testAFailedCopyLeavesNoPartialFile() throws {
        let base = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let service = SessionArtifactsService(rootDirectoryURL: base.appendingPathComponent("SessionAssets"))
        let folder = try service.createArtifactsDirectory(for: UUID())
        let source = try makePartlyUnreadableAudio(in: base)

        XCTAssertThrowsError(try service.preserveRecordedAudio(source, in: folder))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
    }

    func testRemovalRefusesAnOutsideDirectoryReachedThroughAnIntermediateLink() throws {
        let manager = FileManager.default
        let base = makeTempDirectory()
        defer { try? manager.removeItem(at: base) }
        let root = base.appendingPathComponent("SessionAssets")
        let outside = base.appendingPathComponent("outside")
        let victim = outside.appendingPathComponent("synthetic-session")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        try manager.createDirectory(at: victim, withIntermediateDirectories: true)
        let sentinel = victim.appendingPathComponent("keep.txt")
        try Data("synthetic private fixture".utf8).write(to: sentinel)
        try manager.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: outside)
        let service = SessionArtifactsService(rootDirectoryURL: root)

        XCTAssertEqual(service.removeArtifactsDirectory(at: root.appendingPathComponent("alias/synthetic-session")),
                       .rejectedUnmanagedDirectory)
        XCTAssertEqual(try Data(contentsOf: sentinel), Data("synthetic private fixture".utf8))
    }

    func testRemovalRefusesALinkBackToTheStorageRoot() throws {
        let manager = FileManager.default
        let base = makeTempDirectory()
        defer { try? manager.removeItem(at: base) }
        let root = base.appendingPathComponent("SessionAssets")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let sentinel = root.appendingPathComponent("keep.txt")
        try Data("synthetic root fixture".utf8).write(to: sentinel)
        try manager.createSymbolicLink(at: root.appendingPathComponent("root-alias"), withDestinationURL: root)
        let service = SessionArtifactsService(rootDirectoryURL: root)

        XCTAssertEqual(service.removeArtifactsDirectory(at: root.appendingPathComponent("root-alias")),
                       .rejectedUnmanagedDirectory)
        XCTAssertTrue(manager.fileExists(atPath: sentinel.path))
    }

    func testRemovalStillRefusesAnOutsideLinkPointingIntoManagedStorage() throws {
        let manager = FileManager.default
        let base = makeTempDirectory()
        defer { try? manager.removeItem(at: base) }
        let root = base.appendingPathComponent("SessionAssets")
        let managed = root.appendingPathComponent("session")
        try manager.createDirectory(at: managed, withIntermediateDirectories: true)
        let outsideLink = base.appendingPathComponent("outside-alias")
        try manager.createSymbolicLink(at: outsideLink, withDestinationURL: managed)
        let service = SessionArtifactsService(rootDirectoryURL: root)

        XCTAssertEqual(service.removeArtifactsDirectory(at: outsideLink), .rejectedUnmanagedDirectory)
        XCTAssertTrue(manager.fileExists(atPath: outsideLink.path))
        XCTAssertTrue(manager.fileExists(atPath: managed.path))
    }

    func testPreserveRecordedAudioCopiesIntoDirectoryAndLeavesSource() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let managedRootURL = rootDirectoryURL.appendingPathComponent("SessionAssets", isDirectory: true)
        let sessionDirectoryURL = managedRootURL.appendingPathComponent("session", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDirectoryURL, withIntermediateDirectories: true)

        let sourceURL = rootDirectoryURL.appendingPathComponent("temp-recording.m4a")
        try Data("audio-bytes".utf8).write(to: sourceURL)
        let recordedAudio = RecordedAudio(fileURL: sourceURL, duration: 12)

        let service = SessionArtifactsService(rootDirectoryURL: managedRootURL)
        let preservedURL = try service.preserveRecordedAudio(recordedAudio, in: sessionDirectoryURL)

        XCTAssertEqual(preservedURL.deletingLastPathComponent().standardizedFileURL, sessionDirectoryURL.standardizedFileURL)
        XCTAssertEqual(preservedURL.pathExtension, "m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: preservedURL.path))
        // Source is left untouched — the caller decides when to remove the temp.
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path))
        XCTAssertEqual(try Data(contentsOf: preservedURL), Data("audio-bytes".utf8))
    }

    func testPreserveRecordedAudioRejectsEmptySource() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let managedRootURL = rootDirectoryURL.appendingPathComponent("SessionAssets", isDirectory: true)
        let sessionDirectoryURL = managedRootURL.appendingPathComponent("session", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDirectoryURL, withIntermediateDirectories: true)

        let sourceURL = rootDirectoryURL.appendingPathComponent("empty.m4a")
        try Data().write(to: sourceURL)
        let recordedAudio = RecordedAudio(fileURL: sourceURL, duration: 0)

        let service = SessionArtifactsService(rootDirectoryURL: managedRootURL)
        XCTAssertThrowsError(try service.preserveRecordedAudio(recordedAudio, in: sessionDirectoryURL))
    }

    func testMakeScreenshotURLSanitizesPrefix() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let managedRootURL = rootDirectoryURL.appendingPathComponent("SessionAssets", isDirectory: true)
        let sessionDirectoryURL = managedRootURL.appendingPathComponent("session", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionDirectoryURL, withIntermediateDirectories: true)

        let service = SessionArtifactsService(rootDirectoryURL: managedRootURL)
        let screenshotURL = service.makeScreenshotURL(
            in: sessionDirectoryURL,
            prefix: " Marker / Capture ? ",
            index: 3,
            elapsedTime: 14
        )

        XCTAssertEqual(screenshotURL.lastPathComponent, "marker-capture-3-00-14.png")
    }

    func testDraftIsPersistedInsideItsArtifactsDirectoryAndRemovedOnRequest() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = SessionArtifactsService(rootDirectoryURL: root)
        let sessionID = UUID()
        let directoryURL = try service.createArtifactsDirectory(for: sessionID)
        let marker = SessionMarker(
            id: UUID(),
            index: 1,
            elapsedTime: 3,
            createdAt: Date(timeIntervalSince1970: 10),
            title: "t",
            note: "n",
            screenshotID: nil
        )
        let draft = RecordingSessionDraft(
            sessionID: sessionID,
            artifactsDirectoryURL: directoryURL,
            markers: [marker]
        )

        try service.saveDraft(draft)

        XCTAssertTrue(FileManager.default.fileExists(
            atPath: directoryURL.appendingPathComponent(SessionArtifactsService.draftFileName).path
        ))
        XCTAssertEqual(service.loadDrafts(), [draft])

        service.removeDraft(for: sessionID)

        XCTAssertEqual(service.loadDrafts(), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: directoryURL.path),
                      "Removing the draft must keep the session's screenshots and audio")
    }

    func testRecordedAudioURLFindsOnlyTheRecordingFile() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = SessionArtifactsService(rootDirectoryURL: root)
        let directoryURL = try service.createArtifactsDirectory(for: UUID())
        XCTAssertNil(service.recordedAudioURL(in: directoryURL))

        try Data("synthetic audio".utf8).write(to: directoryURL.appendingPathComponent("capture-1-00-03.png"))
        try Data("synthetic audio".utf8).write(to: directoryURL.appendingPathComponent("recording.m4a"))

        XCTAssertEqual(service.recordedAudioURL(in: directoryURL)?.lastPathComponent, "recording.m4a")
    }

    private func makeTempDirectory() -> URL {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-SessionArtifactsTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        return directoryURL
    }

    // MARK: - Honest deletion reporting (#960)

    /// The service used to swallow the error with `try?` and log
    /// "Removed an app-managed artifacts directory" regardless, so a
    /// failed deletion produced a success log while the spec promises deletion
    /// removes managed screenshots.
    func testFailedRemovalIsReportedRatherThanLoggedAsSuccess() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: rootDirectoryURL.path)
            try? FileManager.default.removeItem(at: rootDirectoryURL)
        }

        let managedRootURL = rootDirectoryURL.appendingPathComponent("SessionAssets", isDirectory: true)
        let managedDirectoryURL = managedRootURL.appendingPathComponent("session", isDirectory: true)
        try FileManager.default.createDirectory(at: managedDirectoryURL, withIntermediateDirectories: true)

        // Make the parent immutable so the child cannot be unlinked.
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: managedRootURL.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: managedRootURL.path) }

        let service = SessionArtifactsService(rootDirectoryURL: managedRootURL)
        let outcome = service.removeArtifactsDirectory(at: managedDirectoryURL)

        guard case .failed = outcome else {
            return XCTFail("Expected a failure outcome, got \(outcome). The directory is still on disk.")
        }
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: managedDirectoryURL.path),
            "Precondition: the removal really did fail."
        )
    }

    func testRemovalOutcomesDistinguishManagedMissingAndRejected() throws {
        let rootDirectoryURL = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let managedRootURL = rootDirectoryURL.appendingPathComponent("SessionAssets", isDirectory: true)
        let managedDirectoryURL = managedRootURL.appendingPathComponent("session", isDirectory: true)
        let externalDirectoryURL = rootDirectoryURL.appendingPathComponent("External", isDirectory: true)
        try FileManager.default.createDirectory(at: managedDirectoryURL, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: externalDirectoryURL, withIntermediateDirectories: true)

        let service = SessionArtifactsService(rootDirectoryURL: managedRootURL)

        XCTAssertEqual(service.removeArtifactsDirectory(at: managedDirectoryURL), .removed)
        XCTAssertEqual(service.removeArtifactsDirectory(at: managedDirectoryURL), .nothingToRemove)
        XCTAssertEqual(
            service.removeArtifactsDirectory(at: externalDirectoryURL),
            .rejectedUnmanagedDirectory
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: externalDirectoryURL.path))
    }

    func testLoadDraftsIgnoresACorruptDraftFile() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = SessionArtifactsService(rootDirectoryURL: root)
        let directoryURL = try service.createArtifactsDirectory(for: UUID())
        try Data("not a draft".utf8).write(
            to: directoryURL.appendingPathComponent(SessionArtifactsService.draftFileName)
        )

        XCTAssertEqual(service.loadDrafts(), [])
    }

    func testRecordedAudioURLIgnoresADirectoryNamedLikeARecording() throws {
        let root = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = SessionArtifactsService(rootDirectoryURL: root)
        let directoryURL = try service.createArtifactsDirectory(for: UUID())
        try FileManager.default.createDirectory(
            at: directoryURL.appendingPathComponent("recording.folder"),
            withIntermediateDirectories: true
        )

        XCTAssertNil(service.recordedAudioURL(in: directoryURL))
    }
}
