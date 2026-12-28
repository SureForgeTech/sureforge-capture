import Foundation

actor ExportReceiptStore: ExportReceiptStoring {
    static let defaultStorageURL = AppSupportLocation.appDirectory()
        .appendingPathComponent("export-receipts.json", isDirectory: false)

    private let fileManager: FileManager
    private let storageURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let logger = DiagnosticsLogger(category: .export)
    private var cache: [String: ExportReceipt]?

    init(
        fileManager: FileManager = .default,
        storageURL: URL = ExportReceiptStore.defaultStorageURL
    ) {
        self.fileManager = fileManager
        self.storageURL = storageURL
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    func receipt(for fingerprint: String) async throws -> ExportReceipt? {
        try await loadCacheIfNeeded()[fingerprint]
    }

    func allReceipts() async throws -> [ExportReceipt] {
        try await loadCacheIfNeeded()
            .values
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func markPending(
        fingerprint: String,
        sourceIssueID: UUID,
        destination: ExportDestination,
        targetIdentity: String,
        targetName: String? = nil,
        server: String? = nil
    ) async throws {
        var receipts = try await loadCacheIfNeeded()
        receipts[fingerprint] = ExportReceipt(
            fingerprint: fingerprint,
            sourceIssueID: sourceIssueID,
            destination: destination,
            targetIdentity: targetIdentity,
            state: .pending,
            remoteIdentifier: nil,
            remoteURL: nil,
            updatedAt: Date(),
            targetName: targetName,
            server: server
        )
        try await persist(receipts)
    }

    func markSucceeded(
        fingerprint: String,
        sourceIssueID: UUID,
        destination: ExportDestination,
        targetIdentity: String,
        remoteIdentifier: String,
        remoteURL: URL?
    ) async throws {
        var receipts = try await loadCacheIfNeeded()
        receipts[fingerprint] = ExportReceipt(
            fingerprint: fingerprint,
            sourceIssueID: sourceIssueID,
            destination: destination,
            targetIdentity: targetIdentity,
            state: .succeeded,
            remoteIdentifier: remoteIdentifier,
            remoteURL: remoteURL,
            updatedAt: Date(),
            targetName: receipts[fingerprint]?.targetName
        )
        // The issue exists now, so it is remembered in this run even when the save fails.
        cache = receipts
        try await persist(receipts)
    }

    func markRefused(for fingerprint: String) async throws {
        var receipts = try await loadCacheIfNeeded()
        guard receipts[fingerprint]?.state == .pending else {
            return
        }
        receipts[fingerprint]?.wasRefused = true
        try await persist(receipts)
    }

    func markDuplicate(for fingerprint: String, of match: ExportResult) async throws {
        var receipts = try await loadCacheIfNeeded()
        guard receipts[fingerprint]?.state == .pending else {
            return
        }
        receipts[fingerprint]?.matchedIdentifier = match.remoteIdentifier
        receipts[fingerprint]?.matchedURL = match.remoteURL
        try await persist(receipts)
    }

    private func loadCacheIfNeeded() async throws -> [String: ExportReceipt] {
        // Checked before the cache: when the user deletes the local data, the history in memory
        // has to go too, or the next export would write it back.
        guard fileManager.fileExists(atPath: storageURL.path) else {
            cache = nil
            return [:]
        }

        if let cache {
            return cache
        }

        // Fail closed on any read/decode failure. Treating a corrupt or unreadable
        // receipt store as "no receipts" would forget prior successful exports and
        // silently re-create duplicate issues, so we stop export instead and leave
        // a clear, actionable error. We do NOT cache an empty dict here, so the
        // store keeps failing closed until the file is repaired or cleared.
        let data: Data
        do {
            data = try Data(contentsOf: storageURL)
        } catch {
            logger.error(
                "export_receipt_store_unreadable",
                "Could not read the export receipt store; exports are paused to avoid duplicate issues.",
                metadata: ["error": String(describing: type(of: error))]
            )
            throw AppError.exportFailure(
                "SureForge Capture could not read its export history, so exports are paused to avoid creating duplicate issues. Try again, or clear local data in Settings if this persists."
            )
        }

        do {
            let receipts = try decoder.decode([String: ExportReceipt].self, from: data)
            cache = receipts
            return receipts
        } catch {
            backUpCorruptReceiptStore()
            logger.error(
                "export_receipt_store_corrupt",
                "The export receipt store is corrupt; exports are paused to avoid duplicate issues.",
                metadata: ["error": String(describing: type(of: error))]
            )
            throw AppError.exportFailure(
                "SureForge Capture's export history file is corrupt, so exports are paused to avoid creating duplicate issues. Clear local data in Settings to reset it."
            )
        }
    }

    /// Preserves the first corrupt snapshot for forensics without overwriting a
    /// previously-captured one (copy only if absent).
    private func backUpCorruptReceiptStore() {
        let backupURL = storageURL.deletingLastPathComponent()
            .appendingPathComponent("export-receipts.corrupt.json")
        guard !fileManager.fileExists(atPath: backupURL.path) else {
            return
        }
        do {
            try fileManager.copyItem(at: storageURL, to: backupURL)
        } catch {
            logger.warning(
                "export_receipt_backup_failed",
                "Could not back up the corrupt export receipt store.",
                metadata: ["error": String(describing: type(of: error))]
            )
        }
    }

    private func persist(_ receipts: [String: ExportReceipt]) async throws {
        let directoryURL = storageURL.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directoryURL.path) {
            try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }

        let data = try encoder.encode(receipts)
        try data.write(to: storageURL, options: .atomic)
        // Last, so that the history in memory never names an attempt that is not in the file.
        cache = receipts
    }
}

enum TrackerExportFingerprint {
    static func make(
        destination: ExportDestination,
        targetIdentity: String,
        sessionID: UUID,
        issueID: UUID
    ) -> String {
        let normalizedValue = [
            destination.rawValue.lowercased(),
            targetIdentity.lowercased(),
            sessionID.uuidString.lowercased(),
            issueID.uuidString.lowercased()
        ]
        .joined(separator: "|")

        var hash: UInt64 = 14_695_981_039_346_656_037
        let prime: UInt64 = 1_099_511_628_211

        for byte in normalizedValue.utf8 {
            hash ^= UInt64(byte)
            hash &*= prime
        }

        return String(format: "bnexp-%016llx", hash)
    }

    static func marker(for fingerprint: String) -> String {
        "bugnarrator-export-id: \(fingerprint)"
    }
}
