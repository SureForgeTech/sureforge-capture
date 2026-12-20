import Foundation

/// An in-progress recording. It is persisted inside its artifacts directory
/// (`draft.json`) so an interrupted run can be recovered from the session library
/// instead of being lost with the process (#1480). It carries the timeline markers
/// and screenshots captured so far, which are the transcript and screenshot
/// references of the unfinished session.
struct RecordingSessionDraft: Codable, Equatable {
    let sessionID: UUID
    let artifactsDirectoryURL: URL
    var markers: [SessionMarker]
    var screenshots: [SessionScreenshot]

    init(
        sessionID: UUID,
        artifactsDirectoryURL: URL,
        markers: [SessionMarker] = [],
        screenshots: [SessionScreenshot] = []
    ) {
        self.sessionID = sessionID
        self.artifactsDirectoryURL = artifactsDirectoryURL
        self.markers = markers
        self.screenshots = screenshots
    }
}
