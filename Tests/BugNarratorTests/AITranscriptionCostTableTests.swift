import XCTest
@testable import BugNarrator

/// #1504: the settings screen quotes a price for the selected transcription
/// model. Every price comes from that model's own OpenAI page. A model whose
/// page states no per-minute price shows no number at all.
final class AITranscriptionCostTableTests: XCTestCase {
    func testWhisperTenMinuteEstimateComesFromItsOwnModelPage() {
        let price = AITranscriptionCostTable.price(for: "whisper-1")
        XCTAssertEqual(
            price?.sourceURL.absoluteString,
            "https://developers.openai.com/api/docs/models/whisper-1",
            "A price is only quoted when it was read from that model's own OpenAI page."
        )

        let cost = AITranscriptionCostTable.estimatedCostUSD(modelID: "whisper-1", minutes: 10)
        XCTAssertNotNil(cost)
        XCTAssertEqual(AITranscriptionCostTable.formattedUSD(cost ?? 0), "$0.06")
        XCTAssertEqual(
            AITranscriptionCostTable.formattedRate(AITranscriptionCostTable.price(for: "whisper-1")?.usdPerMinute ?? 0),
            "$0.006"
        )
    }

    func testTheEstimateSaysTheRecordingLengthAndWhenThePriceWasRead() {
        let estimate = AITranscriptionCostTable.estimateSentence(
            modelID: "whisper-1",
            modelName: "Whisper",
            minutes: 10
        )
        XCTAssertNotNil(estimate)
        XCTAssertTrue(estimate?.contains("$0.06") == true)
        XCTAssertTrue(estimate?.contains("10-minute") == true)
        XCTAssertTrue(estimate?.contains(AITranscriptionCostTable.pricesReadOn) == true)
    }

    /// The gpt-4o transcription pages list prices per 1M tokens, not per
    /// minute. The app must not turn that into a number it had to guess.
    func testAModelWithoutAPublishedPerMinutePriceShowsNoNumber() {
        for modelID in ["gpt-4o-mini-transcribe", "gpt-4o-transcribe", "gpt-4o-transcribe-diarize"] {
            XCTAssertNil(
                AITranscriptionCostTable.estimatedCostUSD(modelID: modelID, minutes: 10),
                "\(modelID) has no per-minute price on its own OpenAI page, so no number may be shown."
            )
            XCTAssertNil(
                AITranscriptionCostTable.estimateSentence(modelID: modelID, modelName: modelID, minutes: 10),
                "\(modelID) has no per-minute price on its own OpenAI page, so no estimate may be shown."
            )
        }
    }

    func testAnUnknownModelShowsNoNumber() {
        XCTAssertNil(AITranscriptionCostTable.estimatedCostUSD(modelID: "some-other-model", minutes: 10))
        XCTAssertNil(AITranscriptionCostTable.price(for: "some-other-model"))
    }

    func testEveryOpenAITranscriptionModelHasAnEntryWithItsOwnPage() {
        for choice in SettingsStore.transcriptionModelChoices(for: .openAI) {
            let price = AITranscriptionCostTable.price(for: choice.id)
            XCTAssertNotNil(
                price,
                "\(choice.id) is an OpenAI transcription model and belongs in the price table."
            )
            XCTAssertEqual(
                price?.sourceURL.absoluteString,
                "https://developers.openai.com/api/docs/models/\(choice.id)",
                "Each price is read from that model's own OpenAI page."
            )
        }
    }

    /// The whole sentence is pinned. A check for "extra" on its own is
    /// satisfied by "extraction", which is in the sentence for another
    /// reason, so the words have to be checked as they are written.
    func testTheIssueExtractionSentenceSaysFindingIssuesCostsExtra() {
        let sentence = AITranscriptionCostTable.issueExtractionCostSentence

        XCTAssertEqual(
            sentence,
            "Finding issues in a transcript costs extra: issue extraction uses a separate model.",
            "The sentence is pinned whole: a check for \"extra\" alone would also match \"extraction\"."
        )
        XCTAssertTrue(
            sentence.contains("costs extra"),
            "\"costs extra\" must be in the sentence as words, not as part of \"extraction\"."
        )
    }

