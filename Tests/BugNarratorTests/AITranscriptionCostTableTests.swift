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

    func testTheIssueExtractionSentenceSaysFindingIssuesCostsExtra() {
        let sentence = AITranscriptionCostTable.issueExtractionCostSentence
        XCTAssertTrue(sentence.localizedCaseInsensitiveContains("finding issues"))
        XCTAssertTrue(sentence.localizedCaseInsensitiveContains("extra"))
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
}
