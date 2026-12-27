import Foundation

struct ReviewWorkspaceTimelineEntry: Identifiable, Equatable {
    let id: UUID
    let timestamp: TimeInterval
    let kind: ReviewWorkspaceTimelineEntryKind
    let title: String?
    let text: String
    let secondaryText: String?
    let index: Int?
    let screenshotID: UUID?

    var timeLabel: String {
        ElapsedTimeFormatter.string(from: timestamp)
    }
}

enum ReviewWorkspaceTimelineEntryKind: Equatable {
    case transcript
    case marker
    case screenshot

    var sortPriority: Int {
        switch self {
        case .transcript:
            return 2
        case .marker:
            return 0
        case .screenshot:
            return 1
        }
    }
}

struct ReviewSummaryIssueGroup: Equatable {
    let category: ExtractedIssueCategory
    let issues: [ExtractedIssue]

    var title: String {
        switch category {
        case .bug:
            return "Bugs"
        case .uxIssue:
            return "UX Issues"
        case .enhancement:
            return "Enhancements"
        case .followUp:
            return "Questions / Follow-ups"
        }
    }
}

/// The result of one export of an extracted issue, as shown under the issue.
struct IssueExportStatus: Identifiable, Equatable {
    let id: String
    let destination: ExportDestination
    let outcome: ExportReceipt.Outcome
    let remoteIdentifier: String?
    let remoteURL: URL?
    let targetName: String?

    init(receipt: ExportReceipt) {
        id = receipt.fingerprint
        destination = receipt.destination
        outcome = receipt.outcome
        remoteIdentifier = receipt.remoteIdentifier ?? receipt.matchedIdentifier
        targetName = receipt.targetName
        // The tracker's reply supplied the address, so only a web address becomes a link.
        remoteURL = (receipt.remoteURL ?? receipt.matchedURL).flatMap { ["https", "http"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
    }

    var title: String {
        switch outcome {
        case .confirmed:
            return "Exported to \(destination.rawValue)" + (remoteIdentifier.map { ": \($0)" } ?? "")
        case .uncertain:
            return "Export to \(destination.rawValue) is not confirmed"
        case .duplicate:
            return "Marked as duplicate of \(remoteIdentifier ?? "a \(destination.rawValue) issue")"
        case .failed:
            return "\(destination.rawValue) refused this issue"
        }
    }

    var nextStep: String? {
        switch outcome {
        case .confirmed, .duplicate:
            return nil
        case .uncertain:
            return "It may already be there. Select this issue and choose Send to \(destination.rawValue) again with \(targetName ?? "the same target"). SureForge Capture looks for it first."
        case .failed:
            return "Check \(targetName ?? "the target") and your access to it. Then select this issue and choose Send to \(destination.rawValue) again."
        }
    }

    var systemImage: String {
        switch outcome {
        case .confirmed:
            return "checkmark.circle"
        case .uncertain:
            return "questionmark.circle"
        case .duplicate:
            return "link"
        case .failed:
            return "xmark.circle"
        }
    }
}
