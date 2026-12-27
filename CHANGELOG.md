# Changelog

## Unreleased

- [FIX] Exporting to GitHub and to Jira in the same run no longer drops the saved results of the other one. A dropped result lost its link, and sending that issue again after a restart could create a second copy in the tracker. Deleting the local data now also clears the export history of the running app (#1482).
- [FIX] When GitHub or Jira refuses an issue, the export receipt keeps that result instead of being deleted. Exporting it again first looks for the issue in the tracker, and a refusal that follows an unclear reply no longer hides that the issue may already exist. A rate limit or a timeout is not taken for a refusal (#1482).
- [FIX] When a transcript is ready but issue extraction failed, the session says so at the top, with a retry, also after the app is reopened. The note goes away once an extraction succeeds (#1481).
- [INTERNAL] A unit test takes a synthetic session from recording through review, an edited draft issue and export, and `docs/testing/review-rehearsal.md` walks a maintainer through the same steps without an AI provider or issue tracker (#1483).
- [FEATURE] The OpenAI key field now links to OpenAI's key page with the three steps to a key and the note that a ChatGPT subscription is not API use, and it shows what a 10-minute recording costs with the selected transcription model, read from that model's own OpenAI page (#1504).
