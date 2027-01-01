using System.Runtime.CompilerServices;
using System.Text.Json;
using BugNarrator.Core.Models;
using BugNarrator.Core.Workflow;
using BugNarrator.Windows.Services.Diagnostics;
using BugNarrator.Windows.Services.Export;
using BugNarrator.Windows.Services.Settings;
using BugNarrator.Windows.Services.Storage;
using Xunit;

namespace BugNarrator.Windows.Tests;

public sealed class BundleExporterTests : IDisposable
{
    private readonly string rootDirectory;
    private readonly AppStoragePaths storagePaths;
    private readonly WindowsDiagnostics diagnostics;

    public BundleExporterTests()
    {
        rootDirectory = Path.Combine(
            Path.GetTempPath(),
            "BugNarrator.Windows.Tests",
            Guid.NewGuid().ToString("N"));
        storagePaths = new AppStoragePaths(
            RootDirectory: rootDirectory,
            SessionsDirectory: Path.Combine(rootDirectory, "Sessions"),
            LogsDirectory: Path.Combine(rootDirectory, "Logs"));
        diagnostics = new WindowsDiagnostics(storagePaths);

        Directory.CreateDirectory(storagePaths.SessionBundlesDirectory);
        Directory.CreateDirectory(storagePaths.DebugBundlesDirectory);
        Directory.CreateDirectory(storagePaths.LogsDirectory);
    }

    [Fact]
    public async Task FileSessionBundleExporter_ExportsTranscriptAndScreenshots()
    {
        var screenshot = ReviewSessionTestData.CreateScreenshot(rootDirectory);
        var session = ReviewSessionTestData.CreateCompletedSession(
            rootDirectory,
            screenshots: [screenshot]);
        await File.WriteAllTextAsync(session.TranscriptMarkdownFilePath, "# Transcript\n\nExample");

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        Assert.True(File.Exists(Path.Combine(bundlePath, "transcript.md")));
        Assert.True(File.Exists(Path.Combine(bundlePath, "screenshots", Path.GetFileName(screenshot.AbsolutePath))));
    }

    [Fact]
    public async Task FileSessionBundleExporter_DoesNotCopyStaleAnnotatedExports()
    {
        var session = ReviewSessionTestData.CreateCompletedSession(rootDirectory);
        var annotatedExportsDirectory = Path.Combine(session.SessionDirectory, "annotated-exports");
        Directory.CreateDirectory(annotatedExportsDirectory);
        await File.WriteAllBytesAsync(Path.Combine(annotatedExportsDirectory, "review-shot-annotated-12345678.png"), [1, 2, 3]);

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        Assert.False(Directory.Exists(Path.Combine(bundlePath, "annotated-exports")));
    }

    [Fact]
    public async Task FileSessionBundleExporter_RendersCurrentAnnotationsAndOmitsRemovedHighlights()
    {
        var screenshot = ReviewSessionTestData.CreateScreenshot(rootDirectory, writeFile: false);
        using (var image = new System.Drawing.Bitmap(400, 200))
        {
            using var graphics = System.Drawing.Graphics.FromImage(image);
            graphics.Clear(System.Drawing.Color.White);
            image.Save(screenshot.AbsolutePath, System.Drawing.Imaging.ImageFormat.Png);
        }
        var extraction = ReviewSessionTestData.CreateIssueExtractionResult();
        var annotation = new BugNarrator.Core.Models.IssueScreenshotAnnotation(
            Guid.NewGuid(), screenshot.ScreenshotId, "Target", 0.1, 0.2, 0.2, 0.2);
        var issue = extraction.Issues[0] with
        {
            RelatedScreenshotIds = [screenshot.ScreenshotId],
            ScreenshotAnnotations = [annotation],
        };
        var session = ReviewSessionTestData.CreateCompletedSession(rootDirectory,
            screenshots: [screenshot], issueExtraction: extraction with { Issues = [issue] });
        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var first = await exporter.ExportAsync(session);
        using (var image = new System.Drawing.Bitmap(Assert.Single(Directory.GetFiles(Path.Combine(first, "annotated-exports")))))
        {
            Assert.NotEqual(System.Drawing.Color.White.ToArgb(), image.GetPixel(80, 60).ToArgb());
        }

        var moved = issue with { ScreenshotAnnotations = [annotation.MovedBy(0.5, 0)] };
        var second = await exporter.ExportAsync(session with { IssueExtraction = extraction with { Issues = [moved] } });
        using (var image = new System.Drawing.Bitmap(Assert.Single(Directory.GetFiles(Path.Combine(second, "annotated-exports")))))
        {
            Assert.Equal(System.Drawing.Color.White.ToArgb(), image.GetPixel(80, 60).ToArgb());
            Assert.NotEqual(System.Drawing.Color.White.ToArgb(), image.GetPixel(280, 60).ToArgb());
        }

        var removed = issue with { ScreenshotAnnotations = [] };
        var third = await exporter.ExportAsync(session with { IssueExtraction = extraction with { Issues = [removed] } });
        Assert.False(Directory.Exists(Path.Combine(third, "annotated-exports")));
    }

