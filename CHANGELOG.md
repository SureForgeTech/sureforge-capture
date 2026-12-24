# Changelog

## Unreleased

- [INTERNAL] The development setup guide uses the right folder name and lists every tool the validator needs, `scripts/validate.sh` names a missing PyYAML and passes with shellcheck 0.12, and `SECURITY.md` links to private vulnerability reporting.
- [INTERNAL] The session library lists unfinished recordings left by an interrupted run: whether the saved audio can still be transcribed, how many screenshots and markers were kept, and an explicit Retry that transcribes the audio, keeps the draft when it fails, and retires it on success (#1480).
- [INTERNAL] An in-progress recording now persists its draft (timeline markers and screenshot references) inside its artifacts directory, and a recovery helper reconstructs it after an interrupted run with whether its audio is still on disk; a failed retry keeps the draft (#1480).
- [INTERNAL] The effort-leak audit reports an unlinked draft pull request as a note instead of a failure; the rule is written in `AGENTS.md` (#1471).
- [INTERNAL] The local helper hint no longer says Update local helper is only for a newer signed helper: the button installs the latest compatible one whenever the helper is installed and stopped (#1474).
- [INTERNAL] The user manual and the detailed user guide each state what they are authoritative for, and the guide names both Update local helper and Update local server as the app shows them (#1470).
- [INTERNAL] The architecture overview's macOS sequence shows extracted issues and the summary as conditional on extraction, matching its Note (#1469).
