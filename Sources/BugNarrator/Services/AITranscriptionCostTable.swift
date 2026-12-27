import Foundation

/// The transcription prices this app quotes, and the sentences it shows for
/// them (#1504).
///
/// One price per model, read from that model's own page on the OpenAI
/// developer site, together with the day it was read. A model is listed with a
/// price only when its own page states one, so the app never has to guess: a
/// model without a readable price shows the general sentence and the pricing
/// link instead of a number.
enum AITranscriptionCostTable {
    /// One transcription model's published price.
    struct Price: Equatable, Sendable {
        /// The model id SureForge Capture sends to the provider.
        let modelID: String
        /// US dollars per minute, when the model's own OpenAI page states one.
        let usdPerMinute: Double?
        /// The OpenAI page the price was read from.
        let sourceURL: URL
    }

    /// The day the prices below were read from their pages.
    static let pricesReadOn = "2026-12-27"

    /// The recording length the estimate is quoted for.
    static let referenceRecordingMinutes = 10

    /// The prices, one entry per OpenAI transcription model.
    ///
    /// Whisper's own page states a cost per minute. The three gpt-4o
    /// transcription pages state prices per 1M tokens instead, so they carry no
    /// per-minute price here: a 10-minute estimate would have to guess how many
    /// tokens an hour of audio is worth, and the app does not guess prices.
    static let prices: [Price] = [
        Price(
            modelID: "whisper-1",
            usdPerMinute: 0.006,
            sourceURL: URL(string: "https://developers.openai.com/api/docs/models/whisper-1")!
        ),
        Price(
            modelID: "gpt-4o-mini-transcribe",
            usdPerMinute: nil,
            sourceURL: URL(string: "https://developers.openai.com/api/docs/models/gpt-4o-mini-transcribe")!
        ),
        Price(
            modelID: "gpt-4o-transcribe",
            usdPerMinute: nil,
            sourceURL: URL(string: "https://developers.openai.com/api/docs/models/gpt-4o-transcribe")!
        ),
        Price(
            modelID: "gpt-4o-transcribe-diarize",
            usdPerMinute: nil,
            sourceURL: URL(string: "https://developers.openai.com/api/docs/models/gpt-4o-transcribe-diarize")!
        )
    ]

    /// The entry for a model, when the table knows it.
    static func price(for modelID: String) -> Price? {
        prices.first(where: { $0.modelID == modelID })
    }

    /// The estimated US dollars for a recording, or nil when the model has no
    /// published per-minute price.
    static func estimatedCostUSD(modelID: String, minutes: Int) -> Double? {
        guard let perMinute = price(for: modelID)?.usdPerMinute else { return nil }
        guard minutes > 0 else { return nil }

        return perMinute * Double(minutes)
    }

    /// A dollar amount such as "$0.06".
    static func formattedUSD(_ amount: Double) -> String {
        String(
            format: "$%.2f",
            locale: Locale(identifier: "en_US_POSIX"),
            amount
        )
    }

    /// A per-minute rate such as "$0.006".
    static func formattedRate(_ amount: Double) -> String {
        String(
            format: "$%.3f",
            locale: Locale(identifier: "en_US_POSIX"),
            amount
        )
    }

    /// The sentence the settings screen shows for a model with a published
    /// price, or nil when the model has none.
    static func estimateSentence(modelID: String, modelName: String, minutes: Int) -> String? {
        guard let perMinute = price(for: modelID)?.usdPerMinute else { return nil }
        guard let cost = estimatedCostUSD(modelID: modelID, minutes: minutes) else { return nil }

        return "About \(formattedUSD(cost)) for a \(minutes)-minute recording with \(modelName) (\(formattedRate(perMinute)) per minute). Prices read on \(pricesReadOn)."
    }

    /// The sentence shown when OpenAI publishes no price the app can quote.
    static let generalCostSentence = "OpenAI charges your account for transcription and issue extraction. Costs depend on the models and usage."

    /// The sentence shown for a hosted endpoint of the user's own.
    ///
    /// "May" and not "does": the app cannot know whether a gateway bills its
    /// user, so it must not assert a charge that may not exist (#1504).
    static let compatibleEndpointCostSentence = "Your provider may charge you for transcription and issue extraction. Costs depend on the provider, the models and usage."

    /// The cost sentence for a provider, or nil when the screen says nothing
    /// about cost for it.
    ///
    /// Local-Compatible gets no sentence at all: a local or self-hosted
    /// endpoint is not OpenAI, the app has no prices of its own to quote
    /// there, and telling the user that the provider charges their account
    /// would assert a charge that does not exist (#1504).
    static func costNotice(for provider: AIProvider) -> String? {
        switch provider {
        case .openAI:
            return generalCostSentence
        case .openAICompatible:
            return compatibleEndpointCostSentence
        case .localCompatible, .parakeetLocal:
            return nil
        }
    }

    /// Whether OpenAI's own pricing page belongs on the screen for a
    /// provider.
    ///
    /// Only OpenAI: another provider's prices are not OpenAI's prices, so a
    /// link to them would send the reader to a page about a service they are
    /// not using (#1504).
    static func showsOpenAIPricingLink(for provider: AIProvider) -> Bool {
        provider == .openAI
    }

    /// Finding issues is a second model, so it is a second bill.
    static let issueExtractionCostSentence = "Finding issues in a transcript costs extra: issue extraction uses a separate model."
}
