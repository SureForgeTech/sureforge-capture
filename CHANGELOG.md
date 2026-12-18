# Changelog

## Unreleased

- [FIX] The macOS Parakeet helper decodes Capture recordings without a separately installed copy of ffmpeg.
- [INTERNAL] The docs site's links to the user guide and onboarding guide point at this repository rather than an older name, and the user manual names the Update local helper button as the app labels it and says that Update local server appears for a helper that needs an upgrade (#1469).
- [INTERNAL] The architecture overview describes the current repository layout, the native .NET 10 Windows port, and the per-monitor screenshot overlay. The parity row and the Windows validation notes say the 2026-12-15 overlay defects are fixed in code by #1458, with real-desktop evidence still required (#1133). The README and user manual describe the in-app Parakeet setup and its Apple silicon requirement (#1440), and the user manual says when the start shortcut keeps focus on the app being tested.
- [INTERNAL] The architecture overview has Mermaid diagrams of the system context, the macOS recording-to-review sequence, and the Windows screenshot selection flow, each checked against the code that implements it.
- [SECURITY] Keep detailed issue extraction preflight errors in the app and use a fixed summary in diagnostic logs.
- [FIX] Local Parakeet startup recovers from a verified orphaned helper. Updates keep the installed helper in place if Capture cannot safely stop the previous process.
