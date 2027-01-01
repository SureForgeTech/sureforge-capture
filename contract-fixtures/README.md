# Contract fixtures

Artifacts that **both** the macOS and Windows implementations must produce
identically. Committed so parity is machine-checked instead of asserted twice
against two hand-typed literals.

## Why this exists

Before these fixtures, each platform asserted parity against its own retyped
string. Both suites were green while the implementations disagreed — the
mechanism behind the drift catalogued in #965.

A concrete example, found while building this (#1000). Windows'
`CompletedSessionMarkdownBuilder_MatchesMacTranscriptContract` pinned:

```
- Recorded: Mar 17, 2026 at 3:00:00 PM
```

for `2026-03-17T15:00:00Z`. macOS rendered the same instant as
`Mar 17, 2026 at 11:00:00 AM` on a developer machine in `America/New_York`,
because its formatter used the running machine's locale and timezone. The
Windows test was green against an output macOS produced nowhere outside UTC.

## Files

| File | What it is |
|---|---|
| `transcript.golden.md` | The exact `transcript.md` the canonical session must export |
| `summary.golden.md` | The shared `summary.md` subset both platforms emit identically today |
| `local-server-token.json` | The token file name, its path convention and the environment variable the local transcription server and both clients agree on |
| `plaintext-endpoint-hosts.json` | The hosts the two plaintext-endpoint classifiers have to agree about |
| `plaintext-endpoint-urls.json` | The URLs the two ports have to refuse in the same way |

## The plaintext-endpoint host table

`plaintext-endpoint-hosts.json` holds the hosts the macOS and Windows copies
of the plaintext-endpoint classifier have to agree about, and whether each
one is trusted — that is, whether the app may send a secret to it over
plaintext HTTP.

The two ports each have their own copy of the classifier, and a copy is a
copy that drifts: the macOS app read an IPv6 literal with a hex group longer
than four digits by truncating it, the Windows port read a host written as a
number in another notation after .NET had rewritten it, and the two ports
answered differently about the same URL. A secret that one port refuses and
the other trusts goes out in the clear on the port that trusts it.

Each row names why the answer is what it is, so a disagreement is a claim
about the rule rather than two different literals to re-type.

`plaintext-endpoint-urls.json` holds the layer above it: the URLs the two
ports have to refuse in the same way. The ports read the host out of a URL
differently — Foundation takes the brackets off whatever is in them, .NET
keeps them — so `http://[localhost]/` read as the reserved name on one
port and as a bracketed name on the other. The table is read by both test
suites through the refusal the user would see.

Each row names the host as it was written as well as the answer, because the
two layers can drift apart: a table of hosts alone cannot tell whether the
ports read the same host out of the same URL. Both ports read the host out
of the text the user wrote, so a URL Foundation cannot build a URL from —
`http://::1:8080/v1`, an address written without brackets — is judged too.
A port belongs to a name and not to an address, so an authority that carries
more than one colon is an address and the whole of it is the host.

The scheme is read out of the text as well, and the table says so: the app
trims the value of `/` at both ends before it builds the URL from it, so
`/http://example.com` is a plaintext URL to example.com and not a value the
app refuses to read. A leading slash in the value is therefore a row of its
own.

One kind of URL is deliberately not a row: a URL with no host, such as
`http:///v1`. Neither port acts on it — the macOS app falls back to the
default provider address and the Windows port refuses the value outright —
so the two ports have no common answer to pin, and a row would have to
record one of them as the truth.

## The canonical session

Fixed values so both platforms can build the same input:

| field | value |
|---|---|
| `id` | `00000000-0000-4000-8000-000000000001` |
| `createdAt` | `2026-03-17T15:00:00Z` (epoch `1773759600`) |
| `transcript` | `The checkout button is clipped on the right at 1280 wide.` |
| `duration` | `120` seconds |
| `model` | `whisper-1` |
| `languageHint` | `en` |
| `prompt` | none |
| marker 1 (stored first) | id `44444444-4444-4444-8444-444444444444`, index `1`, elapsed `58.5`, title `Payment form submitted`, note `The card field kept its focus.`, no screenshot |
| marker 2 | id `11111111-1111-4111-8111-111111111111`, index `2`, elapsed `30`, title `Checkout button clipped`, note `Right edge is cut off at 1280 wide.`, no screenshot |

The two markers are stored out of elapsed order on purpose: the first stored
marker has the later elapsed time, so the fixture fails if a renderer sorts the
markers by elapsed time instead of writing them in the order they are stored.
The half second in the first marker pins how a fractional elapsed time is
rounded - the two platforms have to write the same bytes.

### Additional values for `summary.golden.md`

| field | value |
|---|---|
| extraction summary | `The checkout button is clipped on the right at 1280 wide.` |
| guidance note | `Review before export.` |
| issue id | `22222222-2222-4222-8222-222222222222` |
| issue title | `Checkout button clipped` |
| issue category | `Bug` |
| issue severity | `High` |
| issue component | `Checkout` |
| issue section | `Opening Notes` |
| issue transcript time | `00:30` |
| issue confidence | `72%` |
| issue dedup hint | `checkout-button-clipped` |
| issue evidence | `The checkout button is clipped on the right at 1280 wide.` |
| Windows-only extra fields still present in the live renderer | `Selected For Export = No`, one reproduction step, `Note = Investigate responsive width handling.` |

## Timestamp rendering — read this before debugging a mismatch

The contract renders timestamps with **`en_US_POSIX` locale, `UTC` timezone,
and ASCII spaces**.

The ASCII part is not cosmetic. Apple's `Date.FormatStyle` separates the time
from `AM`/`PM` with **U+202F** (narrow no-break space); .NET's invariant
`ToString` uses ASCII `0x20`. The two render identically on screen and differ
in bytes, so a fixture that kept U+202F could never be matched by Windows and
the failure would look inexplicable. macOS normalizes U+202F and U+00A0 to
ASCII in this pinned rendering only — the user-facing export is unchanged.

If a comparison fails on a line that looks correct, check the bytes:

```bash
python3 -c "print([hex(b) for b in open('transcript.golden.md','rb').read()[:80]])"
```

## Regenerating

Only when the contract is intended to change:

```bash
TEST_RUNNER_BUGNARRATOR_UPDATE_CONTRACT_FIXTURES=1 \
  xcodebuild -project BugNarrator.xcodeproj -scheme BugNarrator \
  -destination 'platform=macOS' \
  -only-testing:BugNarratorTests/TranscriptContractFixtureTests test
```

A regenerated fixture means the Windows suite should fail until it is updated
to match. That failure is the feature.

For `summary.golden.md`, the macOS test regenerates the **shared subset** rather than the full
renderer output. That is deliberate: on 2026-08-25 the operator chose to pin only the fields both
platforms emit today, while leaving the richer Windows-only fields and the macOS-only section
grouping documented as intentional divergence instead of forcing either renderer to change here.

## Consuming from Windows

Wired up in #1003. `windows/tests/BugNarrator.Core.Tests/TranscriptContractFixtureTests.cs` builds
the canonical session from the table above, renders it with
`SessionTimeFormatter.InvariantTimestampOptions`, and byte-compares against this golden. It locates
the file from the test's `[CallerFilePath]`, mirroring how the macOS test uses `#filePath`, and it
fails loudly if the fixture is missing rather than skipping.

Both platforms now compare against this one file, so a renderer change on either side that the
fixture does not expect fails a build.

For `summary.golden.md`, both suites render the real `summary.md`, extract the shared fields, and
byte-compare that reduced document against the committed golden. The reducer is intentionally
strict: if a pinned field disappears, changes label, or moves into an unparseable shape, the test
fails rather than silently re-typing the new output.

### Line endings

`contract-fixtures/**` is pinned to `text eol=lf` in `.gitattributes`. Without it, `core.autocrlf=true`
checks the golden out as CRLF on Windows while the committed bytes are LF, and the byte comparison
fails on one machine while passing on another. The Windows test also asserts the loaded fixture
contains no `\r` and says so explicitly, because that failure otherwise looks impossible — the text
is identical on screen.

### What wiring this up found

Two real divergences in the Windows renderer, both fixed in the renderer rather than by editing the
fixture:

- marker notes were not rendered at all — `SessionTimelineMoment` had no note field, so the
  `— Right edge is cut off at 1280 wide.` in the golden could not be produced
- Windows appended a trailing newline that macOS does not emit

### Why `summary.golden.md` is a subset, not the whole file

As of 2026-08-25, the shared fixture pins:

- header title
- duration
- transcript model
- extraction summary
- guidance note
- shared per-issue fields: title, category, severity, component, section, transcript time,
  confidence, requires-review flag, summary, evidence, and dedup hint

It intentionally does **not** pin:

- `- Recorded:` because macOS `summaryMarkdownContent` still renders that line through
  machine-local `Date.formatted(...)` with no invariant injection point in this ticket's approved
  scope; the reducer still asserts that the line exists
- Windows-only `Selected For Export`, reproduction steps, and `Note`
- macOS-only category section grouping (`## Bug`, `## UX Issue`, etc.), including empty
  `None identified.` categories
- macOS-only related screenshot filename lines

Those unpinned fields are also called out in `docs/architecture/parity-matrix.md`, so the fixture
is narrowing the contract consciously rather than pretending the rest of the file matches.

## Local server token proof

`local-server-token.json` pins the shared token paths, headers and proof vector
for Python, Swift and C#. The proof is lowercase hexadecimal HMAC-SHA256, keyed
by the UTF-8 token, over the UTF-8 message `nonce + "\n" + authority`.
Authority is the lowercase host followed by an explicit `:port` (IPv6 hosts use
brackets). The server uses its configured `--host` and `--port`, never the
request's Host header. Clients use the host in the URL they connect to and its
explicit port, defaulting to 80 for HTTP and 443 for HTTPS. This prevents a
listener at a different authority from relaying a challenge to obtain a usable
proof. The challenge sends no bearer token.
