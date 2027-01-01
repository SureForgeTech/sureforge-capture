using System.Globalization;
using System.Text.Json;
using BugNarrator.Core.Models;

namespace BugNarrator.Core.Extraction;

public static class IssueExtractionResponseParser
{
    private const string DefaultGuidanceNote = "Extracted issues are draft suggestions and should be reviewed before export.";

    public static IssueExtractionResult Parse(
        string content,
        IReadOnlyDictionary<string, Guid> screenshotIndex)
    {
        var errors = new List<string>();

        foreach (var candidate in GetJsonCandidates(content))
        {
            try
            {
                return ParseCandidate(candidate, screenshotIndex);
            }
            catch (Exception exception)
            {
                errors.Add(exception.Message);
            }
        }

        throw new InvalidOperationException(
            $"The AI provider returned issue data in an unexpected format. {string.Join(" | ", errors)}");
    }

    private static IssueExtractionResult ParseCandidate(
        string candidate,
        IReadOnlyDictionary<string, Guid> screenshotIndex)
    {
        using var document = JsonDocument.Parse(candidate);
        if (document.RootElement.ValueKind != JsonValueKind.Object)
        {
            throw new InvalidOperationException("Top-level issue extraction payload was not a JSON object.");
        }

        var root = document.RootElement;
        var summary = GetFirstString(root, "summary", "reviewSummary", "review_summary");
        var guidanceNote = GetFirstString(root, "guidanceNote", "guidance_note", "reviewGuidance", "review_guidance");
        var issueElements = GetFirstArray(root, "issues", "draftIssues", "draft_issues", "items");

        var issues = new List<ExtractedIssue>();
        if (issueElements is not null)
        {
            foreach (var issueElement in issueElements.Value.EnumerateArray())
            {
                if (TryParseIssue(issueElement, screenshotIndex, out var issue))
                {
                    issues.Add(issue!);
                }
            }
        }

        if (summary is null && guidanceNote is null && issues.Count == 0)
        {
            throw new InvalidOperationException("Issue extraction payload did not contain a summary, guidance note, or issues.");
        }

        if (issueElements is not null && issueElements.Value.GetArrayLength() > 0 && issues.Count == 0)
        {
            throw new InvalidOperationException("Issue extraction payload contained issues, but none matched the expected structure.");
        }

        return new IssueExtractionResult(
            GeneratedAt: DateTimeOffset.UtcNow,
            Summary: summary?.Trim() ?? string.Empty,
            GuidanceNote: string.IsNullOrWhiteSpace(guidanceNote) ? DefaultGuidanceNote : guidanceNote.Trim(),
            Issues: issues);
    }

    private static bool TryParseIssue(
        JsonElement issueElement,
        IReadOnlyDictionary<string, Guid> screenshotIndex,
        out ExtractedIssue? issue)
    {
        issue = null;
        if (issueElement.ValueKind != JsonValueKind.Object)
        {
            return false;
        }

        var title = GetFirstString(issueElement, "title", "issueTitle", "name");
        var category = GetFirstString(issueElement, "category", "type", "classification");
        var summary = GetFirstString(issueElement, "summary", "description", "details");
        var evidenceExcerpt = GetFirstString(issueElement, "evidenceExcerpt", "evidence", "evidenceQuote", "evidence_excerpt");

        if (string.IsNullOrWhiteSpace(title)
            || string.IsNullOrWhiteSpace(category)
            || string.IsNullOrWhiteSpace(summary)
            || string.IsNullOrWhiteSpace(evidenceExcerpt))
        {
            return false;
        }

        var relatedScreenshotIds = GetFirstStringArray(
                issueElement,
                "relatedScreenshotFileNames",
                "screenshotFileNames",
                "screenshots",
                "related_screenshot_file_names")
            .Select(fileName => fileName.Trim().ToLowerInvariant())
            .Where(screenshotIndex.ContainsKey)
            .Select(fileName => screenshotIndex[fileName])
            .ToArray();

        issue = new ExtractedIssue(
            IssueId: Guid.NewGuid(),
            Title: title.Trim(),
            Category: ParseCategory(category),
            Summary: summary.Trim(),
            EvidenceExcerpt: evidenceExcerpt.Trim(),
            // Parse-usable, not just kind-usable: deliberately more lenient than macOS, whose
            // firstString stops at an unparseable "timestamp" even when "timecode" would parse.
            TimestampSeconds: ParseTimestamp(GetFirstValue(issueElement, candidate => ParseTimestamp(candidate) is not null, "timestamp", "time", "timecode")),
            RelatedScreenshotIds: relatedScreenshotIds,
            Confidence: GetFirstDouble(issueElement, "confidence", "score"),
            RequiresReview: GetFirstBool(issueElement, "requiresReview", "requires_review", "needsReview") ?? true,
            IsSelectedForExport: true,
            SectionTitle: GetFirstString(issueElement, "sectionTitle", "section", "sectionName")?.Trim(),
            Note: GetFirstString(issueElement, "note", "comment")?.Trim())
        {
            // Alias lists mirror the macOS parser (Sources/BugNarrator/Services/IssueExtractionResponseParser.swift)
            // so the same model output is understood identically on both platforms.
            Severity = ParseSeverity(GetFirstString(issueElement, "severity", "priority", "impact")),
            Component = NullIfBlank(GetFirstString(
                issueElement, "component", "area", "affectedComponent", "affected_component", "surface", "scope")),
            DeduplicationHint = NullIfBlank(GetFirstString(
                issueElement, "deduplicationHint", "dedupHint", "dedup_hint", "duplicateHint", "duplicate_hint")),
            ReproductionSteps = ParseReproductionSteps(issueElement, screenshotIndex),
            ScreenshotAnnotations = ParseScreenshotAnnotations(issueElement, screenshotIndex, relatedScreenshotIds),
        };
        return true;
    }

