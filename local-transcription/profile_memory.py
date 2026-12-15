#!/usr/bin/env python3
"""Measure the local transcription server's resident memory on real hardware.

The memory bound for a long recording (#1229) is a property of the model and
the machine, so it has to be measured where the model runs: this script
generates a synthetic recording, sends it to a running local transcription
server, and reports the server's peak and post-job resident memory.

Usage on the target Mac, with the local server already running:

    python3 local-transcription/profile_memory.py --minutes 60 \
        --server-pid "$(pgrep -f bugnarrator-transcription | head -1)" \
        --token-file "~/Library/Application Support/BugNarrator/LocalTranscription/bugnarrator-transcription.token"

The token is read from that file (the path the server itself writes on
macOS) and handed to curl through a private header file, never on a command
line: a process's arguments can be read by every other local process for as
long as it runs.

The summary is printed and written as a markdown snippet ready to paste into
the documentation alongside the measured bound.
"""

import argparse
import contextlib
import os
import struct
import subprocess
import sys
import tempfile
import threading
import time
import wave

_SAMPLE_RATE = 16000
_PATTERN_SECONDS = 1
_PATTERN_AMPLITUDE = 3000


def _tone_pattern() -> bytes:
    half = _SAMPLE_RATE * _PATTERN_SECONDS // 2
    return struct.pack("<" + "h" * (half * 2), *([_PATTERN_AMPLITUDE] * half + [-_PATTERN_AMPLITUDE] * half))


