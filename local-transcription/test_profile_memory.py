"""The profiling script must keep the server's bearer token off every command line.

The token used to ride in curl's arguments, where any local process could read
it from `ps` for the length of the request, and `--token` put it in this
script's own arguments. These tests pin the file-based path.
"""

import contextlib
import io
import os
import stat
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import profile_memory  # noqa: E402 - the path above makes a direct run importable


class _CurlResult:
    returncode = 0
    stdout = "{}"
    stderr = ""


class TranscribeKeepsTheTokenOffTheCommandLine(unittest.TestCase):
    def _run(self, token):
        seen = {}

        def fake_run(command, **_kwargs):
            seen["command"] = list(command)
            for value in command:
                if value.startswith("@"):
                    seen["header_path"] = value[1:]
                    with open(value[1:], encoding="utf-8") as handle:
                        seen["header"] = handle.read()
                    seen["mode"] = stat.S_IMODE(os.stat(value[1:]).st_mode)
            return _CurlResult()

        with mock.patch.object(profile_memory.subprocess, "run", side_effect=fake_run):
            code, _tail = profile_memory.transcribe(
                "http://127.0.0.1:8422/v1/audio/transcriptions", "/tmp/recording.wav", token, 5
            )
        return code, seen

    def test_the_token_is_not_in_curls_arguments(self):
        token = "s3cr3t-" + "token"
        code, seen = self._run(token)
        self.assertEqual(code, 0)
        self.assertTrue(all(token not in value for value in seen["command"]), seen["command"])
        self.assertIn("header_path", seen, "curl must read the header from a file")
        self.assertEqual(seen["header"], f"Authorization: Bearer {token}\n")
        self.assertEqual(seen["mode"], 0o600)
        self.assertFalse(os.path.exists(seen["header_path"]), "the header file must be removed")

    def test_no_token_sends_no_authorization_header(self):
        _code, seen = self._run("")
        self.assertNotIn("-H", seen["command"])

    def test_a_multiline_token_is_refused(self):
        with mock.patch.object(profile_memory.subprocess, "run") as run:
            with self.assertRaises(ValueError):
                profile_memory.transcribe(
                    "http://127.0.0.1:8422/v1/audio/transcriptions", "/tmp/recording.wav", "a\nb", 5
                )
        run.assert_not_called()


class TokenOptionIsRefused(unittest.TestCase):
    def test_token_argument_is_rejected(self):
        stderr = io.StringIO()
        argv = ["profile_memory.py", "--token", "s3cr3t", "--server-pid", "1"]
        with mock.patch.object(sys, "argv", argv), contextlib.redirect_stderr(stderr):
            with self.assertRaises(SystemExit) as raised:
                profile_memory.main()
        self.assertEqual(raised.exception.code, 2)
        self.assertIn("--token-file", stderr.getvalue())

    def test_an_empty_token_argument_is_still_refused(self):
        stderr = io.StringIO()
        argv = ["profile_memory.py", "--token", "", "--server-pid", "1"]
        with mock.patch.object(sys, "argv", argv), contextlib.redirect_stderr(stderr):
            with self.assertRaises(SystemExit) as raised:
                profile_memory.main()
        self.assertEqual(raised.exception.code, 2)
        self.assertIn("--token-file", stderr.getvalue())

    def test_a_multiline_token_file_is_refused_before_any_work(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "token")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write("line-one\nline-two\n")
            stderr = io.StringIO()
            argv = ["profile_memory.py", "--server-pid", "1", "--token-file", path]
            with mock.patch.object(sys, "argv", argv), mock.patch.object(
                profile_memory, "write_synthetic_wav", side_effect=AssertionError("the recording must not be written")
            ), contextlib.redirect_stderr(stderr):
                code = profile_memory.main()
        self.assertEqual(code, 2)
        self.assertIn("single line", stderr.getvalue())

    def test_a_quoted_home_path_is_expanded(self):
        with tempfile.TemporaryDirectory() as folder:
            with open(os.path.join(folder, "token"), "w", encoding="utf-8") as handle:
                handle.write("from-file\n")
            captured = {}

            def fake_transcribe(_url, _wav_path, token, _timeout):
                captured["token"] = token
                return 0, ""

            argv = ["profile_memory.py", "--server-pid", "1", "--minutes", "0", "--token-file", "~/token"]
            with mock.patch.object(sys, "argv", argv), mock.patch.dict(os.environ, {"HOME": folder}), mock.patch.object(
                profile_memory, "transcribe", side_effect=fake_transcribe
            ), mock.patch.object(profile_memory.time, "sleep"), mock.patch.object(
                profile_memory, "resident_bytes", return_value=0
            ):
                code = profile_memory.main()
        self.assertEqual(code, 0)
        self.assertEqual(captured["token"], "from-file")


if __name__ == "__main__":
    unittest.main()