    /// <summary>
    /// <summary>
    /// Annotations are model output, so every failure mode is tolerated: a missing or non-array
    /// value yields none, and an entry that is not an object or is missing any of x/y/width/height
    /// is skipped individually. macOS requires all four coordinates too — an annotation without a
    /// rectangle has nothing to point at. Alias keys mirror the macOS payload.
    /// </summary>
    private static IReadOnlyList<IssueScreenshotAnnotation> ParseScreenshotAnnotations(
        JsonElement issueElement,
        IReadOnlyDictionary<string, Guid> screenshotIndex,
        IReadOnlyList<Guid> relatedScreenshotIds)
    {
        var array = GetFirstArray(
            issueElement,
            "screenshotAnnotations",
            "annotations",
            "screenshot_annotations",
            "uiAnnotations");

        if (array is null)
        {
            return Array.Empty<IssueScreenshotAnnotation>();
        }

        var annotations = new List<IssueScreenshotAnnotation>();
        foreach (var element in array.Value.EnumerateArray())
        {
            if (element.ValueKind != JsonValueKind.Object)
            {
                continue;
            }

            var x = GetFirstDouble(element, "x", "left", "originX", "origin_x", "minX");
            var y = GetFirstDouble(element, "y", "top", "originY", "origin_y", "minY");
            var width = GetFirstDouble(element, "width", "w");
            var height = GetFirstDouble(element, "height", "h");

            if (x is null || y is null || width is null || height is null)
            {
                continue;
            }

            // macOS falls back to the issue's first related screenshot when the annotation does not
            // name one; an explicitly named but unknown screenshot resolves to nothing rather than
            // inventing a reference.
            var screenshotId = ResolveAnnotationScreenshotId(element, screenshotIndex, relatedScreenshotIds);
            if (screenshotId is null)
            {
                continue;
            }

            annotations.Add(new IssueScreenshotAnnotation(
                annotationId: Guid.NewGuid(),
                screenshotId: screenshotId.Value,
                label: GetFirstString(element, "label", "title", "target", "description"),
                x: x.Value,
                y: y.Value,
                width: width.Value,
                height: height.Value,
                confidence: GetFirstDouble(element, "confidence", "score")));
        }

        return annotations;
    }

    private static Guid? ResolveAnnotationScreenshotId(
        JsonElement element,
        IReadOnlyDictionary<string, Guid> screenshotIndex,
        IReadOnlyList<Guid> relatedScreenshotIds)
    {
        var fileName = GetFirstString(
            element,
            "relatedScreenshotFileName",
            "screenshot",
            "screenshotFileName",
            "fileName",
            "related_screenshot_file_name");

        // macOS: relatedScreenshotFileName.flatMap { lookup } ?? fallbackScreenshotID — an unknown
        // name falls through to the issue's first related screenshot rather than dropping the
        // annotation. Only a name that resolves to nothing AND no related screenshot yields null.
        if (!string.IsNullOrWhiteSpace(fileName)
            && screenshotIndex.TryGetValue(fileName.Trim().ToLowerInvariant(), out var id))
        {
            return id;
        }

        return relatedScreenshotIds.Count > 0 ? relatedScreenshotIds[0] : null;
    }

