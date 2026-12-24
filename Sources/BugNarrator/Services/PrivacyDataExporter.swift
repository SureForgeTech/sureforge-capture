import AppKit
import Foundation
struct PrivacyDataExporter {
    private let fileManager: FileManager
    private let bundleWriter: AtomicBundleDirectoryWriter
    private let encoder = JSONEncoder()

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.bundleWriter = AtomicBundleDirectoryWriter(fileManager: fileManager)
    }

    @MainActor
    func export(
        sessions: PrivacyDataSessionStream,
        settings: PrivacyDataExportSettingsSnapshot,
        diagnostics: PrivacyDataExportDiagnosticsSnapshot
    ) throws -> URL? {
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = false
        openPanel.canChooseDirectories = true
        openPanel.canCreateDirectories = true
        openPanel.allowsMultipleSelection = false
        openPanel.prompt = "Export Data"
        openPanel.message = "Choose a folder for your SureForge Capture data export."

        guard openPanel.runModal() == .OK, let destinationRoot = openPanel.url else {
            return nil
        }

        return try writeBundle(
            sessions: sessions,
            settings: settings,
            diagnostics: diagnostics,
            to: destinationRoot
        )
    }

    /// Convenience overload for callers (and tests) that already hold a
    /// materialized session array.
    func writeBundle(
        sessions: [TranscriptSession],
        settings: PrivacyDataExportSettingsSnapshot,
        diagnostics: PrivacyDataExportDiagnosticsSnapshot,
        to destinationRoot: URL
    ) throws -> URL {
        try writeBundle(
            sessions: PrivacyDataSessionStream(sessions: sessions),
            settings: settings,
            diagnostics: diagnostics,
            to: destinationRoot
        )
    }

    func writeBundle(
        sessions: PrivacyDataSessionStream,
        settings: PrivacyDataExportSettingsSnapshot,
        diagnostics: PrivacyDataExportDiagnosticsSnapshot,
        to destinationRoot: URL
    ) throws -> URL {
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        return try bundleWriter.writeBundle(
            in: destinationRoot,
            suggestedName: suggestedBundleName()
        ) { bundleDirectoryURL in
            // Stream sessions first so the manifest's `sessionCount` reflects the
            // number actually written. Sessions whose body can no longer be
            // decoded are skipped, so this can be fewer than the library entry
            // count — matching the pre-streaming behavior, where `allStored-
            // Sessions()` had already filtered out undecodable bodies.
            let writtenSessionCount = try writeSessionsArray(
                sessions,
                to: bundleDirectoryURL.appendingPathComponent("sessions.json")
            )

            let manifest = PrivacyDataExportManifest(
                generatedAt: Date(),
                sessionCount: writtenSessionCount,
                includesSecrets: false,
                exportedFiles: [
                    "manifest.json",
                    "sessions.json",
                    "settings.json",
                    "diagnostics.json"
                ],
                notes: [
                    "This export includes local SureForge Capture session data.",
                    "OpenAI API keys, GitHub tokens, Jira credentials, and Keychain-only secrets are not included.",
                    "Settings metadata and local diagnostics context are included in sanitized form.",
                    "Screenshot files remain referenced by their existing session metadata; files outside this export are not copied."
                ]
            )

            try encoder.encode(manifest).write(
                to: bundleDirectoryURL.appendingPathComponent("manifest.json"),
                options: [.atomic]
            )
            try encoder.encode(settings).write(
                to: bundleDirectoryURL.appendingPathComponent("settings.json"),
                options: [.atomic]
            )
            try encoder.encode(diagnostics).write(
                to: bundleDirectoryURL.appendingPathComponent("diagnostics.json"),
                options: [.atomic]
            )
        }
    }

    /// Streams the session array to `sessions.json` one element at a time so the
    /// whole library is never encoded into a single in-memory buffer. The output
    /// is byte-identical to `encoder.encode([TranscriptSession])` with the same
    /// `[.prettyPrinted, .sortedKeys]` formatting — each element is encoded on its
    /// own, re-indented one level, and joined exactly as the array encoder would.
    /// Returns the number of sessions actually written.
    @discardableResult
    private func writeSessionsArray(_ sessions: PrivacyDataSessionStream, to url: URL) throws -> Int {
        guard fileManager.createFile(atPath: url.path, contents: nil) else {
            throw AppError.storageFailure("Could not create the sessions export file.")
        }
        let handle = try FileHandle(forWritingTo: url)
        var didThrow = false
        defer {
            if didThrow { try? fileManager.removeItem(at: url) }
            try? handle.close()
        }

        do {
            var index = 0
            try sessions.forEach { session in
                let elementData = try encoder.encode(session)
                // First element follows `[\n`; subsequent elements follow `,\n`.
                try handle.write(contentsOf: Data((index == 0 ? "[\n" : ",\n").utf8))
                try handle.write(contentsOf: Self.indentedArrayElement(elementData))
                index += 1
            }
            // Match JSONEncoder's pretty output: an empty array is `[\n\n]`;
            // a non-empty one closes with `\n]`.
            try handle.write(contentsOf: Data((index == 0 ? "[\n\n]" : "\n]").utf8))
            return index
        } catch {
            didThrow = true
            throw error
        }
    }

    /// Re-indents a standalone pretty-printed JSON object by one level (two
    /// spaces) so it matches how the array encoder nests each element. Genuinely
    /// empty lines (which `JSONEncoder` emits inside empty containers) are left
    /// unindented, exactly as the array encoder leaves them.
    private static func indentedArrayElement(_ data: Data) -> Data {
        let text = String(decoding: data, as: UTF8.self)
        let indented = text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? "" : "  " + $0 }
            .joined(separator: "\n")
        return Data(indented.utf8)
    }

    private func suggestedBundleName() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "BugNarrator-Data-Export-\(formatter.string(from: Date()))"
    }
}

