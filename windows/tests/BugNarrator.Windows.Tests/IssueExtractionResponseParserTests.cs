using System.Globalization;
using BugNarrator.Core.Extraction;
using BugNarrator.Core.Models;
using Xunit;

namespace BugNarrator.Windows.Tests;

/// <summary>
/// A model writes its numbers with a dot, whatever the locale of the machine that
/// reads them. A parser that reads them with the culture of the machine stores a
/// different value in every country, so the same reply is stored differently on
/// different machines.
/// </summary>
public sealed class IssueExtractionResponseParserTests
{
    // The highlight rectangle lies inside the image, so the coordinates the model
    // wrote are the coordinates that are stored. A rectangle that reaches past the
    // edge is moved back in by the annotation itself, on macOS and on Windows
    // alike (BugNarrator.Core.Tests.IssueScreenshotAnnotationTests), which would
    // hide what the parser read.
    private const string FixturePayload = """
    {
      "summary": "Fixture summary.",
      "issues": [
        {
          "title": "Fixture issue",
          "category": "bug",
          "summary": "Fixture issue summary.",
          "evidenceExcerpt": "Fixture evidence.",
          "timestamp": "72.5",
          "confidence": "0.845",
          "screenshotAnnotations": [
            {
              "relatedScreenshotFileName": "fixture-shot.png",
              "x": "0.25",
              "y": "0.5",
              "width": "0.125",
              "height": "0.4",
              "label": "Fixture label"
            }
          ]
        }
      ]
    }
    """;

    private static ExtractedIssue ParseFixtureIssue(string payload)
    {
        var screenshotIndex = new Dictionary<string, Guid>(StringComparer.OrdinalIgnoreCase)
        {
            ["fixture-shot.png"] = Guid.NewGuid(),
        };

        var result = IssueExtractionResponseParser.Parse(payload, screenshotIndex);
        return Assert.Single(result.Issues);
    }

    [Theory]
    [InlineData("en-US")]
    [InlineData("de-DE")]
    [InlineData("fr-FR")]
    public void TheSameModelReplyIsStoredTheSameWayInEveryCulture(string cultureName)
    {
        var originalCulture = CultureInfo.CurrentCulture;
        try
        {
            CultureInfo.CurrentCulture = new CultureInfo(cultureName);

            var issue = ParseFixtureIssue(FixturePayload);

            Assert.True(issue.TimestampSeconds.HasValue);
            Assert.Equal(72.5, issue.TimestampSeconds!.Value);
            Assert.True(issue.Confidence.HasValue);
            Assert.Equal(0.845, issue.Confidence!.Value);

            var annotation = Assert.Single(issue.ScreenshotAnnotations);
            Assert.Equal(0.25, annotation.X);
            Assert.Equal(0.5, annotation.Y);
            Assert.Equal(0.125, annotation.Width);
            Assert.Equal(0.4, annotation.Height);
        }
        finally
        {
            CultureInfo.CurrentCulture = originalCulture;
        }
    }

    [Theory]
    [InlineData("en-US")]
    [InlineData("de-DE")]
    public void AValueWrittenWithACommaIsNotStoredAsANumber(string cultureName)
    {
        var originalCulture = CultureInfo.CurrentCulture;
        try
        {
            CultureInfo.CurrentCulture = new CultureInfo(cultureName);
            var payload = FixturePayload.Replace("\"confidence\": \"0.845\"", "\"confidence\": \"12,5\"");

            var issue = ParseFixtureIssue(payload);

            Assert.True(issue.Confidence is null);
        }
        finally
        {
            CultureInfo.CurrentCulture = originalCulture;
        }
    }
}