    /// Reproduction steps arrive as a model-generated array, so every failure mode is tolerated: a
    /// missing or non-array value yields no steps, and an entry without a usable instruction is
    /// skipped rather than dropping the whole issue. Alias keys mirror the macOS parser.
    /// </summary>
    private static IReadOnlyList<IssueReproductionStep> ParseReproductionSteps(
        JsonElement issueElement,
        IReadOnlyDictionary<string, Guid> screenshotIndex)
    {
        var array = GetFirstArray(
            issueElement,
            "reproductionSteps",
            "stepsToReproduce",
            "steps_to_reproduce",
            "reproSteps",
            "steps");

        if (array is null)
        {
            return Array.Empty<IssueReproductionStep>();
        }

        var steps = new List<IssueReproductionStep>();
        foreach (var element in array.Value.EnumerateArray())
        {
            // The model sometimes emits a plain string per step instead of an object.
            if (element.ValueKind == JsonValueKind.String)
            {
                var text = NullIfBlank(element.GetString());
                if (text is not null)
                {
                    steps.Add(new IssueReproductionStep(
                        Guid.NewGuid(), text, null, null, null, null));
                }

                continue;
            }

            if (element.ValueKind != JsonValueKind.Object)
            {
                continue;
            }

            var instruction = NullIfBlank(GetFirstString(
                element, "instruction", "step", "action", "text", "description"));
            if (instruction is null)
            {
                continue;
            }

            steps.Add(new IssueReproductionStep(
                StepId: Guid.NewGuid(),
                Instruction: instruction,
                ExpectedResult: NullIfBlank(GetFirstString(
                    element, "expectedResult", "expected_result", "expected")),
                ActualResult: NullIfBlank(GetFirstString(
                    element, "actualResult", "actual_result", "actual")),
                TimestampSeconds: ParseTimestamp(GetFirstValue(element, candidate => ParseTimestamp(candidate) is not null, "timestamp", "time", "timecode")),
                ScreenshotId: ResolveScreenshotId(element, screenshotIndex)));
        }

        return steps;
    }

    /// <summary>
    /// Resolves a model-supplied screenshot file name to a known screenshot id using the same index
    /// the issue-level <c>relatedScreenshotFileNames</c> mapping uses. An unknown name resolves to
    /// null rather than inventing a reference.
    /// </summary>
    private static Guid? ResolveScreenshotId(
        JsonElement element,
        IReadOnlyDictionary<string, Guid> screenshotIndex)
    {
        var fileName = GetFirstString(element, "screenshotFileName", "screenshot_file_name", "screenshot");
        if (string.IsNullOrWhiteSpace(fileName))
        {
            return null;
        }

        return screenshotIndex.TryGetValue(fileName.Trim().ToLowerInvariant(), out var id) ? id : null;
    }

    /// <summary>
    /// Severity comes from model output, so an unknown or missing value falls back to the same
    /// <see cref="ExtractedIssueSeverity.Medium"/> default macOS uses rather than failing the parse.
    /// </summary>
    private static ExtractedIssueSeverity ParseSeverity(string? value)
    {
        return value?.Trim().ToLowerInvariant() switch
        {
            "critical" or "blocker" or "sev1" => ExtractedIssueSeverity.Critical,
            "high" or "major" or "sev2" => ExtractedIssueSeverity.High,
            "low" or "minor" or "trivial" or "sev4" => ExtractedIssueSeverity.Low,
            _ => ExtractedIssueSeverity.Medium,
        };
    }

    private static string? NullIfBlank(string? value)
    {
        return string.IsNullOrWhiteSpace(value) ? null : value.Trim();
    }

    private static ExtractedIssueCategory ParseCategory(string rawValue)
    {
        return rawValue.Trim().ToLowerInvariant() switch
        {
            "bug" => ExtractedIssueCategory.Bug,
            "ux issue" or "ux" or "usability" => ExtractedIssueCategory.UxIssue,
            "enhancement" or "enhancement request" => ExtractedIssueCategory.Enhancement,
            _ => ExtractedIssueCategory.FollowUp,
        };
    }

