import SwiftUI

enum SettingsReadinessStatus {
    case ready
    case needsSetup
    case pendingSave
    case locked
    case starting

    var title: String {
        switch self {
        case .ready:
            return "Ready"
        case .needsSetup:
            return "Needs setup"
        case .pendingSave:
            return "Pending save"
        case .locked:
            return "Locked"
        case .starting:
            return "Starting…"
        }
    }

    var symbolName: String {
        switch self {
        case .ready:
            return "checkmark.circle.fill"
        case .needsSetup:
            return "exclamationmark.circle.fill"
        case .pendingSave:
            return "clock.fill"
        case .locked:
            return "lock.fill"
        case .starting:
            return "arrow.triangle.2.circlepath"
        }
    }

    var color: Color {
        switch self {
        case .ready:
            return .green
        case .needsSetup:
            return .orange
        case .pendingSave:
            return .blue
        case .locked:
            return .red
        case .starting:
            return .secondary
        }
    }
}

/// One row in a per-integration prerequisite checklist.
struct PrerequisiteRow: Identifiable {
    let title: String
    let detail: String
    let status: SettingsReadinessStatus

    var id: String {
        title
    }
}

