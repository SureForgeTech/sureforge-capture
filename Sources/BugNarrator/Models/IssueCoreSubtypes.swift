import Foundation

enum ExtractedIssueCategory: String, Codable, CaseIterable, Identifiable {
    case bug = "Bug"
    case uxIssue = "UX Issue"
    case enhancement = "Enhancement"
    case followUp = "Question / Follow-up"

    var id: String { rawValue }
}

enum ExtractedIssueSeverity: String, Codable, CaseIterable, Identifiable {
    case critical = "Critical"
    case high = "High"
    case medium = "Medium"
    case low = "Low"

    var id: String { rawValue }
}

struct IssueReproductionStep: Identifiable, Codable, Equatable {
    let id: UUID
    var instruction: String
    var expectedResult: String?
    var actualResult: String?
    var timestamp: TimeInterval?
    var screenshotID: UUID?

    init(
        id: UUID = UUID(),
        instruction: String,
        expectedResult: String? = nil,
        actualResult: String? = nil,
        timestamp: TimeInterval? = nil,
        screenshotID: UUID? = nil
    ) {
        self.id = id
        self.instruction = instruction
        self.expectedResult = expectedResult
        self.actualResult = actualResult
        self.timestamp = timestamp
        self.screenshotID = screenshotID
    }

    var timestampLabel: String? {
        guard let timestamp else {
            return nil
        }

        return ElapsedTimeFormatter.string(from: timestamp)
    }
}

struct IssueScreenshotAnnotation: Identifiable, Codable, Equatable {
    enum Style: String, Codable {
        case highlight
    }

    let id: UUID
    var screenshotID: UUID
    var label: String?
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var confidence: Double?
    var style: Style

    init(
        id: UUID = UUID(),
        screenshotID: UUID,
        label: String? = nil,
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        confidence: Double? = nil,
        style: Style = .highlight
    ) {
        self.id = id
        self.screenshotID = screenshotID
        self.label = label?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
        self.width = min(max(width, 0.05), 1)
        self.height = min(max(height, 0.05), 1)
        self.confidence = confidence
        self.style = style

        clampRectIntoBounds()
    }

    var normalizedRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }

    var confidenceLabel: String? {
        guard let confidence else {
            return nil
        }

        return "\(Int((confidence * 100).rounded(.toNearestOrAwayFromZero)))%"
    }

    var exportDescription: String {
        let normalized = normalizedRect
        // The same tie rule as the confidence label, so the annotation text a
        // tracker body carries is written the same way on both platforms.
        let xPercent = Int((normalized.minX * 100).rounded(.toNearestOrAwayFromZero))
        let yPercent = Int((normalized.minY * 100).rounded(.toNearestOrAwayFromZero))
        let widthPercent = Int((normalized.width * 100).rounded(.toNearestOrAwayFromZero))
        let heightPercent = Int((normalized.height * 100).rounded(.toNearestOrAwayFromZero))

        var parts = [
            label ?? "UI highlight",
            "x \(xPercent)%",
            "y \(yPercent)%",
            "w \(widthPercent)%",
            "h \(heightPercent)%"
        ]

        if let confidenceLabel {
            parts.append("confidence \(confidenceLabel)")
        }

        return parts.joined(separator: " • ")
    }

    mutating func move(x deltaX: Double, y deltaY: Double) {
        x += deltaX
        y += deltaY
        clampRectIntoBounds()
    }

    mutating func updateRect(_ rect: CGRect) {
        x = min(max(rect.origin.x, 0), 1)
        y = min(max(rect.origin.y, 0), 1)
        width = min(max(rect.width, 0.05), 1)
        height = min(max(rect.height, 0.05), 1)
        clampRectIntoBounds()
    }

    private mutating func clampRectIntoBounds() {
        width = min(max(width, 0.05), 1)
        height = min(max(height, 0.05), 1)
        x = min(max(x, 0), max(0, 1 - width))
        y = min(max(y, 0), max(0, 1 - height))
    }
}

/// Why the last issue extraction of a session failed. Only the kind is kept: provider
/// errors can repeat request text or account details.
enum IssueExtractionFailureReason: String, Codable {
    case providerSetup
    case providerQuotaExhausted
    case rateLimited
    case connection
    case other

    init(_ error: Error) {
        switch error as? AppError {
        case .missingAPIKey, .invalidAPIKey, .revokedAPIKey, .providerRefusedRequest:
            self = .providerSetup
        case .providerQuotaExhausted:
            self = .providerQuotaExhausted
        case .rateLimited:
            self = .rateLimited
        case .networkTimeout, .networkFailure:
            self = .connection
        default:
            self = .other
        }
    }

    /// What the notice says about this failure.
    ///
    /// The words live here, on the reason, so every surface that shows the
    /// failure says the same thing (#1504).
    var statusMessage: String {
        "The transcript is ready, but issue extraction failed. " + nextStep
    }

    private var nextStep: String {
        switch self {
        case .providerSetup:
            return "Check the AI provider in Settings, then retry."
        case .providerQuotaExhausted:
            return "The AI provider account has no credits left. Add credits, then retry."
        case .rateLimited:
            return "The AI provider limited the request. Wait a moment, then retry."
        case .connection:
            return "The AI provider could not be reached. Check the connection, then retry."
        case .other:
            return "You can retry it."
        }
    }

    /// A reason written by a later version must not make the session unreadable.
    init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

/// Saved with a session that has a transcript but no extracted issues because extraction failed.
struct IssueExtractionFailure: Codable, Equatable {
    let reason: IssueExtractionFailureReason
    let failedAt: Date

    var statusMessage: String {
        reason.statusMessage
    }
}
