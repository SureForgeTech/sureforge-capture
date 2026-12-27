# Changelog

## Unreleased

- [FEATURE] Each extracted issue shows whether its export to GitHub or Jira is confirmed, not confirmed or refused, or that you marked it as a duplicate afterwards, with a link to the tracker issue or what to do next, also after the app is reopened (#1482).
- [FIX] An issue that was already sent is also recognized when the repository's or project's ID became known only later, so sending it again does not create a second one. When earlier exports of an issue are still open, each of them is looked for in the tracker first (#1482).
- [FIX] Exporting to GitHub and to Jira in the same run no longer drops the saved results of the other one. A dropped result lost its link, and sending that issue again after a restart could create a second copy in the tracker. Deleting the local data now also clears the export history of the running app (#1482).
- [FIX] When GitHub or Jira refuses an issue, the export receipt keeps that result instead of being deleted. Exporting it again first looks for the issue in the tracker, and a refusal that follows an unclear reply no longer hides that the issue may already exist. A rate limit or a timeout is not taken for a refusal. When GitHub cannot finish that search, the export stops instead of risking a second issue (#1482).
- [FIX] When a transcript is ready but issue extraction failed, the session says so at the top, with a retry, also after the app is reopened. The note goes away once an extraction succeeds (#1481).
- [INTERNAL] A unit test takes a synthetic session from recording through review, an edited draft issue and export, and `docs/testing/review-rehearsal.md` walks a maintainer through the same steps without an AI provider or issue tracker (#1483).
- [FEATURE] The OpenAI key field now links to OpenAI's key page with the three steps to a key and the note that a ChatGPT subscription is not API use, and it shows what a 10-minute recording costs with the selected transcription model, read from that model's own OpenAI page (#1504).
- [FIX] The welcome tour's provider step now offers "Free, on this Mac" and "Use my OpenAI key" before the link to the settings, and a failed issue extraction caused by a refused key leads to the AI provider settings instead of only a retry (#1504).
- [FIX] The AI provider setup no longer tells a Local-Compatible endpoint that it charges the account and no longer shows OpenAI's prices for another provider, and a provider that refuses a request is reported as a refusal with what to check instead of as a wrong key (#1504).
