import AppKit

extension AppState {
    func openTranscriptHistory() {
        appUtilityActions.openTranscriptHistory()
    }

    func openRecordingControls() {
        appUtilityActions.openRecordingControls()
    }

    func openSettings() {
        appUtilityActions.openSettings()
    }

    /// Opens the Settings window on a specific pane (#1504).
    ///
    /// The welcome tour and the failed-issue notice both need the AI Engines
    /// pane: it holds the provider credential and the local transcription
    /// download. The Settings landing rule does not choose that pane once an
    /// install is configured, so the request is explicit.
    ///
    /// The pane is only requested. Nothing is downloaded, no key is read, and
    /// no request is sent from here: the download control and the key field
    /// are in the pane this opens.
    func openSettings(onSection section: SettingsView.SettingsSection) {
        requestedSettingsSection = section
        openSettings()
    }

    func requestApplicationTermination() {
        applicationTerminationController.requestApplicationTermination()
    }

    func applicationShouldTerminate() -> NSApplication.TerminateReply {
        applicationTerminationController.applicationShouldTerminate()
    }
}
