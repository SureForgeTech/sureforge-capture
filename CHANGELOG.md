# Changelog

## Unreleased

- [FIX] The Xcode project sync check no longer fails on an empty directory. XcodeGen writes an empty xcshareddata directory into the project it generates, and git cannot hold an empty directory, so the check reported that directory as a difference and failed on a clone nobody had changed. An empty directory counts on neither side now, while a committed scheme, an added file and a changed file still fail the check.

- [FIX] The version bump keeps one changelog section per version. A version that is bumped again - a rebuilt release takes the next build number and keeps its marketing version - adds its entries to the section that version already has instead of writing a second section for the same release, and a bump of a released version that is not the newest one is refused before any file is written.
