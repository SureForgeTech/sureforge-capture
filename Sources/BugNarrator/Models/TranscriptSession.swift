import Foundation

/// How a session timestamp is rendered in exported text (#1000).
///
/// macOS rendered these with a bare `.formatted(date:time:)`, i.e. the running
/// machine's locale and timezone, with no way to pin it. Windows renders the
/// same line through `SessionTimeFormatter.InvariantTimestampOptions`
/// (invariant culture, UTC) and its parity test asserts that output as "the
/// macOS contract" — an output macOS does not produce anywhere outside UTC.
///
/// Making it injectable is what lets one golden fixture bind both platforms.
/// `.current` preserves shipped behavior exactly, so nothing a user sees in an
/// export changes; only fixtures ask for `.invariant`.
struct SessionTimestampOptions: Equatable {
    let locale: Locale
    let timeZone: TimeZone
    /// Fold Unicode spaces to ASCII. See `invariant` — this is not cosmetic.
    let normalizesSpaces: Bool

    static let current = SessionTimestampOptions(
        locale: .current,
        timeZone: .current,
        normalizesSpaces: false
    )

    /// The pinned rendering both implementations can agree on.
    ///
    /// `normalizesSpaces` is the subtle half. Apple's formatter separates the
    /// time from AM/PM with U+202F (narrow no-break space); .NET's invariant
    /// `ToString` uses ASCII 0x20. Pinning locale and timezone alone still
    /// leaves two byte-different strings that render identically on screen —
    /// which is precisely the class of drift a retyped literal can never catch
    /// and a byte-compared fixture catches instantly (#1000).
    ///
    /// The contract is ASCII, because Windows already emits ASCII and because
    /// a fixture full of invisible characters is a trap for whoever edits it
    /// next. macOS's own user-facing export is untouched — only this pinned
    /// rendering normalizes.
    static let invariant = SessionTimestampOptions(
        locale: Locale(identifier: "en_US_POSIX"),
        timeZone: TimeZone(identifier: "UTC") ?? .current,
        normalizesSpaces: true
    )

    func string(from date: Date) -> String {
        var style = Date.FormatStyle(date: .abbreviated, time: .standard)
        style.locale = locale
        style.timeZone = timeZone
        let rendered = date.formatted(style)

        guard normalizesSpaces else { return rendered }
        return rendered
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }
}

struct TranscriptSession: SessionLibraryItem, Codable, Equatable {
    let id: UUID
    let createdAt: Date
    var updatedAt: Date
    let transcript: String
    let duration: TimeInterval
    let model: String
    let languageHint: String?
    let prompt: String?
    let markers: [SessionMarker]
    let screenshots: [SessionScreenshot]
    let sections: [TranscriptSection]
    var issueExtraction: IssueExtractionResult?
    /// Set when extraction failed after the transcript was ready. `nil` in files written
    /// before this field existed, and once an extraction succeeds.
    var issueExtractionFailure: IssueExtractionFailure?
    var pendingTranscription: PendingTranscription?
    var transcriptQualityFindings: [TranscriptQualityFinding]
    var recoveredSourceFileName: String?
    let artifactsDirectoryPath: String?
    /// True for the bundled demo session (#374). It exists so a new user can
    /// see what the product produces without spending provider credit — it is
    /// not the user's own recording, and the library labels it as such.
    ///
    /// Decoded with `decodeIfPresent`, so sessions written before this field
    /// existed still load, as `false`.
    var isSampleSession: Bool
    /// Persisted-format version. Absent in files written before this field
    /// existed, which decode as `legacySchemaVersion`. A future required-field
    /// change can branch on this to migrate old sessions instead of failing to
    /// decode and silently dropping them.
    let schemaVersion: Int

    static let currentSchemaVersion = 1
    static let legacySchemaVersion = 1

