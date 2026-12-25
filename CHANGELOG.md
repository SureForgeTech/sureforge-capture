# Changelog

## Unreleased

- [FEATURE] Each extracted issue shows whether its export to GitHub or Jira is confirmed, not confirmed or refused, with a link to the tracker issue or what to do next, also after the app is reopened (#1482).
- [FIX] When GitHub or Jira refuses an issue, the export receipt keeps that result instead of being deleted. Exporting it again first looks for the issue in the tracker, and a refusal that follows an unclear reply no longer hides that the issue may already exist (#1482).
- [FIX] When a transcript is ready but issue extraction failed, the session says so at the top, with a retry, also after the app is reopened. The note goes away once an extraction succeeds (#1481).
