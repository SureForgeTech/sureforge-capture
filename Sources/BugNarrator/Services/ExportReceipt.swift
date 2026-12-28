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
    /// The Jira server this was sent to. A confirmed receipt has the address of its issue instead,
    /// and receipts of earlier versions have none.
    var server: String? = nil
    /// The tracker issue that the user marked this one as a duplicate of. This issue was not
    /// created there, so the state stays `pending` and the user can still export it as new.
    var matchedIdentifier: String? = nil
    var matchedURL: URL? = nil

    /// What is known about the remote issue.
    enum Outcome: Equatable {
        case confirmed
        case uncertain
        case duplicate
        case failed
    }

    var outcome: Outcome {
        switch state {
        case .succeeded:
            return .confirmed
        case .pending:
            guard matchedIdentifier == nil else {
                return .duplicate
            }
            return wasRefused == true ? .failed : .uncertain
        }
    }

    /// An earlier attempt got no clear reply. A later match does not change that.
    var mayHaveCreatedIssue: Bool {
        state == .pending && wasRefused != true
    }

    /// The repository or project the remote issue is in, for receipts without a target name.
    var remoteContainer: String? {
        switch destination {
        case .github:
            guard let remoteURL, remoteURL.host?.lowercased() == "github.com",
                  remoteURL.pathComponents.count >= 3 else {
                return nil
            }
            return remoteURL.pathComponents[1...2].joined(separator: "/")
        case .jira:
            guard let remoteIdentifier, let dash = remoteIdentifier.lastIndex(of: "-") else {
                return nil
            }
            return String(remoteIdentifier[..<dash])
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
    /// The repository, or the Jira project without the issue type.
    let container: String
    /// Without them, an earlier receipt can hold an ID that is not known now. Then the name decides.
    let hasTrackerIDs: Bool
    /// The Jira server that is set now. Two servers can have a project with the same key and IDs.
    var server: String? = nil

    /// The receipt belongs to another server, or to this one under an earlier address. Only a
    /// lookup tells which, so it neither counts as sent here nor lends its key to a new issue.
    func isElsewhere(_ receipt: ExportReceipt) -> Bool {
        guard let server else {
            return false
        }
        switch receipt.state {
        case .pending:
            return receipt.server.map { $0 != server } ?? false
        case .succeeded:
            guard let key = receipt.remoteIdentifier, let remoteURL = receipt.remoteURL else {
                return false
            }
            return Self.address(of: remoteURL) != "\(server)/browse/\(key)".lowercased()
        }
    }

    /// Written in one way, so that an added default port or a last slash is not another server.
    static func address(of url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
        if parts?.port == (parts?.scheme?.lowercased() == "http" ? 80 : 443) {
            parts?.port = nil
        }
        while parts?.path.hasSuffix("/") == true {
            parts?.path.removeLast()
        }
        return (parts?.string ?? url.absoluteString).lowercased()
    }

    func matches(_ receipt: ExportReceipt) -> Bool {
        guard receipt.destination == destination else {
            return false
        }
        if knownIdentities.contains(receipt.targetIdentity) {
            return true
        }
        guard !hasTrackerIDs else {
            return false
        }
        // Earlier versions saved no name, but a confirmed receipt says where the issue is.
        guard let targetName = receipt.targetName else {
            return receipt.remoteContainer?.caseInsensitiveCompare(container) == .orderedSame
        }
        return targetName.caseInsensitiveCompare(name) == .orderedSame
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
        targetName: String?,
        server: String?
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
    /// Notes the user's match on a pending receipt. Does not confirm the export.
    func markDuplicate(for fingerprint: String, of match: ExportResult) async throws
}

extension ExportReceiptStoring {
    /// What earlier exports of this issue to this target left. A confirmed receipt comes first,
    /// then those that may have created the issue, then the others.
    func savedReceipts(for issueID: UUID, target: TrackerExportTarget) async throws -> [ExportReceipt] {
        let receipts = try await allReceipts().filter { $0.sourceIssueID == issueID && target.matches($0) }
        return receipts.filter { $0.state == .succeeded }
            + receipts.filter(\.mayHaveCreatedIssue)
            + receipts.filter { $0.state == .pending && !$0.mayHaveCreatedIssue }
    }

    /// Leaves out what was sent to another server: nothing that happens here settles that.
    func openReceipts(for issueID: UUID, target: TrackerExportTarget) async throws -> [ExportReceipt] {
        try await savedReceipts(for: issueID, target: target).filter { $0.state == .pending && !target.isElsewhere($0) }
    }

    /// Settles every open receipt of an issue that is now known to be in the tracker.
    func confirmOpenReceipts(as result: ExportResult, target: TrackerExportTarget) async throws {
        for receipt in try await openReceipts(for: result.sourceIssueID, target: target) {
            try await markSucceeded(
                fingerprint: receipt.fingerprint,
                sourceIssueID: receipt.sourceIssueID,
                destination: receipt.destination,
                targetIdentity: receipt.targetIdentity,
                remoteIdentifier: result.remoteIdentifier,
                remoteURL: result.remoteURL
            )
        }
    }
}
