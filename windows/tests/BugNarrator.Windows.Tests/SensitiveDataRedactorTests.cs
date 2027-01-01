using BugNarrator.Windows.Services.Diagnostics;
using System.Text;
using System.Text.RegularExpressions;
using Xunit;

namespace BugNarrator.Windows.Tests;

/// <summary>
/// The redactor is what a user reads when a debug bundle does not explain
/// what went wrong, so it has to leave ordinary prose alone. A Basic
/// credential is the base64 of "user:secret", so it is the decoded text that
/// tells a credential from a word.
/// </summary>
public sealed partial class SensitiveDataRedactorTests
{
    private const string RedactionToken = "[REDACTED]";

    private static string Credential(string plaintext) =>
        Convert.ToBase64String(Encoding.UTF8.GetBytes(plaintext));

    [Theory]
    [InlineData("Basic authentication failed")]
    [InlineData("Basic configuration missing")]
    [InlineData("Basic Only mode")]
    [InlineData("Basic troubleshooting notes")]
    [InlineData("Basic AccessToken expired")]
    [InlineData("Basic StoredTokenAtPath missing")]
    [InlineData("Basic executeTransaction failed")]
    public void ProseAfterBasicIsNotRedacted(string message)
    {
        Assert.Equal(message, SensitiveDataRedactor.Redact(message));
    }

