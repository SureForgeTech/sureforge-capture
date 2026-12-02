import Foundation

/// Copy shown while AI provider setup is incomplete (#910, #1401).
///
/// Recording does not wait for the provider: the session records and is saved
/// as a retryable pending transcription until setup is finished (the record
/// control and the first-run tour have promised this since #959). These
/// banners describe that arrangement — what is missing, and what waits for it
/// — and both surfaces read from here so they cannot drift apart again.
enum RecordingSetupCopy {
    /// Menu bar setup banner body.
    static func menuBannerDescription(for provider: AIProvider) -> String {
        if provider.requiresAPIKey {
            return "SureForge Capture sends transcription requests to \(provider.displayName). You can record now — sessions are saved and kept ready to transcribe once you add your own API key in Settings. Provider usage may incur charges on your account."
        }

        return "SureForge Capture is configured to use \(provider.displayName) for transcription. You can record now — sessions are saved and kept ready to transcribe once the local server and base URL are reachable from this Mac."
    }

    /// Empty session library setup body.
    static func emptyLibraryDescription(for provider: AIProvider) -> String {
        if provider.requiresAPIKey {
            return "Record whenever you like — sessions wait for transcription until you add a \(provider.displayName) API key in Settings."
        }

        return "Record whenever you like — sessions wait for transcription until the \(provider.displayName) local server is ready from this Mac."
    }
}
