# Changelog

## Unreleased

- [FIX] The local transcription server no longer fails a recording whose last window is shorter than one analysis hop. A recording that ended just past a window boundary left a final window the model could not analyse, and the job answered a 500 that threw away the text it had already transcribed. That tail is folded into the previous window now, so the recording is transcribed and the audio at its end is kept.

- [FIX] The two platforms now write the same `transcript.md`. A marker time with a half second in it is rounded the same way on both - halves go away from zero - and the markers are written in the order they are stored instead of being sorted by their elapsed time. The shared contract fixture now carries a fractional marker that is stored out of elapsed order, so a renderer that rounds or sorts differently fails the comparison.

- [FIX] A confidence that lands on a half is now written the same way on both platforms. The Windows issue label rounds like the macOS one, and the macOS labels say which way they round instead of relying on the default.

- [FIX] The local transcription server refuses a WAV whose data ends in the middle of a sample with the error envelope the clients read, instead of answering a bare server error. A disk that is full when the upload's temporary file is created is answered in the same envelope.

- [FIX] The local transcription server started with `--host localhost` or with a wildcard address now signs its health-check proof over the address the desktop apps connect to, so the app accepts its own server instead of reporting it as a foreign listener.

- [FIX] The Xcode project sync check compares only the files git tracks. The check copied the committed project out of the working tree, so the files Xcode writes into the project there - xcuserdata, for one - counted as a difference and the check failed on an ordinary checkout. The committed side of the comparison holds the tracked files now and the generated side holds those files plus the ones XcodeGen writes, so a file that is not tracked counts on neither side while a committed change still fails the check.

- [FIX] The Xcode project sync check no longer fails on an empty directory. XcodeGen writes an empty xcshareddata directory into the project it generates, and git cannot hold an empty directory, so the check reported that directory as a difference and failed on a clone nobody had changed. An empty directory counts on neither side now, while a committed scheme, an added file and a changed file still fail the check.

- [FIX] The version bump keeps one changelog section per version. A version that is bumped again - a rebuilt release takes the next build number and keeps its marketing version - adds its entries to the section that version already has instead of writing a second section for the same release, and a bump of a released version that is not the newest one is refused before any file is written.

- [SECURITY] Diagnostics hide more kinds of secrets. The redactor covers every authorization header and the classic access-token form, and it leaves a commit hash and ordinary words alone.

- [SECURITY] A classic access token written under a JSON-quoted key ("apiKey": "...") is redacted on both platforms.

- [SECURITY] The session title is left out of the debug bundle. The Windows debug bundle carried the session title, which the app writes from what was said, so the bundle handed transcript text to support. The bundle now carries counts and labels only, like the macOS one.

- [FIX] The Windows issue extraction reads the numbers of a model reply the same way in every locale. A number the model wrote with a dot was read with the decimal separator of the machine, so the same reply stored different values in different countries.

- [FIX] A session index that names the same session twice no longer stops the app from starting. The newest record of a repeated id is kept, the duplicate is logged, and no session file is removed.

- [INTERNAL] The Windows issue-extraction test reads a highlight rectangle that fits inside the image, so the stored coordinates are the ones the model wrote. The coordinates are checked in three cultures.
