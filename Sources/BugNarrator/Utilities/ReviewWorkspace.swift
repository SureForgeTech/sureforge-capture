import Foundation

enum ReviewWorkspace {
    static func timelineEntries(
        for session: TranscriptSession,
        provider: AIProvider = .openAI
    ) -> [ReviewWorkspaceTimelineEntry] {
        var entries: [ReviewWorkspaceTimelineEntry] = []

        if session.requiresTranscriptionRetry {
            entries.append(
                ReviewWorkspaceTimelineEntry(
                    id: session.id,
                    timestamp: 0,
                    kind: .transcript,
                    title: "Transcription Pending",
                    text: session.transcriptionRetryMessage(for: provider)
                        ?? "Retry transcription after restoring the provider setup.",
                    secondaryText: "The finished audio was preserved with this session.",
                    index: nil,
                    screenshotID: nil
                )
            )
        } else if session.sections.isEmpty {
            entries.append(
                ReviewWorkspaceTimelineEntry(
                    id: session.id,
                    timestamp: 0,
                    kind: .transcript,
                    title: "Full Session",
                    text: session.transcript,
                    secondaryText: nil,
                    index: nil,
                    screenshotID: nil
                )
            )
        } else {
            entries.append(contentsOf: session.sections.map { section in
                ReviewWorkspaceTimelineEntry(
                    id: section.id,
                    timestamp: section.startTime,
                    kind: .transcript,
                    title: section.title,
                    text: section.text,
                    secondaryText: nil,
                    index: nil,
                    screenshotID: nil
                )
            })
        }

        let screenshotLinkedMarkerIDs = Set(session.screenshots.compactMap(\.associatedMarkerID))

        entries.append(contentsOf: session.markers.filter { !screenshotLinkedMarkerIDs.contains($0.id) }.map { marker in
            ReviewWorkspaceTimelineEntry(
                id: marker.id,
                timestamp: marker.elapsedTime,
                kind: .marker,
                title: nil,
                text: marker.title,
                secondaryText: marker.note,
                index: marker.index,
                screenshotID: marker.screenshotID
            )
        })

        entries.append(contentsOf: session.screenshots.map { screenshot in
            let relatedMarker = screenshot.associatedMarkerID.flatMap(session.marker(with:))
            let relatedMarkerTitle = relatedMarker?.title
            let markerNote = relatedMarker?.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let secondaryText = (markerNote?.isEmpty == false) ? markerNote : nil
            return ReviewWorkspaceTimelineEntry(
                id: screenshot.id,
                timestamp: screenshot.elapsedTime,
                kind: .screenshot,
                title: nil,
                text: relatedMarkerTitle ?? "Screenshot marker",
                secondaryText: secondaryText,
                index: nil,
                screenshotID: screenshot.id
            )
        })

        return entries.sorted { lhs, rhs in
            if lhs.timestamp == rhs.timestamp {
                return lhs.kind.sortPriority < rhs.kind.sortPriority
            }

            return lhs.timestamp < rhs.timestamp
        }
    }

    static func selectedIssueSummary(for session: TranscriptSession) -> String {
        let selectedCount = session.issueExtraction?.issues.filter(\.isSelectedForExport).count ?? 0
        return selectedCount == 1 ? "1 issue selected" : "\(selectedCount) issues selected"
    }

    /// One status for each target the issue was sent to, in the order of `receipts`.
    /// A refusal is left out once the issue reached another target of the same tracker, and two
    /// exports that led to the same tracker issue are shown once.
    static func exportStatuses(for issueID: UUID, in receipts: [ExportReceipt]) -> [IssueExportStatus] {
        let statuses = receipts.filter { $0.sourceIssueID == issueID }.map(IssueExportStatus.init(receipt:))
        let confirmedDestinations = Set(statuses.filter { $0.outcome == .confirmed }.map(\.destination))
        var shownURLs = Set<URL>()
        return statuses.filter { status in
            guard status.outcome != .failed || !confirmedDestinations.contains(status.destination) else {
                return false
            }
            return status.remoteURL.map { shownURLs.insert($0).inserted } ?? true
        }
    }

    static func summaryGroups(for issues: [ExtractedIssue]) -> [ReviewSummaryIssueGroup] {
        let orderedCategories: [ExtractedIssueCategory] = [.bug, .uxIssue, .enhancement, .followUp]

        return orderedCategories.compactMap { category in
            let matchingIssues = issues.filter { $0.category == category }
            guard !matchingIssues.isEmpty else {
                return nil
            }

            return ReviewSummaryIssueGroup(category: category, issues: matchingIssues)
        }
    }
}