    init(
        id: UUID = UUID(),
        createdAt: Date,
        transcript: String,
        duration: TimeInterval,
        model: String,
        languageHint: String?,
        prompt: String?,
        markers: [SessionMarker] = [],
        screenshots: [SessionScreenshot] = [],
        sections: [TranscriptSection] = [],
        issueExtraction: IssueExtractionResult? = nil,
        issueExtractionFailure: IssueExtractionFailure? = nil,
        pendingTranscription: PendingTranscription? = nil,
        transcriptQualityFindings: [TranscriptQualityFinding] = [],
        recoveredSourceFileName: String? = nil,
        updatedAt: Date? = nil,
        artifactsDirectoryPath: String? = nil,
        isSampleSession: Bool = false,
        schemaVersion: Int = TranscriptSession.currentSchemaVersion
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.transcript = transcript
        self.duration = duration
        self.model = model
        self.languageHint = languageHint
        self.prompt = prompt
        self.markers = markers
        self.screenshots = screenshots
        self.sections = sections
        self.issueExtraction = issueExtraction
        self.issueExtractionFailure = issueExtractionFailure
        self.pendingTranscription = pendingTranscription
        self.transcriptQualityFindings = transcriptQualityFindings
        self.recoveredSourceFileName = recoveredSourceFileName?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.artifactsDirectoryPath = artifactsDirectoryPath
        self.isSampleSession = isSampleSession
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? TranscriptSession.legacySchemaVersion
        let createdAt = try container.decode(Date.self, forKey: .createdAt)

        self.id = try container.decode(UUID.self, forKey: .id)
        self.createdAt = createdAt
        self.updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        self.transcript = try container.decode(String.self, forKey: .transcript)
        self.duration = try container.decode(TimeInterval.self, forKey: .duration)
        self.model = try container.decode(String.self, forKey: .model)
        self.languageHint = try container.decodeIfPresent(String.self, forKey: .languageHint)
        self.prompt = try container.decodeIfPresent(String.self, forKey: .prompt)
        self.markers = try container.decodeIfPresent([SessionMarker].self, forKey: .markers) ?? []
        self.screenshots = try container.decodeIfPresent([SessionScreenshot].self, forKey: .screenshots) ?? []
        self.sections = try container.decodeIfPresent([TranscriptSection].self, forKey: .sections) ?? []
        self.issueExtraction = try container.decodeIfPresent(IssueExtractionResult.self, forKey: .issueExtraction)
        self.issueExtractionFailure = try container.decodeIfPresent(
            IssueExtractionFailure.self,
            forKey: .issueExtractionFailure
        )
        self.pendingTranscription = try container.decodeIfPresent(PendingTranscription.self, forKey: .pendingTranscription)
        self.transcriptQualityFindings = try container.decodeIfPresent(
            [TranscriptQualityFinding].self,
            forKey: .transcriptQualityFindings
        ) ?? []
        self.recoveredSourceFileName = try container.decodeIfPresent(String.self, forKey: .recoveredSourceFileName)
        self.artifactsDirectoryPath = try container.decodeIfPresent(String.self, forKey: .artifactsDirectoryPath)
        self.isSampleSession = try container.decodeIfPresent(Bool.self, forKey: .isSampleSession) ?? false
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(id, forKey: .id)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(transcript, forKey: .transcript)
        try container.encode(duration, forKey: .duration)
        try container.encode(model, forKey: .model)
        try container.encodeIfPresent(languageHint, forKey: .languageHint)
        try container.encodeIfPresent(prompt, forKey: .prompt)
        try container.encode(markers, forKey: .markers)
        try container.encode(screenshots, forKey: .screenshots)
        try container.encode(sections, forKey: .sections)
        try container.encodeIfPresent(issueExtraction, forKey: .issueExtraction)
        try container.encodeIfPresent(issueExtractionFailure, forKey: .issueExtractionFailure)
        try container.encodeIfPresent(pendingTranscription, forKey: .pendingTranscription)
        try container.encode(transcriptQualityFindings, forKey: .transcriptQualityFindings)
        try container.encodeIfPresent(recoveredSourceFileName, forKey: .recoveredSourceFileName)
        try container.encodeIfPresent(artifactsDirectoryPath, forKey: .artifactsDirectoryPath)
        try container.encode(isSampleSession, forKey: .isSampleSession)
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case createdAt
        case updatedAt
        case transcript
        case duration
        case model
        case languageHint
        case prompt
        case markers
        case screenshots
        case sections
        case issueExtraction
        case issueExtractionFailure
        case isSampleSession
        case pendingTranscription
        case transcriptQualityFindings
        case recoveredSourceFileName
        case artifactsDirectoryPath
        case schemaVersion
    }

