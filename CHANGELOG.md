# Changelog

## Unreleased

- [FIX] When a transcript is ready but issue extraction failed, the session says so at the top, with a retry, and a way to Settings when the AI provider rejected the key. It still says so after the app is reopened. The note goes away once an extraction succeeds (#1481).
- [INTERNAL] A unit test takes a synthetic session from recording through review, an edited draft issue and export, and `docs/testing/review-rehearsal.md` walks a maintainer through the same steps without an AI provider or issue tracker (#1483).