def write_synthetic_wav(path: str, minutes: float) -> int:
    """Write `minutes` of a fixed tone pattern, one second per write, so the
    generator itself never holds the recording in memory. Returns the bytes."""
    pattern = _tone_pattern()
    total_seconds = int(minutes * 60)
    with wave.open(path, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(_SAMPLE_RATE)
        for _ in range(total_seconds):
            out.writeframes(pattern)
    return total_seconds * _SAMPLE_RATE * 2


def resident_bytes(pid: int) -> int:
    """The server process's current resident set, or 0 when it cannot be read."""
    try:
        # Fixed executable and separate argv values; no shell interprets them.
        # nosemgrep: security.semgrep.python.lang.security.audit.dangerous-subprocess-use-audit.dangerous-subprocess-use-audit
        result = subprocess.run(
            ["ps", "-o", "rss=", "-p", str(pid)],
            capture_output=True,
            text=True,
            timeout=5,
        )
        return int((result.stdout or "0").strip() or "0") * 1024
    except (OSError, ValueError, subprocess.SubprocessError):
        return 0


class ResidentSampler:
    """Samples a process's resident set until stopped."""

    def __init__(self, pid: int, interval: float):
        self.pid = pid
        self.interval = interval
        self.peak = 0
        self._stop = threading.Event()
        self._thread = threading.Thread(target=self._run, daemon=True)

    def _run(self) -> None:
        while not self._stop.is_set():
            self.peak = max(self.peak, resident_bytes(self.pid))
            self._stop.wait(self.interval)

    def __enter__(self) -> "ResidentSampler":
        self._thread.start()
        return self

    def __exit__(self, *_args) -> None:
        self._stop.set()
        self._thread.join(timeout=self.interval + 1)


def transcribe(url: str, wav_path: str, token: str, timeout: int) -> tuple:
    """POST the recording to the server with curl; returns (exit code, tail).

    The bearer token travels in a private header file that curl reads with
    `-H @file`, so it is never in curl's arguments, where any local process
    could read it from `ps` for the length of the request. An empty token
    sends no Authorization header at all.

    A run that is killed outright (SIGKILL, a power loss) cannot remove the
    header file. It is mode 0600, so only the user who could already read the
    token file can read it; remove it from the temporary directory by hand.
    """
    if "\n" in token or "\r" in token:
        raise ValueError("the bearer token must be a single line")
    command = [
        "curl",
        "-sS",
        "--max-time",
        str(timeout),
        "-X",
        "POST",
        url,
    ]
    header_path = ""
    if token:
        descriptor, header_path = tempfile.mkstemp(prefix="bugnarrator-auth-", suffix=".header")
        try:
            with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
                handle.write(f"Authorization: Bearer {token}\n")
        except BaseException:
            with contextlib.suppress(OSError):
                os.unlink(header_path)
            raise
        command += ["-H", f"@{header_path}"]
    command += [
        "-F",
        f"file=@{wav_path}",
        "-F",
        "response_format=verbose_json",
    ]
    try:
        # Fixed executable and separate argv values; no shell interprets the path.
        # nosemgrep: security.semgrep.python.lang.security.audit.dangerous-subprocess-use-audit.dangerous-subprocess-use-audit
        result = subprocess.run(command, capture_output=True, text=True, timeout=timeout + 30)
    finally:
        if header_path:
            with contextlib.suppress(OSError):
                os.unlink(header_path)
    return result.returncode, (result.stdout or result.stderr)[-2000:]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--minutes", type=float, default=60.0, help="synthetic recording length")
    parser.add_argument("--url", default="http://127.0.0.1:8422/v1/audio/transcriptions")
    parser.add_argument("--token", default=None, help=argparse.SUPPRESS)
    parser.add_argument("--token-file", default="", help="file carrying the bearer token")
    parser.add_argument("--server-pid", type=int, required=True, help="pid of the transcription server")
    parser.add_argument("--interval", type=float, default=0.5, help="resident-memory sampling interval")
    parser.add_argument("--settle-seconds", type=float, default=30.0, help="post-job wait before the last sample")
    parser.add_argument("--timeout", type=int, default=3600, help="request timeout in seconds")
    parser.add_argument("--out", default="", help="markdown snippet output file (default: stdout only)")
    args = parser.parse_args()

    if args.token is not None:
        parser.error(
            "--token would put the bearer token in this process's command line, where any "
            "local process can read it; pass --token-file instead"
        )
    token = ""
    if args.token_file:
        try:
            with open(os.path.expanduser(args.token_file), "r", encoding="utf-8") as handle:
                token = handle.read().strip()
        except OSError as error:
            print(f"cannot read the token file: {error}", file=sys.stderr)
            return 2
        if "\n" in token or "\r" in token:
            # Refused here, before the recording is written, and in the script's own
            # voice; transcribe() checks again for a caller that passes a token directly.
            print("the bearer token must be a single line", file=sys.stderr)
            return 2

    tmp = tempfile.NamedTemporaryFile(suffix=".wav", delete=False)
    tmp.close()
    wav_path = tmp.name
    try:
        written = write_synthetic_wav(wav_path, args.minutes)
        print(f"synthetic recording: {args.minutes:.0f} min, {written // (1024 * 1024)} MB")

        with ResidentSampler(args.server_pid, args.interval) as sampler:
            started = time.time()
            code, tail = transcribe(args.url, wav_path, token, args.timeout)
            elapsed = time.time() - started

        if code != 0:
            print(f"transcription failed (curl exit {code}):", file=sys.stderr)
            print(tail, file=sys.stderr)
            return 1
    finally:
        with contextlib.suppress(OSError):
            os.unlink(wav_path)

    time.sleep(args.settle_seconds)
    post = resident_bytes(args.server_pid)

    peak_mb = sampler.peak / (1024 * 1024)
    post_mb = post / (1024 * 1024)
    summary = (
        f"| {args.minutes:.0f} min synthetic | {elapsed:.0f}s | {peak_mb:.0f} MB | {post_mb:.0f} MB |"
    )
    print()
    print("| recording | wall time | peak resident | post-job resident |")
    print("|---|---|---|---|")
    print(summary)
    if args.out:
        with open(args.out, "a", encoding="utf-8") as handle:
            handle.write(summary + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