    var title: String {
        if requiresTranscriptionRetry {
            return "Transcription Pending"
        }

        return Self.displayTitle(from: transcript)
    }

    func preview(for provider: AIProvider) -> String {
        if let pendingTranscription {
            return pendingTranscription.failureReason.retryMessage(for: provider)
        }

        return Self.previewText(from: transcript)
    }

    var preview: String {
        preview(for: .openAI)
    }

    var metadataSummary: String {
        let formattedDate = createdAt.formatted(date: .abbreviated, time: .shortened)
        let base = "\(formattedDate)  •  \(ElapsedTimeFormatter.string(from: duration))  •  \(model)"
        // The bundled demo must never read as the user's own recording (#374).
        return isSampleSession ? "Sample  •  \(base)" : base
    }

    var markerCount: Int {
        markers.count
    }

    var screenshotCount: Int {
        screenshots.count
    }

    var issueCount: Int {
        issueExtraction?.issues.count ?? 0
    }

    var requiresTranscriptionRetry: Bool {
        pendingTranscription != nil
    }

    var isPendingTranscription: Bool {
        requiresTranscriptionRetry
    }

    var hasTranscriptContent: Bool {
        !Self.normalizedTranscriptBody(from: transcript).isEmpty
    }

    /// High-confidence transcript quality problems (repeated or boilerplate text)
    /// that indicate the transcript is likely unusable even though transcription
    /// "succeeded". When present, the original recording must be preserved so the
    /// user can re-transcribe instead of silently losing the audio (#466). Minor
    /// warnings (short transcript, abrupt ending, unexpected script) do not
    /// warrant retaining the full recording.
    var hasHighConfidenceQualityFindings: Bool {
        transcriptQualityFindings.contains { finding in
            switch finding.kind {
            case .repeatedText, .boilerplateText:
                return true
            case .unexpectedLanguageScript, .abruptEnding, .shortTranscript:
                return false
            }
        }
    }

    func transcriptionRecoveryMessage(for provider: AIProvider) -> String? {
        transcriptionRetryMessage(for: provider)
    }

    var transcriptionRecoveryMessage: String? {
        transcriptionRetryMessage
    }

    func transcriptionRetryMessage(for provider: AIProvider) -> String? {
        pendingTranscription?.failureReason.retryMessage(for: provider)
    }

    var transcriptionRetryMessage: String? {
        transcriptionRetryMessage(for: .openAI)
    }

    var summaryText: String {
        issueExtraction?.summary.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var searchIndexText: String {
        Self.makeSearchIndexText(
            transcript: transcript,
            summaryText: summaryText,
            markers: markers,
            issues: issueExtraction?.issues ?? [],
            pendingTranscription: pendingTranscription
        )
    }

    var artifactsDirectoryURL: URL? {
        guard let artifactsDirectoryPath, !artifactsDirectoryPath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: artifactsDirectoryPath, isDirectory: true)
    }

    var pendingTranscriptionAudioURL: URL? {
        guard let artifactsDirectoryURL, let pendingTranscription else {
            return nil
        }

        return artifactsDirectoryURL.appendingPathComponent(pendingTranscription.audioFileName)
    }

    func suggestedFileName(fileExtension: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "bugnarrator-session-\(formatter.string(from: createdAt)).\(fileExtension)"
    }

    var suggestedBundleDirectoryName: String {
        suggestedFileName(fileExtension: "session")
    }

    func screenshot(with id: UUID) -> SessionScreenshot? {
        screenshots.first { $0.id == id }
    }

    func marker(with id: UUID) -> SessionMarker? {
        markers.first { $0.id == id }
    }

    func screenshots(for issue: ExtractedIssue) -> [SessionScreenshot] {
        issue.relatedScreenshotIDs.compactMap(screenshot(with:))
    }

