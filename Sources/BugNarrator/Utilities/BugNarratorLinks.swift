import Foundation

enum BugNarratorLinks {
    static let repository = URL(string: "https://github.com/SureForgeTech/sureforge-capture")!
    static let documentation = URL(string: "https://github.com/SureForgeTech/sureforge-capture/blob/main/docs/UserGuide.md")!
    static let issues = URL(string: "https://github.com/SureForgeTech/sureforge-capture/issues/new")!
    static let releases = URL(string: "https://github.com/SureForgeTech/sureforge-capture/releases")!
    /// The signed, notarized local transcription server (#959). Published as a
    /// release asset so Parakeet no longer requires a source checkout — the
    /// only install guidance used to point at `local-transcription/venv/...`,
    /// a path a DMG user does not have.
    static let localTranscriptionDownload = URL(string: "https://github.com/SureForgeTech/sureforge-capture/releases/latest")!
    static let supportDevelopment = URL(string: "https://www.paypal.com/donate/?hosted_button_id=FWFQ6KCZBWWH8")!
    static let generateGitHubToken = URL(string: "https://github.com/settings/tokens/new?scopes=repo&description=BugNarrator")!
    static let generateJiraToken = URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!
    /// Where a user creates an OpenAI key. A fixed address: it never carries a
    /// key, an account, a base URL, or anything else of the user (#1504).
    static let generateOpenAIKey = URL(string: "https://platform.openai.com/api-keys")!
    /// OpenAI's own price list, linked from the cost note (#1504).
    static let openAIAPIPricing = URL(string: "https://openai.com/api/pricing/")!
    static let microphonePrivacySettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
    static let screenRecordingPrivacySettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
    static let securityPrivacySettings = URL(fileURLWithPath: "/System/Library/PreferencePanes/Security.prefPane")
    static let systemSettingsApp = URL(fileURLWithPath: "/System/Applications/System Settings.app")
}