    [Fact]
    public void ABasicCredentialIsRedacted()
    {
        var credential = Credential("agent:secret");

        var redacted = SensitiveDataRedactor.Redact($"Basic {credential}");

        Assert.DoesNotContain(credential, redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void ABasicCredentialWithPaddingIsRedacted()
    {
        // "ab:c" is three bytes, so its base64 carries padding.
        var credential = Credential("ab:c");

        var redacted = SensitiveDataRedactor.Redact($"Basic {credential}");

        Assert.DoesNotContain(credential, redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void ABasicCredentialFollowedByMoreBase64CharactersIsRedacted()
    {
        // A credential is often written next to more of the same alphabet.
        var credential = Credential("agent:secret");

        var redacted = SensitiveDataRedactor.Redact($"Basic {credential}XYZ");

        Assert.DoesNotContain(credential, redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void ABasicCredentialPrecededByOtherBase64CharactersIsRedacted()
    {
        // The same, with the extra characters in front of the credential.
        var credential = Credential("agent:secret");

        var redacted = SensitiveDataRedactor.Redact($"Basic XYZ{credential}");

        Assert.DoesNotContain(credential, redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void ABasicCredentialThatIsNotAsciiIsRedacted()
    {
        // A user name is not always written in ASCII, and the credential is
        // still a credential.
        var credential = Credential("usér:pass");

        var redacted = SensitiveDataRedactor.Redact($"Basic {credential}");

        Assert.DoesNotContain(credential, redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void ALongRunAfterBasicIsRedacted()
    {
        // A run this long is not a word, so it is data and is redacted whole.
        var run = new string('A', 600);

        var redacted = SensitiveDataRedactor.Redact($"Basic {run}");

        Assert.DoesNotContain(run, redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void TheRestOfTheMessageSurvivesTheRedaction()
    {
        var credential = Credential("agent:secret");

        var redacted = SensitiveDataRedactor.Redact($"Basic {credential} could not be verified");

        Assert.StartsWith($"Basic {RedactionToken}", redacted, StringComparison.Ordinal);
        Assert.EndsWith("could not be verified", redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void AnAuthorizationHeaderIsRedacted()
    {
        // The header is redacted as a whole, by the header rule and not by the
        // Basic rule: everything after the colon goes.
        var credential = Credential("agent:secret");

        var redacted = SensitiveDataRedactor.Redact($"Authorization: Basic {credential}");

        Assert.DoesNotContain(credential, redacted, StringComparison.Ordinal);
        Assert.Equal($"Authorization: {RedactionToken}", redacted);
    }

    [Fact]
    public void OtherSecretsAreStillRedacted()
    {
        Assert.Contains(RedactionToken, SensitiveDataRedactor.Redact("Bearer abcdefghijkl"), StringComparison.Ordinal);
        Assert.Contains(RedactionToken, SensitiveDataRedactor.Redact("sk-abcdefgh"), StringComparison.Ordinal);
        Assert.Contains(RedactionToken, SensitiveDataRedactor.Redact("ghp_abcdefghijkl"), StringComparison.Ordinal);
    }

    [Fact]
    public void AnAuthorizationHeaderIsRedactedWhateverSchemeItUses()
    {
        var redacted = SensitiveDataRedactor.Redact("Authorization: fixture-scheme-value");

        Assert.DoesNotContain("fixture-scheme-value", redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void AClassicAccessTokenIsRedactedNextToTheWordThatNamesIt()
    {
        var fixture = "0123456789abcdef0123456789abcdef01234567";

        var redacted = SensitiveDataRedactor.Redact($"githubToken={fixture}");

        Assert.DoesNotContain(fixture, redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void ACommitHashIsNotRedactedAsIfItWereAToken()
    {
        var commit = "0123456789abcdef0123456789abcdef01234567";

        Assert.Equal($"Deployed commit {commit}", SensitiveDataRedactor.Redact($"Deployed commit {commit}"));
    }

    [Fact]
    public void OrdinaryWordsStayReadable()
    {
        Assert.Equal("risk-adjusted and disk-cache", SensitiveDataRedactor.Redact("risk-adjusted and disk-cache"));
    }

    [Fact]
    public void AClassicAccessTokenUnderAJsonQuotedKeyIsRedacted()
    {
        var fixture = "0123456789abcdef0123456789abcdef01234567";

        var redacted = SensitiveDataRedactor.Redact($"\"apiKey\": \"{fixture}\"");

        Assert.DoesNotContain(fixture, redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void AnAuthorizationHeaderValueSeparatedByOtherWhitespaceIsRedacted()
    {
        // A header may be written with any whitespace after the colon, not
        // only a space or a tab.
        var redacted = SensitiveDataRedactor.Redact("authorization:\u00A0fixture-scheme-value");

        Assert.DoesNotContain("fixture-scheme-value", redacted, StringComparison.Ordinal);
        Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
    }

    [Fact]
    public void AnAuthorizationHeaderValueFoldedOntoTheNextLineIsRedacted()
    {
        // A header whose value is folded onto the next line still carries a
        // credential, and the line after it has to survive.
        var commit = "0123456789abcdef0123456789abcdef01234567";
        var messages = new[]
        {
            $"authorization:\n  custom-scheme secretvalue\nDeployed commit {commit}",
            $"authorization:\ncustom-scheme secretvalue\nDeployed commit {commit}"
        };

        foreach (var message in messages)
        {
            var redacted = SensitiveDataRedactor.Redact(message);

            Assert.DoesNotContain("custom-scheme secretvalue", redacted, StringComparison.Ordinal);
            Assert.Contains(RedactionToken, redacted, StringComparison.Ordinal);
            Assert.Contains($"Deployed commit {commit}", redacted, StringComparison.Ordinal);
        }
    }

    [Fact]
    public void AnEmptyAuthorizationHeaderDoesNotSwallowTheNextLine()
    {
        var commit = "0123456789abcdef0123456789abcdef01234567";
        var messages = new[]
        {
            $"authorization: \nDeployed commit {commit}",
            $"authorization:\nDeployed commit {commit}",
            $"authorization:\n  Deployed commit {commit}"
        };

        foreach (var message in messages)
        {
            Assert.Equal(message, SensitiveDataRedactor.Redact(message));
        }
    }

    [Fact]
    public void TheHeaderRuleStillHidesEveryValueTheBaseRuleHid()
    {
        var cases = new (string Text, string Value)[]
        {
            ("Authorization: fixture-scheme-value", "fixture-scheme-value"),
            ("authorization:fixture-scheme-value", "fixture-scheme-value"),
            ("authorization:\tfixture-scheme-value", "fixture-scheme-value"),
            ("authorization:\u00A0fixture-scheme-value", "fixture-scheme-value"),
            ("authorization : fixture-scheme-value", "fixture-scheme-value"),
            ("authorization:\n  custom-scheme secretvalue", "custom-scheme secretvalue"),
            ("authorization:\ncustom-scheme secretvalue", "custom-scheme secretvalue"),
            ("authorization:\r\n  custom-scheme secretvalue", "custom-scheme secretvalue")
        };

        foreach (var (text, value) in cases)
        {
            var baseOutput = BaseAuthorizationHeaderRegex().Replace(text, $"$1{RedactionToken}");
            if (baseOutput.Contains(value, StringComparison.Ordinal))
            {
                continue;
            }

            var redacted = SensitiveDataRedactor.Redact(text);
            Assert.False(
                redacted.Contains(value, StringComparison.Ordinal),
                $"the header rule let {value} through in {text}");
        }
    }

    // The header rule that shipped before this pull request, transcribed here
    // so the comparison is against the rule the base branch has. It hid the
    // value wherever it sat, including on the line after a header with no
    // value.
    [GeneratedRegex(@"(?im)(authorization\s*:\s*)([^\r\n]+)")]
    private static partial Regex BaseAuthorizationHeaderRegex();
}