    var plainTextContent: String {
        var lines = [
            "BugNarrator Transcript",
            "Recorded: \(createdAt.formatted(date: .abbreviated, time: .standard))",
            "Duration: \(ElapsedTimeFormatter.string(from: duration))",
            "Model: \(model)"
        ]

        if let languageHint, !languageHint.isEmpty {
            lines.append("Language Hint: \(languageHint)")
        }

        if let prompt, !prompt.isEmpty {
            lines.append("Prompt: \(prompt)")
        }

        if let transcriptionRetryMessage {
            lines.append("Transcription Status: Pending retry")
            lines.append("Retry: \(transcriptionRetryMessage)")
        }

        if !markers.isEmpty {
            lines.append("Markers:")
            for marker in markers {
                var markerLine = "- \(marker.title) (\(marker.timeLabel))"
                if let note = marker.note, !note.isEmpty {
                    markerLine += " — \(note)"
                }
                lines.append(markerLine)
            }
        }

        if !screenshots.isEmpty {
            lines.append("Screenshots:")
            for screenshot in screenshots {
                var screenshotLine = "- \(screenshot.fileName) (\(screenshot.timeLabel))"
                if let associatedMarkerID = screenshot.associatedMarkerID,
                   let marker = marker(with: associatedMarkerID) {
                    screenshotLine += " linked to \(marker.title)"
                }
                lines.append(screenshotLine)
            }
        }

        if !sections.isEmpty {
            lines.append("")
            lines.append("Transcript Sections:")
            for section in sections {
                lines.append("")
                lines.append("[\(section.timeRangeLabel)] \(section.title)")
                lines.append(section.text)
            }
        }

        lines.append("")
        lines.append("Raw Transcript")
        lines.append(hasTranscriptContent ? transcript : "Transcript not available yet.")

        return lines.joined(separator: "\n")
    }

    var markdownContent: String {
        markdownContent(timestampOptions: .current)
    }

    /// The exported `transcript.md`. `timestampOptions` exists so a fixture can
    /// pin the rendering; product callers use the default (#1000).
    func markdownContent(timestampOptions: SessionTimestampOptions) -> String {
        var lines = [
            "# BugNarrator Transcript",
            "",
            "- Recorded: \(timestampOptions.string(from: createdAt))",
            "- Duration: \(ElapsedTimeFormatter.string(from: duration))",
            "- Model: \(model)"
        ]

        if let languageHint, !languageHint.isEmpty {
            lines.append("- Language Hint: \(languageHint)")
        }

        if let prompt, !prompt.isEmpty {
            lines.append("- Prompt: \(prompt)")
        }

        if let transcriptionRetryMessage {
            lines.append("- Transcription Status: Pending retry")
            lines.append("- Retry: \(transcriptionRetryMessage)")
        }

        lines.append("")
        if !markers.isEmpty {
            lines.append("## Markers")
            lines.append("")
            for marker in markers {
                var markerLine = "- **\(marker.title)** at `\(marker.timeLabel)`"
                if let note = marker.note, !note.isEmpty {
                    markerLine += " — \(note)"
                }
                lines.append(markerLine)
            }
            lines.append("")
        }

        if !screenshots.isEmpty {
            lines.append("## Screenshots")
            lines.append("")
            for screenshot in screenshots {
                var screenshotLine = "- **\(screenshot.fileName)** at `\(screenshot.timeLabel)`"
                if let associatedMarkerID = screenshot.associatedMarkerID,
                   let marker = marker(with: associatedMarkerID) {
                    screenshotLine += " linked to **\(marker.title)**"
                }
                lines.append(screenshotLine)
            }
            lines.append("")
        }

        if !sections.isEmpty {
            lines.append("## Transcript Sections")
            lines.append("")
            for section in sections {
                lines.append("### \(section.title)")
                lines.append("")
                lines.append("- Time: \(section.timeRangeLabel)")
                lines.append("")
                lines.append(section.text)
                lines.append("")
            }
        }

        lines.append("## Raw Transcript")
        lines.append("")
        lines.append(hasTranscriptContent ? transcript : "Transcript not available yet.")

        return lines.joined(separator: "\n")
    }

    var summaryMarkdownContent: String {
        summaryMarkdownContent(timestampOptions: .current)
    }

