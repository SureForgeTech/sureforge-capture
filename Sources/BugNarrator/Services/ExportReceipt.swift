import Foundation

struct ExportReceipt: Codable, Equatable {
    enum State: String, Codable {
        case pending
        case succeeded
    }

    let fingerprint: String
    let sourceIssueID: UUID
    let destination: ExportDestination
    let targetIdentity: String
    let state: State
    let remoteIdentifier: String?
    let remoteURL: URL?
    let updatedAt: Date
    /// The tracker refused the create, and no earlier attempt can have created the issue.
    /// The state stays `pending`, so every later export still looks for the issue before it
    /// creates one, also in an app version that does not know this field. A new `State` case
    /// would make such a version treat the whole file as corrupt.
    var wasRefused: Bool? = nil
    /// Readable, for example the repository. Receipts of earlier versions have none.
    var targetName: String? = nil

    /// What is known about the remote issue.
    enum Outcome: Equatable {
        case confirmed
        case uncertain
        case failed
    }

    var outcome: Outcome {
        switch state {
        case .succeeded:
            return .confirmed
        case .pending:
            return wasRefused == true ? .failed : .uncertain
        }
    }

    func asExportResult() -> ExportResult? {
        guard state == .succeeded, let remoteIdentifier else {
            return nil
        }

        return ExportResult(
            sourceIssueID: sourceIssueID,
            destination: destination,
            remoteIdentifier: remoteIdentifier,
            remoteURL: remoteURL,
            exportedAt: updatedAt
        )
    }
}

/// Where an issue goes, as the receipts know it.
struct TrackerExportTarget: Equatable, Sendable {
    let destination: ExportDestination
    /// What a new receipt is saved under.
    let identity: String
    /// What an earlier receipt for this target can be saved under. The app can learn the
    /// tracker's own IDs after an export, and editing the target clears them.
    let knownIdentities: Set<String>
    let name: String
    /// Without them, an earlier receipt can hold an ID that is not known now. Then the name decides.
    let hasTrackerIDs: Bool

    func matches(_ receipt: ExportReceipt) -> Bool {
        guard receipt.destination == destination else {
            return false
        }
        return knownIdentities.contains(receipt.targetIdentity)
            || (!hasTrackerIDs && receipt.targetName?.caseInsensitiveCompare(name) == .orderedSame)
    }
}

protocol ExportReceiptStoring: Sendable {
    func receipt(for fingerprint: String) async throws -> ExportReceipt?
    func allReceipts() async throws -> [ExportReceipt]
    func markPending(
        fingerprint: String,
        sourceIssueID: UUID,
        destination: ExportDestination,
        targetIdentity: String,
        targetName: String?
    ) async throws
    func markSucceeded(
        fingerprint: String,
        sourceIssueID: UUID,
        destination: ExportDestination,
        targetIdentity: String,
        remoteIdentifier: String,
        remoteURL: URL?
    ) async throws
    /// Notes a refused create on a pending receipt. Never removes a receipt.
    func markRefused(for fingerprint: String) async throws
}

extension ExportReceiptStoring {
    /// What earlier exports of this issue to this target left. A confirmed receipt comes first,
    /// then one that may have created the issue, then a refused one.
    func savedReceipts(for issueID: UUID, target: TrackerExportTarget) async throws -> [ExportReceipt] {
        let receipts = try await allReceipts().filter { $0.sourceIssueID == issueID && target.matches($0) }
        let order: [ExportReceipt.Outcome] = [.confirmed, .uncertain, .failed]
        return order.flatMap { outcome in receipts.filter { $0.outcome == outcome } }
    }
}