    [Fact]
    public async Task FileSessionBundleExporter_RegeneratesTranscriptInsteadOfCopyingStaleFile()
    {
        var session = ReviewSessionTestData.CreateCompletedSession(rootDirectory);
        // A transcript.md written by an earlier build still carries the pre-parity contract.
        await File.WriteAllTextAsync(
            session.TranscriptMarkdownFilePath,
            "# Stale Transcript\n\n## Review Summary\n\nStale superset content.");

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        var transcript = await File.ReadAllTextAsync(Path.Combine(bundlePath, "transcript.md"));

        Assert.DoesNotContain("Stale superset content.", transcript);
        Assert.DoesNotContain("## Review Summary", transcript);
        Assert.Contains("# BugNarrator Transcript", transcript);
        Assert.Contains("## Raw Transcript", transcript);
    }

    [Fact]
    public async Task FileSessionBundleExporter_WritesSummaryWhenReviewOutputExists()
    {
        var session = ReviewSessionTestData.CreateCompletedSession(
            rootDirectory,
            issueExtraction: ReviewSessionTestData.CreateIssueExtractionResult());

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        var summaryPath = Path.Combine(bundlePath, "summary.md");
        Assert.True(File.Exists(summaryPath));

        var summary = await File.ReadAllTextAsync(summaryPath);
        Assert.Contains("# BugNarrator Review Output", summary);
        Assert.Contains("## Extracted Issues", summary);
    }

    [Fact]
    public async Task FileSessionBundleExporter_OmitsSummaryWhenThereIsNoReviewOutput()
    {
        var session = ReviewSessionTestData.CreateCompletedSession(rootDirectory) with
        {
            ReviewSummary = string.Empty,
            IssueExtraction = null,
        };

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        Assert.False(File.Exists(Path.Combine(bundlePath, "summary.md")));
    }

    [Fact]
    public async Task FileSessionBundleExporter_OmitsSummaryForAReviewSummaryOnlySession()
    {
        // Behavior change: a session with a review summary but no extraction used to get a
        // summary.md on Windows. macOS writes one only when extraction ran, and Windows now matches.
        // The review summary itself is unaffected — it stays in session.json and the session library.
        var session = ReviewSessionTestData.CreateCompletedSession(rootDirectory) with
        {
            ReviewSummary = "Tester reviews the save flow.",
            IssueExtraction = null,
        };

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        Assert.False(File.Exists(Path.Combine(bundlePath, "summary.md")));
        // The transcript is still exported.
        Assert.True(File.Exists(Path.Combine(bundlePath, "transcript.md")));
    }