    /// The exported `summary.md`. `timestampOptions` exists so a fixture can
    /// pin the `- Recorded:` line alongside the rest of the shared subset;
    /// product callers use the default, which keeps today's local rendering
    /// (#1133, and the same contract `markdownContent` follows).
    func summaryMarkdownContent(timestampOptions: SessionTimestampOptions) -> String {
        var lines = [
            "# BugNarrator Review Output",
            "",
            "- Recorded: \(timestampOptions.string(from: createdAt))",
            "- Duration: \(ElapsedTimeFormatter.string(from: duration))",
            "- Transcript Model: \(model)"
        ]

        guard let issueExtraction else {
            lines.append("")
            lines.append("Issue extraction has not been run for this session yet.")
            return lines.joined(separator: "\n")
        }

        lines.append("")
        lines.append("## Summary")
        lines.append("")
        lines.append(issueExtraction.summary.isEmpty ? "No summary generated." : issueExtraction.summary)
        lines.append("")
        lines.append("> \(issueExtraction.guidanceNote)")
        lines.append("")

        for category in ExtractedIssueCategory.allCases {
            let items = issueExtraction.issues.filter { $0.category == category }
            lines.append(contentsOf: markdownLines(title: category.rawValue, items: items))
        }

        return lines.joined(separator: "\n")
    }

    private func markdownLines(title: String, items: [ExtractedIssue]) -> [String] {
        var lines = ["## \(title)", ""]

        guard !items.isEmpty else {
            lines.append("None identified.")
            lines.append("")
            return lines
        }

        for item in items {
            lines.append("- **\(item.title)**: \(item.summary)")

            var contextParts: [String] = []
            contextParts.append("severity \(item.severity.rawValue)")
            if let component = item.component, !component.isEmpty {
                contextParts.append(component)
            }
            if let sectionTitle = item.sectionTitle, !sectionTitle.isEmpty {
                contextParts.append(sectionTitle)
            }
            if let timestampLabel = item.timestampLabel {
                contextParts.append(timestampLabel)
            }
            if let confidenceLabel = item.confidenceLabel {
                contextParts.append("confidence \(confidenceLabel)")
            }
            if item.requiresReview {
                contextParts.append("review needed")
            }

            if !contextParts.isEmpty {
                lines.append("  Context: \(contextParts.joined(separator: "  •  "))")
            }
            lines.append("  Evidence: \(item.evidenceExcerpt)")
            lines.append("  Dedup hint: \(item.deduplicationHint)")

            let relatedScreenshots = screenshots(for: item)
            if !relatedScreenshots.isEmpty {
                let fileNames = relatedScreenshots.map(\.fileName).joined(separator: ", ")
                lines.append("  Screenshots: \(fileNames)")
            }
        }

        lines.append("")
        return lines
    }

    static func displayTitle(from transcript: String) -> String {
        let normalized = normalizedTranscriptBody(from: transcript)

        guard !normalized.isEmpty else {
            return "Untitled Session"
        }

        return truncatedSnippet(from: normalized, limit: 72)
    }

    static func previewText(from transcript: String) -> String {
        let normalized = normalizedTranscriptBody(from: transcript)
        guard !normalized.isEmpty else {
            return "Transcript preview will appear here after the session is transcribed."
        }

        return truncatedSnippet(from: normalized, limit: 160)
    }

    static func makeSearchIndexText(
        transcript: String,
        summaryText: String,
        markers: [SessionMarker],
        issues: [ExtractedIssue],
        pendingTranscription: PendingTranscription?
    ) -> String {
        let title = pendingTranscription == nil ? displayTitle(from: transcript) : "Transcription Pending"
        let preview = pendingTranscription?.failureReason.recoveryMessage ?? previewText(from: transcript)

        return [
            title,
            preview,
            transcript,
            summaryText,
            pendingTranscription?.failureReason.recoveryMessage ?? "",
            markers.map(\.title).joined(separator: " "),
            markers.compactMap(\.note).joined(separator: " "),
            issues.map(\.title).joined(separator: " "),
            issues.map(\.summary).joined(separator: " ")
        ]
        .joined(separator: "\n")
        .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func normalizedTranscriptBody(from transcript: String) -> String {
        transcript
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func truncatedSnippet(from text: String, limit: Int) -> String {
        guard text.count > limit else {
            return text
        }

        let prefix = String(text.prefix(limit))
        if let boundary = prefix.lastIndex(where: \.isWhitespace),
           boundary > prefix.startIndex {
            return String(prefix[..<boundary]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }

        return prefix.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
