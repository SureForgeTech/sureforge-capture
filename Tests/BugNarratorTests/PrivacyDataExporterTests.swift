import Foundation
import XCTest
@testable import BugNarrator

final class PrivacyDataExporterTests: XCTestCase {
    func testPrivacyDataExporterWritesManifestSessionsSettingsAndDiagnosticsWithoutSecrets() throws {
        let rootDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-PrivacyDataExporterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let exporter = PrivacyDataExporter()
        let session = makeSampleTranscriptSession(index: 1)
        let settingsStore = makeHermeticSettingsStore(suiteNamePrefix: "BugNarrator-PrivacyDataExporterTests")
        settingsStore.githubToken = "github_pat_secret"
        settingsStore.jiraAPIToken = "jira-secret"
        settingsStore.jiraEmail = "person@example.com"
        settingsStore.githubRepositoryOwner = "ABD-Enterprises"
        settingsStore.githubRepositoryName = "bug-narrator"
        settingsStore.githubDefaultLabels = "bug,export"
        settingsStore.jiraBaseURL = "https://example.atlassian.net"
        settingsStore.jiraProjectKey = "UCAP"
        settingsStore.jiraIssueType = "Task"
        settingsStore.refreshSecretsForUserInitiatedAccess()
        let settings = PrivacyDataExportSettingsSnapshot(settingsStore: settingsStore)
        let diagnostics = PrivacyDataExportDiagnosticsSnapshot(
            appName: "BugNarrator",
            versionDescription: "1.0.33 (34)",
            macOSVersion: "macOS Test",
            architecture: "arm64",
            activeTranscriptionModel: "whisper-1",
            issueExtractionModel: "gpt-4.1-mini",
            logLevel: "info",
            debugModeEnabled: false,
            recentTelemetryEvents: [
                OperationalTelemetryEvent(name: "recording_started", metadata: ["has_openai_key": "yes"])
            ],
            recentDiagnosticsLog: "2026-05-11T00:00:00Z [INFO] [settings] privacy_data_exported",
            exportHistory: []
        )

        let exportURL = try exporter.writeBundle(
            sessions: [session],
            settings: settings,
            diagnostics: diagnostics,
            to: rootDirectoryURL
        )
        let manifestData = try Data(contentsOf: exportURL.appendingPathComponent("manifest.json"))
        let manifest = try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
        let sessionsData = try Data(contentsOf: exportURL.appendingPathComponent("sessions.json"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let sessions = try decoder.decode([TranscriptSession].self, from: sessionsData)
        let settingsData = try Data(contentsOf: exportURL.appendingPathComponent("settings.json"))
        let writtenSettings = try decoder.decode(PrivacyDataExportSettingsSnapshot.self, from: settingsData)
        let diagnosticsData = try Data(contentsOf: exportURL.appendingPathComponent("diagnostics.json"))
        let writtenDiagnostics = try decoder.decode(PrivacyDataExportDiagnosticsSnapshot.self, from: diagnosticsData)

        XCTAssertEqual(manifest?["includesSecrets"] as? Bool, false)
        XCTAssertEqual(manifest?["sessionCount"] as? Int, 1)
        XCTAssertEqual(sessions, [session])
        XCTAssertEqual(writtenSettings.gitHubRepositoryOwner, "ABD-Enterprises")
        XCTAssertEqual(writtenSettings.jiraProjectKey, "UCAP")
        XCTAssertEqual(writtenDiagnostics.recentTelemetryEvents.count, 1)
        let combinedText = String(data: manifestData + sessionsData + settingsData + diagnosticsData, encoding: .utf8) ?? ""
        XCTAssertFalse(combinedText.contains("github_pat_secret"))
        XCTAssertFalse(combinedText.contains("jira-secret"))
        XCTAssertFalse(combinedText.contains("apiKey"))
    }

    func testStreamedSessionsJSONIsByteIdenticalToArrayEncoding() throws {
        // The streaming writer must produce exactly the same bytes as encoding the
        // whole array at once, for empty / single / multi-session libraries.
        for sessionCount in [0, 1, 3] {
            let sessions = (0..<sessionCount).map { makeSampleTranscriptSession(index: $0 + 1) }

            let rootDirectoryURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("BugNarrator-PrivacyStreamTests-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

            let exportURL = try PrivacyDataExporter().writeBundle(
                sessions: PrivacyDataSessionStream(
                    count: sessions.count,
                    forEach: { body in try sessions.forEach(body) }
                ),
                settings: makeFixtureSettings(),
                diagnostics: makeFixtureDiagnostics(),
                to: rootDirectoryURL
            )
            let streamedData = try Data(contentsOf: exportURL.appendingPathComponent("sessions.json"))

            let referenceEncoder = JSONEncoder()
            referenceEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            referenceEncoder.dateEncodingStrategy = .iso8601
            let referenceData = try referenceEncoder.encode(sessions)

            XCTAssertEqual(
                streamedData,
                referenceData,
                "Streamed sessions.json for \(sessionCount) session(s) must be byte-identical to the array encoding."
            )
        }
    }

    func testWriteBundlePullsSessionsLazilyOneAtATime() throws {
        // The exporter must request sessions through the stream (not a prebuilt
        // array), and the round-trip must decode back to the same sessions.
        let sessions = (0..<4).map { makeSampleTranscriptSession(index: $0 + 1) }
        var maxConcurrentlyHeld = 0
        var liveCount = 0

        let rootDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-PrivacyLazyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let stream = PrivacyDataSessionStream(count: sessions.count) { body in
            for session in sessions {
                liveCount += 1
                maxConcurrentlyHeld = max(maxConcurrentlyHeld, liveCount)
                try body(session)
                // The exporter encodes + writes the element before pulling the
                // next, so each yielded session is released before the next is
                // requested.
                liveCount -= 1
            }
        }

        let exportURL = try PrivacyDataExporter().writeBundle(
            sessions: stream,
            settings: makeFixtureSettings(),
            diagnostics: makeFixtureDiagnostics(),
            to: rootDirectoryURL
        )

        XCTAssertEqual(maxConcurrentlyHeld, 1, "The exporter must consume one session at a time, not buffer the library.")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let written = try decoder.decode(
            [TranscriptSession].self,
            from: Data(contentsOf: exportURL.appendingPathComponent("sessions.json"))
        )
        XCTAssertEqual(written, sessions)
    }

    func testManifestSessionCountMatchesSessionsActuallyWrittenWhenStreamSkipsBodies() throws {
        // A library entry whose body cannot be decoded is skipped by the stream,
        // so `count` (library entries) overstates what lands in sessions.json. The
        // manifest must report the number actually written, keeping it consistent
        // with sessions.json — as it was before streaming.
        let writable = [makeSampleTranscriptSession(index: 1), makeSampleTranscriptSession(index: 2)]
        let stream = PrivacyDataSessionStream(count: 3) { body in
            for session in writable {
                try body(session)
            }
            // The 3rd entry is "corrupt" and never yielded.
        }

        let rootDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-PrivacyManifestTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let exportURL = try PrivacyDataExporter().writeBundle(
            sessions: stream,
            settings: makeFixtureSettings(),
            diagnostics: makeFixtureDiagnostics(),
            to: rootDirectoryURL
        )

        let manifest = try JSONSerialization.jsonObject(
            with: Data(contentsOf: exportURL.appendingPathComponent("manifest.json"))
        ) as? [String: Any]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let writtenSessions = try decoder.decode(
            [TranscriptSession].self,
            from: Data(contentsOf: exportURL.appendingPathComponent("sessions.json"))
        )

        XCTAssertEqual(writtenSessions, writable)
        XCTAssertEqual(manifest?["sessionCount"] as? Int, writable.count)
    }

    private func makeFixtureSettings() -> PrivacyDataExportSettingsSnapshot {
        let settingsStore = makeHermeticSettingsStore(suiteNamePrefix: "BugNarrator-PrivacyFixture")
        return PrivacyDataExportSettingsSnapshot(settingsStore: settingsStore)
    }

    private func makeFixtureDiagnostics() -> PrivacyDataExportDiagnosticsSnapshot {
        PrivacyDataExportDiagnosticsSnapshot(
            appName: "BugNarrator",
            versionDescription: "1.0.0 (1)",
            macOSVersion: "macOS Test",
            architecture: "arm64",
            activeTranscriptionModel: "whisper-1",
            issueExtractionModel: "gpt-4.1-mini",
            logLevel: "info",
            debugModeEnabled: false,
            recentTelemetryEvents: [],
            recentDiagnosticsLog: "",
            exportHistory: []
        )
    }

    func testLocalPrivacyDataManagerClearsDiagnosticsTelemetryAndSupportFiles() async throws {
        let rootDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-LocalPrivacyDataManagerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        let telemetryURL = rootDirectoryURL.appendingPathComponent("operational-telemetry.jsonl")
        let diagnosticsURL = rootDirectoryURL.appendingPathComponent("recent-log.json")
        let recoveredRecordingsURL = rootDirectoryURL.appendingPathComponent("RecoveredRecordings", isDirectory: true)
        let exportReceiptsURL = rootDirectoryURL.appendingPathComponent("export-receipts.json")

        try FileManager.default.createDirectory(at: recoveredRecordingsURL, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: recoveredRecordingsURL.appendingPathComponent("recovered.m4a"))
        try Data("receipts".utf8).write(to: exportReceiptsURL)

        let telemetryRecorder = OperationalTelemetryRecorder(storageURL: telemetryURL)
        telemetryRecorder.record("recording_started", metadata: ["has_openai_key": "yes"])

        let diagnosticsStore = DiagnosticsLogStore(storageURL: diagnosticsURL)
        await diagnosticsStore.record(
            DiagnosticsLogEntry(
                level: .info,
                category: .settings,
                event: "privacy_data_exported",
                message: "Exported a privacy bundle.",
                metadata: [:]
            )
        )

        let manager = LocalPrivacyDataManager(
            fileManager: .default,
            appSupportURL: rootDirectoryURL,
            temporaryDirectoryURL: rootDirectoryURL.appendingPathComponent("Temporary", isDirectory: true),
            telemetryRecorder: telemetryRecorder,
            diagnosticsStore: diagnosticsStore
        )

        let undeleted = await manager.clearLocalSupportArtifacts()

        XCTAssertEqual(undeleted, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: telemetryURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: diagnosticsURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: recoveredRecordingsURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: exportReceiptsURL.path))
    }

    func testDeletingLocalDataRemovesUnfinishedRecordingsAndEverythingUnlisted() async throws {
        let fixture = try LocalDataFixture()
        defer { fixture.cleanup() }
        let service = SessionArtifactsService(rootDirectoryURL: fixture.appSupportURL.appendingPathComponent("SessionAssets"))
        let sessionID = UUID()
        let folderURL = try service.createArtifactsDirectory(for: sessionID)
        try service.saveDraft(RecordingSessionDraft(sessionID: sessionID, artifactsDirectoryURL: folderURL))
        try fixture.write("SessionAssets/\(sessionID.uuidString)/capture-1.png")
        try fixture.write("SessionAssets/\(UUID().uuidString)/no-draft.png")
        try fixture.write("RecoveredRecordings/unlisted-mixed-recording-1.m4a")
        try fixture.write("Sessions/unreadable.json")
        try fixture.write("sessions.index.json")
        try fixture.write("LocalTranscription/keep")
        let ours = ["Recovery-\(UUID().uuidString)", "Chunk-\(UUID().uuidString).m4a", "Preflight-\(UUID().uuidString).m4a"]
            .map { fixture.temporaryURL.appendingPathComponent("BugNarrator-" + $0) }
        let others = ["BugNarrator-Recovery-notes", "BugNarrator-Recovery-\(UUID().uuidString)-my-notes.txt",
                      "BugNarrator-Recovery-\(UUID().uuidString).txt", "BugNarrator-Server-\(UUID().uuidString)", "other.m4a"]
            .map { fixture.temporaryURL.appendingPathComponent($0) }
        for url in ours + others { try Data("x".utf8).write(to: url) }
        // A link inside our folders goes; what it points to stays.
        try FileManager.default.createSymbolicLink(
            at: folderURL.appendingPathComponent("link"), withDestinationURL: fixture.temporaryURL
        )

        let undeleted = await fixture.manager.clearLocalSupportArtifacts()

        XCTAssertEqual(undeleted, [])
        XCTAssertTrue(service.loadDrafts().isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.appSupportURL.path), ["LocalTranscription"])
        XCTAssertEqual(
            Set(try FileManager.default.contentsOfDirectory(atPath: fixture.temporaryURL.path)),
            Set(others.map(\.lastPathComponent))
        )
    }

    func testDeletingLocalDataNamesWhatIsLeftAndStillDeletesTheRest() async throws {
        let fixture = try LocalDataFixture()
        defer { fixture.cleanup() }
        let lockedURL = try fixture.write("SessionAssets/a/locked.png")
        let otherURL = try fixture.write("SessionAssets/b/other.png")
        let audioURL = try fixture.write("RecoveredRecordings/kept.wav")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: lockedURL.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: lockedURL.path) }

