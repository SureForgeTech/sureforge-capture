import Foundation

enum ElapsedTimeFormatter {
    static func string(from duration: TimeInterval) -> String {
        // Finite JSON numbers can still exceed Int's range. Check the rounded
        // value before converting; persisted and provider-supplied times are data.
        // The tie rule is explicit because it is a cross-platform contract: the
        // exported transcript.md is byte-compared between macOS and Windows, so
        // a half second has to round the same way on both. Halves round away
        // from zero.
        let rounded = duration.rounded(.toNearestOrAwayFromZero)
        guard rounded.isFinite, rounded > 0, rounded < Double(Int.max) else { return "00:00" }
        let totalSeconds = Int(rounded)
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return "\(hours):" + String(format: "%02d:%02d", minutes, seconds)
        }

        return String(format: "%02d:%02d", minutes, seconds)
    }
}