    private static double? ParseTimestamp(JsonElement? element)
    {
        if (element is null)
        {
            return null;
        }

        if (element.Value.ValueKind == JsonValueKind.Number && element.Value.TryGetDouble(out var numericValue))
        {
            return FiniteOrNull(numericValue);
        }

        if (element.Value.ValueKind != JsonValueKind.String)
        {
            return null;
        }

        var rawValue = element.Value.GetString()?.Trim();
        if (string.IsNullOrWhiteSpace(rawValue))
        {
            return null;
        }

        // double.TryParse accepts "NaN" and overflows "1e999" to infinity; TimeSpan.FromSeconds then
        // throws from TimestampLabel when the session library renders (#1196). Non-finite is absent.
        if (double.TryParse(rawValue, NumberStyles.Float, CultureInfo.InvariantCulture, out var seconds))
        {
            return FiniteOrNull(seconds);
        }

        var parts = rawValue.Split(':', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(part => double.TryParse(part, NumberStyles.Float, CultureInfo.InvariantCulture, out var value) ? value : double.NaN)
            .ToArray();

        if (parts.Any(part => !double.IsFinite(part)))
        {
            return null;
        }

        double? total = parts.Length switch
        {
            2 => (parts[0] * 60) + parts[1],
            3 => (parts[0] * 3600) + (parts[1] * 60) + parts[2],
            _ => null,
        };
        return total is null ? null : FiniteOrNull(total.Value);
    }

    private static IEnumerable<string> GetJsonCandidates(string content)
    {
        var trimmed = content.Trim();
        var seen = new HashSet<string>(StringComparer.Ordinal);

        void AddCandidate(List<string> candidates, string? value)
        {
            if (string.IsNullOrWhiteSpace(value))
            {
                return;
            }

            var normalized = value.Trim();
            if (seen.Add(normalized))
            {
                candidates.Add(normalized);
            }
        }

        var candidates = new List<string>();
        AddCandidate(candidates, trimmed);

        if (trimmed.StartsWith("```", StringComparison.Ordinal))
        {
            var lines = trimmed.Split('\n');
            if (lines.Length >= 3)
            {
                var body = string.Join('\n', lines.Skip(1).Take(lines.Length - 2));
                AddCandidate(candidates, body);
            }
        }

        var firstObjectStart = trimmed.IndexOf('{');
        var lastObjectEnd = trimmed.LastIndexOf('}');
        if (firstObjectStart >= 0 && lastObjectEnd > firstObjectStart)
        {
            AddCandidate(candidates, trimmed[firstObjectStart..(lastObjectEnd + 1)]);
        }

        return candidates;
    }

    private static JsonElement? GetFirstArray(JsonElement element, params string[] propertyNames)
    {
        foreach (var propertyName in propertyNames)
        {
            if (element.TryGetProperty(propertyName, out var value) && value.ValueKind == JsonValueKind.Array)
            {
                return value;
            }
        }

        return null;
    }

    /// <summary>
    /// The first alias whose value satisfies <paramref name="usable"/>. macOS's firstString /
    /// firstDouble / firstBool try each key with `as?` and keep going, so `"title": null,
    /// "issueTitle": "…"` reads the alias; stopping at the first PRESENT key made the same reply
    /// fail the whole extraction on Windows (#1198).
    /// </summary>
    private static JsonElement? GetFirstValue(JsonElement element, Func<JsonElement, bool> usable, params string[] propertyNames)
    {
        foreach (var propertyName in propertyNames)
        {
            if (element.TryGetProperty(propertyName, out var value) && usable(value))
            {
                return value;
            }
        }

        return null;
    }

    private static string? GetFirstString(JsonElement element, params string[] propertyNames)
    {
        return GetFirstValue(element, value => value.ValueKind == JsonValueKind.String, propertyNames)?.GetString();
    }

    private static double? GetFirstDouble(JsonElement element, params string[] propertyNames)
    {
        // A key whose value is not a finite number (including "NaN", #1196) falls through to the next alias.
        var value = GetFirstValue(element, candidate => AsFiniteDouble(candidate) is not null, propertyNames);
        return value is null ? null : AsFiniteDouble(value.Value);
    }

    private static double? AsFiniteDouble(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.Number when value.TryGetDouble(out var number) => FiniteOrNull(number),
        JsonValueKind.String when double.TryParse(value.GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var number) => FiniteOrNull(number),
        _ => null,
    };

    /// <summary>Every model-sourced number passes through here: NaN and ±infinity are treated as absent (#1196).</summary>
    private static double? FiniteOrNull(double value) => double.IsFinite(value) ? value : null;

    private static bool? GetFirstBool(JsonElement element, params string[] propertyNames)
    {
        var value = GetFirstValue(element, candidate => candidate.ValueKind is JsonValueKind.True or JsonValueKind.False, propertyNames);
        return value?.ValueKind switch
        {
            JsonValueKind.True => true,
            JsonValueKind.False => false,
            _ => null,
        };
    }

    private static IReadOnlyList<string> GetFirstStringArray(JsonElement element, params string[] propertyNames)
    {
        var value = GetFirstValue(element, candidate => candidate.ValueKind == JsonValueKind.Array, propertyNames);
        if (value is null)
        {
            return Array.Empty<string>();
        }

        return value.Value.EnumerateArray()
            .Where(item => item.ValueKind == JsonValueKind.String)
            .Select(item => item.GetString() ?? string.Empty)
            .Where(item => !string.IsNullOrWhiteSpace(item))
            .ToArray();
    }
}
