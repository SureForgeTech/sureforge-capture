# Changelog

## Unreleased

- [FIX] When a transcript is ready but issue extraction failed, the session says so at the top, with a retry, also after the app is reopened. The note goes away once an extraction succeeds (#1481).
- [INTERNAL] A unit test takes a synthetic session from recording through review, an edited draft issue and export, and `docs/testing/review-rehearsal.md` walks a maintainer through the same steps without an AI provider or issue tracker (#1483).
- [FIX] The welcome tour's provider step now offers "Free, on this Mac" and "Use my OpenAI key" before the link to the settings, and a failed issue extraction caused by a refused key leads to the AI provider settings instead of only a retry (#1504).