    /// The screen quotes the estimate for a ten-minute recording. The constant
    /// is the number the screen shows, so it has to be pinned here: a test
    /// that only read the constant could not tell ten minutes from an hour.
    func testTheEstimateIsQuotedForATenMinuteRecording() {
        XCTAssertEqual(
            AITranscriptionCostTable.referenceRecordingMinutes,
            10,
            "The screen quotes a ten-minute recording."
        )

        let sentence = AITranscriptionCostTable.estimateSentence(
            modelID: "whisper-1",
            modelName: "Whisper",
            minutes: AITranscriptionCostTable.referenceRecordingMinutes
        )

        XCTAssertNotNil(sentence)
        XCTAssertTrue(
            sentence?.contains("for a 10-minute recording") == true,
            "The estimate says the recording length it is quoted for."
        )
        XCTAssertTrue(sentence?.contains("$0.06") == true)
        XCTAssertTrue(sentence?.contains("$0.006 per minute") == true)
    }

    // MARK: - What each provider is told about cost

    /// A local or self-hosted endpoint is not OpenAI. The app has no prices
    /// of its own to quote there, and it must not tell the user that a
    /// provider charges their account: for a free local model that charge
    /// does not exist (#1504).
    func testALocalCompatibleEndpointSaysNothingAboutAChargeAndLinksNoOpenAIPrice() {
        XCTAssertNil(
            AITranscriptionCostTable.costNotice(for: .localCompatible),
            "A local endpoint is not OpenAI, so the screen must not assert a charge."
        )
        XCTAssertFalse(
            AITranscriptionCostTable.showsOpenAIPricingLink(for: .localCompatible),
            "OpenAI's prices are not this provider's prices."
        )
    }

    /// A hosted gateway may bill its user; the app cannot know, so it says
    /// "may". It still shows no OpenAI price, because those are not this
    /// provider's prices (#1504).
    func testACompatibleProviderMayChargeYouAndLinksNoOpenAIPrice() {
        let notice = AITranscriptionCostTable.costNotice(for: .openAICompatible)

        XCTAssertNotNil(notice)
        XCTAssertTrue(
            notice?.contains("may charge you") == true,
            "The screen may say that the provider may charge the user."
        )
        XCTAssertFalse(
            notice?.localizedCaseInsensitiveContains("charges your account") == true,
            "The screen must not assert a charge that may not exist."
        )
        XCTAssertFalse(
            AITranscriptionCostTable.showsOpenAIPricingLink(for: .openAICompatible),
            "OpenAI's prices are not this provider's prices."
        )
    }

    func testOpenAIKeepsItsOwnSentenceAndItsOwnPricingLink() {
        XCTAssertEqual(
            AITranscriptionCostTable.costNotice(for: .openAI),
            AITranscriptionCostTable.generalCostSentence
        )
        XCTAssertTrue(AITranscriptionCostTable.showsOpenAIPricingLink(for: .openAI))
    }

    func testThePricingLinkIsOpenAIsOwnPricingPage() {
        XCTAssertEqual(
            BugNarratorLinks.openAIAPIPricing.absoluteString,
            "https://openai.com/api/pricing/"
        )
    }

    /// The screen must read the shared table and link the pricing page, so the
    /// number on it cannot drift away from the table.
    func testTheSettingsViewQuotesTheTableAndLinksThePricingPage() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/BugNarrator/Views/AISetupSectionsView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains("AITranscriptionCostTable.estimateSentence"))
        XCTAssertTrue(source.contains("BugNarratorLinks.openAIAPIPricing"))
    }

    /// The screen must ask the shared rule for the cost text, so the rule
    /// cannot drift away from what is rendered.
    func testTheSettingsViewAsksTheSharedRuleForTheCostText() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/BugNarrator/Views/AISetupSectionsView.swift"),
            encoding: .utf8
        )

        XCTAssertTrue(source.contains("AITranscriptionCostTable.costNotice"))
        XCTAssertTrue(source.contains("AITranscriptionCostTable.showsOpenAIPricingLink"))
        XCTAssertFalse(
            source.contains("ownEndpointCostSentence"),
            "The sentence that asserted a charge for every endpoint of the user's own is gone."
        )
    }
}