    [Fact]
    public async Task FileDebugBundleExporter_WritesExpectedFilesWithoutSecrets()
    {
        var session = ReviewSessionTestData.CreateCompletedSession(
            rootDirectory,
            issueExtraction: ReviewSessionTestData.CreateIssueExtractionResult());
        diagnostics.Info("export", "Authorization: Bearer fixture-openai-key fixture-github-pat");

        var exporter = new FileDebugBundleExporter(
            storagePaths,
            new FakeWindowsAppSettingsStore(),
            diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        Assert.True(File.Exists(Path.Combine(bundlePath, "system-info.json")));
        Assert.True(File.Exists(Path.Combine(bundlePath, "app-version.txt")));
        Assert.True(File.Exists(Path.Combine(bundlePath, "windows-version.txt")));
        Assert.True(File.Exists(Path.Combine(bundlePath, "recent-log.txt")));
        Assert.True(File.Exists(Path.Combine(bundlePath, "session-metadata.json")));

        var sessionMetadata = await File.ReadAllTextAsync(Path.Combine(bundlePath, "session-metadata.json"));
        Assert.Contains("\"issueCount\": 1", sessionMetadata);
        Assert.DoesNotContain("fixture-openai-key", sessionMetadata, StringComparison.OrdinalIgnoreCase);

        var recentLog = await File.ReadAllTextAsync(Path.Combine(bundlePath, "recent-log.txt"));
        Assert.Contains("[REDACTED]", recentLog, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("fixture-openai-key", recentLog, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("fixture-github-pat", recentLog, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public async Task FileSessionBundleExporter_DoesNotCopyScreenshotPathsOutsideTheSessionDirectory()
    {
        var session = ReviewSessionTestData.CreateCompletedSession(rootDirectory);
        Directory.CreateDirectory(session.SessionDirectory);

        var externalFilePath = Path.Combine(rootDirectory, "External", "secret.txt");
        Directory.CreateDirectory(Path.GetDirectoryName(externalFilePath)!);
        await File.WriteAllTextAsync(externalFilePath, "sensitive");

        var tamperedSession = session with
        {
            Screenshots =
            [
                new BugNarrator.Core.Models.ScreenshotArtifact(
                    Guid.NewGuid(),
                    "screenshots/secret.txt",
                    externalFilePath,
                    DateTimeOffset.UtcNow,
                    ElapsedSeconds: 5,
                    Width: 100,
                    Height: 100,
                    TimelineLabel: "Tampered screenshot"),
            ],
        };

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(tamperedSession);

        Assert.Empty(Directory.GetFiles(Path.Combine(bundlePath, "screenshots")));
    }

    /// <summary>
    /// The debug bundle contract (product-spec.md, "Debug Bundle") excludes AI-provider, GitHub, and
    /// Jira credentials. The older test above carries two canaries and reads two named files; this
    /// one carries all three in the shapes the app actually logs them — an Authorization header, a
    /// Basic pair, and a bare token — and scans every file the bundle wrote, so a leak into any
    /// file, including one added later, fails.
    /// </summary>
    [Fact]
    public async Task FileDebugBundleExporter_LeaksNoneOfTheThreeCredentialTypesIntoAnyFile()
    {
        const string openAiCanary = "sk-fixturecanaryOPENAI0001";
        const string gitHubCanary = "ghp_fixturecanaryGITHUB00001";
        const string jiraCanary = "ATATT3xFfGF0fixturecanaryJIRA000000001";
        var jiraBasic = Convert.ToBase64String(System.Text.Encoding.ASCII.GetBytes($"tester@example.test:{jiraCanary}"));

        var session = ReviewSessionTestData.CreateCompletedSession(
            rootDirectory,
            issueExtraction: ReviewSessionTestData.CreateIssueExtractionResult());
        diagnostics.Info("export", $"Authorization: Bearer {openAiCanary}");
        diagnostics.Info("export", $"github token {gitHubCanary} rejected");
        diagnostics.Info("export", $"Authorization: Basic {jiraBasic}");
        diagnostics.Info("export", $"jira api token {jiraCanary} rejected");

        var exporter = new FileDebugBundleExporter(storagePaths, new FakeWindowsAppSettingsStore(), diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        var files = Directory.GetFiles(bundlePath, "*", SearchOption.AllDirectories);
        Assert.NotEmpty(files);
        foreach (var file in files)
        {
            var content = await File.ReadAllTextAsync(file);
            foreach (var canary in new[] { openAiCanary, gitHubCanary, jiraCanary, jiraBasic })
            {
                Assert.False(
                    content.Contains(canary, StringComparison.Ordinal),
                    $"{Path.GetFileName(file)} contains the credential canary {canary[..8]}…");
            }
        }

        // The log lines themselves survived, redacted — the test is not passing because logging failed.
        var recentLog = await File.ReadAllTextAsync(Path.Combine(bundlePath, "recent-log.txt"));
        Assert.Contains("jira api token [REDACTED] rejected", recentLog, StringComparison.Ordinal);
    }

    [Fact]
    public async Task FileDebugBundleExporter_OmitsPrivateExceptionDetails()
    {
        const string privateText = "PRIVATE_TRANSCRIPT_CANARY";
        var failure = new InvalidOperationException(privateText, new Exception(privateText));
        diagnostics.Error("provider", "Provider request failed", failure);
        Assert.Contains(privateText, failure.Message, StringComparison.Ordinal);
        var log = await File.ReadAllTextAsync(diagnostics.LogFilePath);
        Assert.Contains("Provider request failed", log, StringComparison.Ordinal);
        Assert.Contains("InvalidOperationException", log, StringComparison.Ordinal);
        Assert.DoesNotContain(privateText, log, StringComparison.Ordinal);

        var exporter = new FileDebugBundleExporter(storagePaths, new FakeWindowsAppSettingsStore(), diagnostics);
        var bundlePath = await exporter.ExportAsync(null);
        foreach (var file in Directory.GetFiles(bundlePath, "*", SearchOption.AllDirectories))
        {
            Assert.DoesNotContain(privateText, await File.ReadAllTextAsync(file), StringComparison.Ordinal);
        }
    }

    [Theory]
    [InlineData("fixture~PRIVATE_TAIL==")]
    [InlineData("fixture/PRIVATE_TAIL+")]
    [InlineData("fixture._-~+/PRIVATE_TAIL==")]
    public async Task FileDebugBundleExporter_RemovesCompleteBearerTokens(string token)
    {
        var session = ReviewSessionTestData.CreateCompletedSession(
            rootDirectory,
            issueExtraction: ReviewSessionTestData.CreateIssueExtractionResult());
        diagnostics.Error("provider", $"Provider rejected Bearer {token} after a request");

        var log = await File.ReadAllTextAsync(diagnostics.LogFilePath);
        Assert.Contains("Bearer [REDACTED] after a request", log, StringComparison.Ordinal);
        Assert.DoesNotContain("PRIVATE_TAIL", log, StringComparison.Ordinal);

        var exporter = new FileDebugBundleExporter(storagePaths, new FakeWindowsAppSettingsStore(), diagnostics);
        var bundlePath = await exporter.ExportAsync(session);
        foreach (var file in Directory.GetFiles(bundlePath, "*", SearchOption.AllDirectories))
        {
            var content = await File.ReadAllTextAsync(file);
            Assert.DoesNotContain("PRIVATE_TAIL", content, StringComparison.Ordinal);
        }
    }

    /// <summary>
    /// The bundle layout is a shared contract: contract-fixtures/session-bundle-layout.json is the
    /// same file Tests/BugNarratorTests/TranscriptExporterTests.swift reads on macOS. Reading it here
    /// rather than restating its entries means both platforms fail together when the layout changes.
    /// </summary>
    [Fact]
    public async Task FileSessionBundleExporter_MatchesTheSharedBundleLayoutFixture()
    {
        var layoutPath = Path.Combine(RepositoryRoot(), "contract-fixtures", "session-bundle-layout.json");
        Assert.True(
            File.Exists(layoutPath),
            $"Missing contract fixture at {layoutPath}. It is committed at contract-fixtures/session-bundle-layout.json.");

        using var layout = JsonDocument.Parse(await File.ReadAllBytesAsync(layoutPath));
        var always = layout.RootElement.GetProperty("always").EnumerateArray().Select(entry => entry.GetString()!).ToArray();
        var whenExtracted = layout.RootElement.GetProperty("whenIssueExtractionHasRun").EnumerateArray().Select(entry => entry.GetString()!).ToArray();
        Assert.NotEmpty(always);
        Assert.NotEmpty(whenExtracted);

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);

        var withoutExtraction = await exporter.ExportAsync(
            ReviewSessionTestData.CreateCompletedSession(rootDirectory));
        foreach (var entry in always)
        {
            Assert.True(LayoutEntryExists(withoutExtraction, entry), $"{entry} is listed under always but is absent from the bundle.");
        }

        foreach (var entry in whenExtracted)
        {
            Assert.False(LayoutEntryExists(withoutExtraction, entry), $"{entry} must not be written when issue extraction has not run.");
        }

        var withExtraction = await exporter.ExportAsync(
            ReviewSessionTestData.CreateCompletedSession(
                rootDirectory,
                issueExtraction: ReviewSessionTestData.CreateIssueExtractionResult()));
        foreach (var entry in always.Concat(whenExtracted))
        {
            Assert.True(LayoutEntryExists(withExtraction, entry), $"{entry} is absent from a bundle exported after extraction ran.");
        }
    }

    [Fact]
    public async Task FileSessionBundleExporter_ManifestListsEveryFileWrittenInTheMacOrder()
    {
        var present = ReviewSessionTestData.CreateScreenshot(rootDirectory, "present-capture.png", elapsedSeconds: 4);
        var missing = ReviewSessionTestData.CreateScreenshot(rootDirectory, "missing-capture.png", elapsedSeconds: 9, writeFile: false);
        var session = ReviewSessionTestData.CreateCompletedSession(
            rootDirectory,
            issueExtraction: ReviewSessionTestData.CreateIssueExtractionResult(),
            screenshots: [present, missing]);

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        var manifestBytes = await File.ReadAllBytesAsync(Path.Combine(bundlePath, "manifest.json"));
        // Raw bytes on purpose. File.ReadAllText would silently consume a BOM, and a BOM is exactly the
        // defect this guards against: RFC 8259 §8.1 forbids one, macOS writes none, and
        // JsonDocument.Parse rejects it. (The class-wide fix at AtomicFileOperations is #1139.)
        Assert.False(
            manifestBytes.Length >= 3 && manifestBytes[0] == 0xEF && manifestBytes[1] == 0xBB && manifestBytes[2] == 0xBF,
            "manifest.json starts with a UTF-8 BOM.");
        using var manifest = JsonDocument.Parse(manifestBytes);
        var root = manifest.RootElement;

        // The exact key set macOS writes (SessionBundleManifest in TranscriptExporter.swift). A key
        // added on one platform only would break the "reads the same" promise, so this is exact.
        Assert.Equal(
            ["copiedScreenshotCount", "exportedFiles", "generatedAt", "missingScreenshots", "notes", "screenshotCount", "sessionID"],
            root.EnumerateObject().Select(property => property.Name).ToArray());

        var exportedFiles = root.GetProperty("exportedFiles").EnumerateArray().Select(entry => entry.GetString()!).ToArray();
        Assert.Equal(
            ["transcript.md", "summary.md", "screenshots/present-capture.png", "manifest.json"],
            exportedFiles);

        // exportedFiles must agree with what is actually on disk — a manifest that lists a file the
        // bundle does not contain, or omits one it does, is worse than no manifest.
        var onDisk = Directory.EnumerateFiles(bundlePath, "*", SearchOption.AllDirectories)
            .Select(path => Path.GetRelativePath(bundlePath, path).Replace('\\', '/'))
            .OrderBy(path => path, StringComparer.Ordinal)
            .ToArray();
        Assert.Equal(exportedFiles.OrderBy(path => path, StringComparer.Ordinal).ToArray(), onDisk);

        Assert.Equal(2, root.GetProperty("screenshotCount").GetInt32());
        Assert.Equal(1, root.GetProperty("copiedScreenshotCount").GetInt32());
        Assert.Equal(["missing-capture.png"], root.GetProperty("missingScreenshots").EnumerateArray().Select(entry => entry.GetString()!).ToArray());
        // macOS writes the session id as uuidString, which is uppercase, so a bundle
        // from either platform carries the same id.
        Assert.Equal(session.SessionId.ToString().ToUpperInvariant(), root.GetProperty("sessionID").GetString());
        Assert.True(DateTimeOffset.TryParse(root.GetProperty("generatedAt").GetString(), out _));
        Assert.Equal(2, root.GetProperty("notes").GetArrayLength());
    }

    /// <summary>
    /// macOS writes the session id as Foundation's uuidString, which is uppercase, so the
    /// Windows manifest has to carry the same id. The id here has letters in it on purpose: a
    /// session id made of digits alone would read the same in either case, so it would not
    /// notice a manifest that lowercased it.
    /// </summary>
    [Fact]
    public async Task FileSessionBundleExporter_ManifestSessionIdIsTheUppercaseFormMacOsWrites()
    {
        var session = ReviewSessionTestData.CreateCompletedSession(rootDirectory) with
        {
            SessionId = Guid.Parse("3f2504e0-4f89-41d3-9a0c-0305e82c3301"),
        };

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        using var manifest = JsonDocument.Parse(
            await File.ReadAllBytesAsync(Path.Combine(bundlePath, "manifest.json")));

        Assert.Equal("3F2504E0-4F89-41D3-9A0C-0305E82C3301", manifest.RootElement.GetProperty("sessionID").GetString());
    }

    /// <summary>
    /// The shared-fixture proof is a chain. TranscriptContractFixtureTests (Core) pins the builder
    /// string to contract-fixtures/transcript.golden.md under invariant culture and UTC. This test pins
    /// the bytes the exporter writes to that same builder string, encoded as UTF-8 with no BOM and no
    /// CRLF. The exporter localizes timestamps on purpose (DefaultTimestampOptions), so the on-disk
    /// file equals the golden only on a UTC, invariant-culture host; what must hold everywhere is that
    /// the file is exactly the builder output and nothing more — which is what the BOM broke.
    /// </summary>
    [Fact]
    public async Task FileSessionBundleExporter_ExportedTranscriptIsExactlyTheBuilderBytes()
    {
        var goldenPath = Path.Combine(RepositoryRoot(), "contract-fixtures", "transcript.golden.md");
        Assert.True(File.Exists(goldenPath), $"Missing contract fixture at {goldenPath}.");
        var goldenFirstLine = (await File.ReadAllLinesAsync(goldenPath))[0];

        // The exporter normalizes artifact paths under the sessions root and rejects empty ones, so
        // the canonical session gets a real directory here. The transcript never renders paths, so
        // the bytes are unaffected.
        var sessionDirectory = Path.Combine(storagePaths.SessionsDirectory, "canonical-contract-session");
        Directory.CreateDirectory(sessionDirectory);
        var session = CanonicalContractSession() with
        {
            SessionDirectory = sessionDirectory,
            AudioFilePath = Path.Combine(sessionDirectory, "session.wav"),
            MetadataFilePath = Path.Combine(sessionDirectory, "session.json"),
            TranscriptMarkdownFilePath = Path.Combine(sessionDirectory, "transcript.md"),
        };

        var exporter = new FileSessionBundleExporter(storagePaths, diagnostics);
        var bundlePath = await exporter.ExportAsync(session);
        var exported = await File.ReadAllBytesAsync(Path.Combine(bundlePath, "transcript.md"));

        var expected = new System.Text.UTF8Encoding(encoderShouldEmitUTF8Identifier: false)
            .GetBytes(CompletedSessionMarkdownBuilder.Build(session));
        Assert.Equal(expected, exported);
        Assert.DoesNotContain((byte)0x0D, exported);
        // And the file really is the shared contract shape, not merely self-consistent.
        Assert.StartsWith(goldenFirstLine + '\n', System.Text.Encoding.UTF8.GetString(exported), StringComparison.Ordinal);
    }

    /// <summary>
    /// The canonical session from contract-fixtures/README.md — the same field values
    /// TranscriptContractFixtureTests builds in BugNarrator.Core.Tests, which this project cannot
    /// reference. Session paths are filled in by the caller; the transcript never renders them.
    /// </summary>
    private static CompletedSession CanonicalContractSession()
    {
        var createdAt = DateTimeOffset.FromUnixTimeSeconds(1_773_759_600); // 2026-03-17T15:00:00Z

        return new CompletedSession(
            SessionId: Guid.Parse("00000000-0000-4000-8000-000000000001"),
            Title: "Checkout button clipped",
            CreatedAt: createdAt,
            RecordingStartedAt: createdAt,
            RecordingStoppedAt: createdAt.AddSeconds(120),
            SessionDirectory: string.Empty,
            AudioFilePath: string.Empty,
            MetadataFilePath: string.Empty,
            TranscriptMarkdownFilePath: string.Empty,
            TranscriptText: "The checkout button is clipped on the right at 1280 wide.",
            ReviewSummary: string.Empty,
            TranscriptionStatus: SessionTranscriptionStatus.Completed,
            TranscriptionModel: "whisper-1",
            LanguageHint: "en",
            Prompt: null,
            TranscriptionFailureMessage: null,
            IssueExtraction: null,
            Screenshots: [],
            TimelineMoments:
            [
                new SessionTimelineMoment(
                    MomentId: Guid.Parse("11111111-1111-4111-8111-111111111111"),
                    Kind: "marker",
                    CreatedAt: createdAt.AddSeconds(30),
                    ElapsedSeconds: 30,
                    Label: "Checkout button clipped",
                    RelatedScreenshotId: null)
                {
                    Note = "Right edge is cut off at 1280 wide.",
                },
            ]);
    }

    private static bool LayoutEntryExists(string bundlePath, string entry)
    {
        return entry.EndsWith('/')
            ? Directory.Exists(Path.Combine(bundlePath, entry.TrimEnd('/')))
            : File.Exists(Path.Combine(bundlePath, entry));
    }

    private static string RepositoryRoot([CallerFilePath] string sourceFilePath = "")
    {
        // <root>/windows/tests/BugNarrator.Windows.Tests/<this file>
        var directory = Path.GetDirectoryName(sourceFilePath)!;
        return Path.GetFullPath(Path.Combine(directory, "..", "..", ".."));
    }

    public void Dispose()
    {
        if (Directory.Exists(rootDirectory))
        {
            Directory.Delete(rootDirectory, recursive: true);
        }
    }

    private sealed class FakeWindowsAppSettingsStore : IWindowsAppSettingsStore
    {
        public ValueTask<WindowsAppSettings> LoadAsync(CancellationToken cancellationToken = default)
        {
            return ValueTask.FromResult(WindowsAppSettings.Default);
        }

        public ValueTask SaveAsync(WindowsAppSettings settings, CancellationToken cancellationToken = default)
        {
            return ValueTask.CompletedTask;
        }
    }

    [Fact]
    public async Task FileDebugBundleExporter_LeavesTheSessionTitleOutOfTheBundle()
    {
        var session = ReviewSessionTestData.CreateCompletedSession(rootDirectory);

        var exporter = new FileDebugBundleExporter(
            storagePaths,
            new FakeWindowsAppSettingsStore(),
            diagnostics);
        var bundlePath = await exporter.ExportAsync(session);

        foreach (var file in Directory.GetFiles(bundlePath, "*", SearchOption.AllDirectories))
        {
            var contents = await File.ReadAllTextAsync(file);
            Assert.DoesNotContain(session.Title, contents, StringComparison.Ordinal);
            Assert.DoesNotContain(session.TranscriptText, contents, StringComparison.Ordinal);
        }
    }
}
