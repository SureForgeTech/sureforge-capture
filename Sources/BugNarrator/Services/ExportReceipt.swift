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

protocol ExportReceiptStoring: Sendable {
    func receipt(for fingerprint: String) async throws -> ExportReceipt?
    func allReceipts() async throws -> [ExportReceipt]
    func markPending(
        fingerprint: String,
        sourceIssueID: UUID,
        destination: ExportDestination,
        targetIdentity: String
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
