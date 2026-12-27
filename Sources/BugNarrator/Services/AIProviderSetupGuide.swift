import Foundation

/// The help shown next to the OpenAI key field while no key is saved (#1504).
///
/// The guide is one rule and one set of words: OpenAI only, and only while the
/// user has no key yet. The link is a fixed OpenAI address. It never carries
/// anything of the user — no key, no account, no base URL, no transcript.
enum AIProviderSetupGuide {
    /// The OpenAI page where a key is created.
    static var keyCreationURL: URL { BugNarratorLinks.generateOpenAIKey }

    /// The title of the link that opens that page.
    static let linkTitle = "Get an OpenAI key →"

    /// The three steps, in the order a new user takes them.
    static let steps: [String] = [
        "Sign in to your OpenAI account.",
        "Add credit to the account.",
        "Create a key and paste it here."
    ]

    /// The steps with their numbers, ready to render.
    static var numberedSteps: [String] {
        steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
    }

    /// A ChatGPT subscription pays for ChatGPT, not for API use.
    static let subscriptionNote = "A ChatGPT subscription does not include API use."

    /// The guide belongs to OpenAI, and only while no key is saved.
    static func showsGuide(for provider: AIProvider, hasCredential: Bool) -> Bool {
        provider == .openAI && !hasCredential
    }
}