extension PrivacyDataExporter: PrivacyDataExporting {}

// Thread-safety invariant: all stored properties are immutable `let`s, so the
// value carries no mutable shared state. The `@unchecked` only suppresses the
// non-Sendable `FileManager`/recorder/store members; each of those is either
// independently thread-safe or confined to the store's own actor/queue, so
// sharing this value across tasks introduces no data race.
struct LocalPrivacyDataManager: @unchecked Sendable {
    private let fileManager: FileManager
    private let appSupportURL: URL
    private let temporaryDirectoryURL: URL
    private let telemetryRecorder: OperationalTelemetryRecorder
    private let diagnosticsStore: DiagnosticsLogStore

    /// No place to delete from has a default: a test that left one out would delete
    /// the real app's files.
    init(
        fileManager: FileManager = .default,
        appSupportURL: URL,
        temporaryDirectoryURL: URL,
        telemetryRecorder: OperationalTelemetryRecorder,
        diagnosticsStore: DiagnosticsLogStore
    ) {
        self.fileManager = fileManager
        self.appSupportURL = appSupportURL
        self.temporaryDirectoryURL = temporaryDirectoryURL
        self.telemetryRecorder = telemetryRecorder
        self.diagnosticsStore = diagnosticsStore
    }

    /// What to delete, under the name shown when it cannot be deleted. Whole folders
    /// go, so files no draft or session lists are included.
    private static let removableItems: [(label: String, names: [String])] = [
        ("saved sessions", [
            "Sessions", "sessions.json", "sessions.backup.json",
            "sessions.index.json", "sessions.index.backup.json", "sessions.migrated"
        ]),
        ("screenshots and unfinished recordings", ["SessionAssets"]),
        ("recorded audio", ["RecoveredRecordings"]),
        ("export history", ["export-receipts.json", "export-receipts.corrupt.json"])
    ]

    /// Returns the names of what could not be deleted. The recordings are removed
    /// before the first suspension: a recording could start during one, and its
    /// files must not be deleted.
    @MainActor
    func clearLocalSupportArtifacts() async -> [String] {
        var undeleted = Self.removableItems.flatMap { item -> [String] in
            let urls = item.names.map { appSupportURL.appendingPathComponent($0) }
            let links = urls.filter(isLink)
            let allRemoved = urls.filter { !links.contains($0) }.map(remove).allSatisfy { $0 }
            // The files are outside the app's folder, so they are not ours to delete.
            // The link stays, or the next deletion would report success.
            // Trying again can help with the other files, so they are named apart.
            return (links.isEmpty ? [] : ["\(item.label) \(LocalDataDeletionOutcome.linkedFolderNote)"])
                + (allRemoved ? [] : [item.label])
        }
        if !temporaryAudioURLs().map(remove).allSatisfy({ $0 }) {
            undeleted.append("temporary audio files")
        }
        do {
            try telemetryRecorder.clear()
        } catch {
            undeleted.append("usage analytics")
        }
        if await !diagnosticsStore.clear() {
            undeleted.append("diagnostics")
        }
        return undeleted
    }

    /// Audio left in the shared temporary folder by a run that ended early. Only
    /// names this app generates match.
    private func temporaryAudioURLs() -> [URL] {
        let names = (try? fileManager.contentsOfDirectory(atPath: temporaryDirectoryURL.path)) ?? []
        return names
            .filter { name in
                [("Recovery", [""]), ("Chunk", ["m4a"]), ("Preflight", ["m4a", "wav"]), ("ActivationProbe", ["m4a", "wav"])]
                    .contains { kind, extensions in
                        let prefix = "BugNarrator-\(kind)-"
                        let file = String(name.dropFirst(prefix.count)) as NSString
                        return name.hasPrefix(prefix) && extensions.contains(file.pathExtension)
                            && UUID(uuidString: file.deletingPathExtension) != nil
                    }
            }
            .map { temporaryDirectoryURL.appendingPathComponent($0) }
    }

    private func isLink(_ url: URL) -> Bool {
        (try? fileManager.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    /// False when something is left. One file that cannot be deleted does not keep
    /// the others. Links are removed, never followed.
    private func remove(_ url: URL) -> Bool {
        guard let type = try? fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType else {
            return !fileManager.fileExists(atPath: url.path)
        }
        if (try? fileManager.removeItem(at: url)) != nil { return true }
        guard type == .typeDirectory,
              let names = try? fileManager.contentsOfDirectory(atPath: url.path) else { return false }
        names.forEach { _ = remove(url.appendingPathComponent($0)) }
        return (try? fileManager.removeItem(at: url)) != nil
    }
}

extension LocalPrivacyDataManager: LocalPrivacyDataManaging {}
