# Security

This is the canonical structured security document for BugNarrator. It complements the shorter top-level [SECURITY.md](../../SECURITY.md).

## Security Model

BugNarrator is a local desktop application with user-supplied credentials.

Primary security boundaries:

- local app runtime on macOS
- user-provided OpenAI, GitHub, and Jira credentials
- local session artifacts and diagnostics
- release signing, notarization, and publication workflow

## Secret Handling

BugNarrator must never store or expose secrets in source control, logs, or exported artifacts.

Current approach:

- OpenAI, GitHub, and Jira secrets are stored in macOS Keychain when available
- if secure storage is unavailable, credentials are kept in memory only for the active run
- debug bundle export excludes raw secrets
- logs must not include authorization headers, tokens, or API keys
- operational telemetry is local-only and redacted before persistence
- unclean-exit detection is stored as a local launch marker and never shipped remotely by default

## Windows Jira Transport

Windows refuses Jira exports to public plaintext HTTP endpoints both during
review preflight and in the request builder, before attaching Basic-auth
credentials. HTTPS and the existing local-endpoint exceptions (loopback,
private/link-local addresses and local hostnames) remain supported, matching
the AI endpoint policy. Those HTTP exceptions assume the local network is
trusted; they do not encrypt traffic. The default Jira client refuses redirects
rather than forwarding issue content to a different destination. Update the
configured base URL in Settings when Jira responds with a redirect.

## Stored Session Text

Windows session stores use AES-GCM envelopes with current-user DPAPI-wrapped
per-file keys by default, including retained draft notes. Older plaintext
sessions remain readable and upgrade on save; exported bundles are intentionally
plaintext. The exact protected files, media exclusions and account-recovery
limitations for each platform are listed in
[SECURITY.md](../../SECURITY.md#at-rest-encryption-and-recoverability).

## Permission Model

BugNarrator requests permissions only when required for the user action:

- microphone permission when starting a recording
- Screen Recording permission when capturing screenshots

BugNarrator does not require Accessibility permission for the core workflow.

## Current Security-Sensitive Areas

- release signing and notarization credentials
- secure secret storage and migration behavior
- remote API request handling
- debug bundle and diagnostic export safety
- issue export integrations

## Known Security And Reliability Risks

Tracked active risks include:

- Windows release and runtime security posture has not yet been validated on Windows hardware
- Docs-site build tooling (`site/`, a Docusaurus static generator) carries `npm audit` advisories
  with no available forward fix. These are accepted exceptions, recorded here per the release
  checklist, with the evidence and the trigger to revisit:
  - **`image-size` ≤ 2.0.2** (GHSA-w3rx-r6r6-pgpr, GHSA-5p2g-fcmc-qvqq): denial of service via
    infinite loop when parsing malformed ICNS/JXL/HEIF images. Exposure: build-time only, on
    images this repository controls; nothing from `image-size` ships in the generated site.
    2.0.2 is the newest version on the registry, so no upgrade exists. `npm audit` reports it as
    17 "high" findings because it counts once per `@docusaurus/*` package that transitively
    depends on it — it is one advisory. **Revisit when any `image-size` release above 2.0.2 appears.**
  - **`domutils` ≤ 4.0.2 and `parse5` 7.x** (Dependabot alerts 102 and 104 to 109, read 2026-12-25):
    denial of service, by CPU use or a call-stack overflow, on hostile HTML. The fixes exist only in
    `domutils` 4.1.0 and `parse5` 8.1.1, which are new major versions; Docusaurus 3.10.2 pulls in
    packages (`cheerio`, `css-select`, `hast-util-raw`, `renderkid`) that ask for the older ones.
    Exposure: build-time only, on pages this repository controls. Neither package is in the macOS
    app, the Windows app or the local server. **Revisit when Docusaurus moves to the fixed versions.**

The 1.1.0 release pins patched transitive versions of `qs` 6.16.0 and `joi` 17.13.8.
That clears the four corresponding Dependabot alerts without applying npm's unsafe
downgrade-based audit fix. The remaining audit output is the documented `image-size`
build-time exception above.

Track these in [GitHub Issues](https://github.com/SureForgeTech/sureforge-capture/issues). Use [docs/roadmap/roadmap.md](../roadmap/roadmap.md) only for historical roadmap context.

## Security Validation Expectations

When changing sensitive code paths, validate:

- no secret leakage in logs
- no secret leakage in debug bundles
- no secret leakage in local telemetry files
- permission gating remains explicit and least-privilege
- invalid credentials fail clearly and safely
- release artifacts retain required entitlements and signing identity

## Related Docs

- [Product Spec](../architecture/product-spec.md)
- [Top-Level Security Notes](../../SECURITY.md)
- [Testing Guide](../testing/testing.md)
- [Release Process](../release/release-process.md)
