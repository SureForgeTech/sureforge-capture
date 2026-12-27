# Changelog

## Unreleased

- [FIX] When a transcript is ready but issue extraction failed, the session says so at the top, with a retry, also after the app is reopened. The note goes away once an extraction succeeds (#1481).
- [INTERNAL] A unit test takes a synthetic session from recording through review, an edited draft issue and export, and `docs/testing/review-rehearsal.md` walks a maintainer through the same steps without an AI provider or issue tracker (#1483).
- [FEATURE] The OpenAI key field now links to OpenAI's key page with the three steps to a key and the note that a ChatGPT subscription is not API use, and it shows what a 10-minute recording costs with the selected transcription model, read from that model's own OpenAI page (#1504).