        let undeleted = await fixture.manager.clearLocalSupportArtifacts()

        XCTAssertEqual(undeleted, ["screenshots and unfinished recordings"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: lockedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: otherURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))
    }

    func testDeletingLocalDataNamesALinkAndALockedFileOfOneGroup() async throws {
        let fixture = try LocalDataFixture()
        defer { fixture.cleanup() }
        let lockedURL = try fixture.write("export-receipts.corrupt.json")
        try FileManager.default.createSymbolicLink(
            at: fixture.appSupportURL.appendingPathComponent("export-receipts.json"), withDestinationURL: fixture.temporaryURL
        )
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: lockedURL.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: lockedURL.path) }

        let undeleted = await fixture.manager.clearLocalSupportArtifacts()

        XCTAssertEqual(undeleted, ["export history (kept in another folder that a link points to)", "export history"])
        let message = LocalDataDeletionOutcome(deletedSessionCount: 0, undeletedItems: undeleted).statusMessage
        XCTAssertTrue(message.contains("Delete those files and the link in Finder."), message)
        XCTAssertTrue(message.contains("choose Delete All Local Data again"), message)
    }

    func testDeletingLocalDataReportsARecordingsFolderThatIsALinkEveryTime() async throws {
        let fixture = try LocalDataFixture()
        defer { fixture.cleanup() }
        let sessionURL = try fixture.write("SessionAssets/a.png")
        let audioURL = fixture.temporaryURL.appendingPathComponent("elsewhere.wav")
        try Data("x".utf8).write(to: audioURL)
        try FileManager.default.createSymbolicLink(
            at: fixture.appSupportURL.appendingPathComponent("RecoveredRecordings"), withDestinationURL: fixture.temporaryURL
        )

        for _ in 1...2 {
            let undeleted = await fixture.manager.clearLocalSupportArtifacts()
            XCTAssertEqual(undeleted, ["recorded audio (kept in another folder that a link points to)"])
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: audioURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sessionURL.path))
    }

    @MainActor
    func testDeletingLocalDataLeavesARecordingThatStartsWhileItFinishes() async throws {
        let fixture = try LocalDataFixture()
        defer { fixture.cleanup() }
        try fixture.write("RecoveredRecordings/old.wav")
        // Runs as soon as the deletion gives up the main thread.
        let started = Task { @MainActor in try fixture.write("RecoveredRecordings/new.wav") }

        _ = await fixture.manager.clearLocalSupportArtifacts()

        let newURL = try await started.value
        XCTAssertTrue(FileManager.default.fileExists(atPath: newURL.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: newURL.deletingLastPathComponent().path), ["new.wav"])
    }

    /// #955: the library is AES-GCM encrypted with a Keychain key stored
    /// `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, so a Time Machine
    /// restore, a Migration Assistant move, or a dead logic board leaves the
    /// encrypted store undecryptable. The escape hatch is this export.
    ///
    /// What makes it an escape hatch is that the written bundle is readable
    /// WITHOUT the device key. That property is what this pins — the other
    /// tests here cover shape and streaming, none of them assert the bytes are
    /// actually plaintext on disk.
    func testExportedSessionsAreReadableWithoutTheDeviceKey() throws {
        let rootDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BugNarrator-ExportEscapeHatch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootDirectoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDirectoryURL) }

        // A store whose bodies really are encrypted at rest.
        let storageURL = rootDirectoryURL.appendingPathComponent("sessions.json")
        let protector = KeychainSessionDataProtector(keychainService: MockKeychainService())
        let store = TranscriptStore(storageURL: storageURL, sessionDataProtector: protector)

        let secret = "the checkout button renders offscreen"
        try store.add(
            TranscriptSession(
                id: UUID(),
                createdAt: Date(timeIntervalSince1970: 1_000),
                transcript: secret,
                duration: 12,
                model: "whisper-1",
                languageHint: nil,
                prompt: nil
            )
        )

        let onDisk = try Data(
            contentsOf: rootDirectoryURL
                .appendingPathComponent("Sessions", isDirectory: true)
                .appendingPathComponent(store.libraryEntries[0].id.uuidString)
                .appendingPathExtension("json")
        )
        XCTAssertNil(
            onDisk.range(of: Data(secret.utf8)),
            "Precondition: the stored body is encrypted, which is what makes migration lossy."
        )

        let settingsStore = makeHermeticSettingsStore(suiteNamePrefix: "BugNarrator-ExportEscapeHatch")
        let bundleURL = try PrivacyDataExporter().writeBundle(
            sessions: store.privacyExportSessionStream(),
            settings: PrivacyDataExportSettingsSnapshot(settingsStore: settingsStore),
            diagnostics: makeFixtureDiagnostics(),
            to: rootDirectoryURL
        )

        let exported = try Data(contentsOf: bundleURL.appendingPathComponent("sessions.json"))
        XCTAssertNotNil(
            exported.range(of: Data(secret.utf8)),
            "The export must be readable without the device-only key, or it is not an escape hatch."
        )
    }

    private func makeHermeticSettingsStore(suiteNamePrefix: String) -> SettingsStore {
        let suiteName = "\(suiteNamePrefix)-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        // Capture only the suite NAME here: addTeardownBlock takes a @Sendable
        // closure and UserDefaults is not Sendable, so capturing `defaults`
        // is a data-race error under strict concurrency.
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suiteName) }
        return makeIsolatedSettingsStore(
            defaults: defaults,
            keychainService: MockKeychainService(),
            launchAtLoginService: MockLaunchAtLoginService()
        )
    }

}

/// The app's data folder and a stand-in for the shared temporary folder.
private struct LocalDataFixture: Sendable {
    let rootURL = FileManager.default.temporaryDirectory.appendingPathComponent("LocalData-\(UUID().uuidString)")
    var appSupportURL: URL { rootURL.appendingPathComponent("AppSupport") }
    var temporaryURL: URL { rootURL.appendingPathComponent("Temporary") }
    var manager: LocalPrivacyDataManager {
        LocalPrivacyDataManager(
            appSupportURL: appSupportURL,
            temporaryDirectoryURL: temporaryURL,
            telemetryRecorder: OperationalTelemetryRecorder(storageURL: rootURL.appendingPathComponent("telemetry")),
            diagnosticsStore: DiagnosticsLogStore(storageURL: rootURL.appendingPathComponent("log"))
        )
    }

    init() throws {
        try FileManager.default.createDirectory(at: temporaryURL, withIntermediateDirectories: true)
    }

    @discardableResult
    func write(_ path: String) throws -> URL {
        let url = appSupportURL.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: rootURL)
    }
}
