"""
BugNarrator Local Transcription Server

OpenAI-compatible /v1/audio/transcriptions endpoint powered by parakeet-mlx on
macOS and by onnx-asr (ONNX Runtime, CPU) everywhere else. Designed to be a
drop-in replacement for api.openai.com when BugNarrator is configured with the
Local (Parakeet) provider. The HTTP protocol, model aliases, chunking, and the
failure message are identical on every platform; only the inference backend
differs (docs/architecture/windows-local-transcription.md).

Usage:
    python server.py [--port 8422] [--model mlx-community/parakeet-tdt-0.6b-v3]

The server loads the model lazily on first request and keeps it warm for
subsequent transcriptions.
"""

import argparse
import asyncio
import contextlib
import errno
from concurrent.futures import ThreadPoolExecutor
import hashlib
import hmac
import logging
import os
import platform
import secrets
import shutil
import signal
import subprocess
import sys
import tempfile
import struct
import threading
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Annotated, Optional

import uvicorn
from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, Request, UploadFile
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
)
logger = logging.getLogger("bugnarrator-transcription")

app = FastAPI(
    title="BugNarrator Local Transcription Server",
    # FastAPI registers the interactive documentation and the schema it
    # renders as plain routes that no dependency covers, so they answer
    # without the bearer token. Nothing a client of this server needs lives
    # in them, so they are switched off rather than left open.
    docs_url=None,
    redoc_url=None,
    openapi_url=None,
)


@app.exception_handler(HTTPException)
@app.exception_handler(StarletteHTTPException)
async def _error_envelope(_request: Request, error: StarletteHTTPException) -> JSONResponse:
    """Render an HTTP error in the envelope the shipped clients read.

    FastAPI's own body for an HTTP error is {"detail": ...}. Both clients
    read {"error": {"message": ...}} and fall back to a status-derived
    message when they cannot find one, so the actionable message - "the
    upload exceeds the limit" - would be lost.

    Registered for FastAPI's own HTTPException and for Starlette's, which
    is the class Starlette raises for a route that does not exist (404) or
    a method the route does not accept (405). FastAPI's class is a
    subclass of Starlette's and the lookup walks the class hierarchy, so
    both are registered to make sure neither framework default wins.
    """
    return JSONResponse(
        status_code=error.status_code,
        content={"error": {"message": str(error.detail), "type": "invalid_request_error"}},
        headers=error.headers,
    )


@app.exception_handler(RequestValidationError)
async def _validation_error_envelope(
    _request: Request, _error: RequestValidationError
) -> JSONResponse:
    """Render a request the server cannot parse in the same envelope.

    FastAPI answers a body that is not the multipart upload it expects -
    a truncated upload, the wrong content type - with {"detail": [...]}.
    Both clients read {"error": {"message": ...}}, so the reason would be
    lost there too. The message is one of the server's own: the validation
    detail describes the caller's own request, and neither client can read
    a list of field errors anyway.
    """
    return JSONResponse(
        status_code=422,
        content={
            "error": {
                "message": "The request is not a valid upload.",
                "type": "invalid_request_error",
            }
        },
    )

# The header a client sends when it asks the server to prove that it is the
# server, and the header the answer carries. The client sends a fresh random
# nonce; the server answers with an HMAC of it and its bound authority,
# keyed by the token the two sides share. A listener that answers on the
# port but cannot read the token
# cannot produce the proof, so it cannot pass for the server - and the client
# has not handed it the token either, because the challenge carries none.
CHALLENGE_HEADER = "X-BugNarrator-Nonce"
PROOF_HEADER = "X-BugNarrator-Proof"

_model = None
_model_name = None
_canonical_model_name = "mlx-community/parakeet-tdt-0.6b-v3"
_model_aliases = {
    "parakeet-tdt-0.6b-v3",
    "parakeet",
    "whisper-1",
}
_default_model_name = _canonical_model_name
# The managed Mac helper uses the same Hub cache as previous releases.
_MANAGED_REVISION = "ed2b7e8c15f9aaa0b5772e2efb986255eaef7e15"
_MANAGED_FILES = (
    ("config.json", 244093, "f320f1292511f34ec47f513755fe20fd01dbfc09a925d42730e66059a6e1ef4c"),
    ("model.safetensors", 2508288736, "05e01c7f396c298cf7d23f61da7b504adeab698f0aaeafd9c82d198625464592"),
)
_model_install = None

# Inference backend: MLX exists only on Apple Silicon; the same NVIDIA weights run through
# ONNX Runtime elsewhere. The request-facing model id stays the MLX name on every platform
# so aliases and settings never differ; the ONNX backend maps it at load time.
def _select_backend() -> str:
    # Intel Macs have no MLX and take the ONNX path like Windows.
    return "mlx" if sys.platform == "darwin" and platform.machine() == "arm64" else "onnx"


_backend = _select_backend()
_onnx_canonical_model_name = "nemo-parakeet-tdt-0.6b-v3"
_onnx_model_names = {
    _canonical_model_name: _onnx_canonical_model_name,
    "nvidia/parakeet-tdt-0.6b-v3": _onnx_canonical_model_name,
    "parakeet-tdt-0.6b-v3": _onnx_canonical_model_name,
}
_onnx_quantization = os.environ.get("BUGNARRATOR_ONNX_QUANTIZATION") or None
_inference_executor = ThreadPoolExecutor(
    max_workers=1,
    thread_name_prefix="bugnarrator-parakeet",
)
_chunk_duration_seconds = 120
# ffmpeg is given a start offset and a duration, not the whole recording,
# so it cannot legitimately take longer than the window is long. The window is
# a length of media, not of wall clock: the format whitelist covers video
# containers, and a video-bearing window decodes slower than its duration on
# a loaded machine, so the timeout carries headroom over the window length.
# Without a timeout a wedged ffmpeg holds the single inference worker forever
# and takes the local provider down with it, and the temp file it was writing
# is never unlinked.
_ffmpeg_timeout_seconds = 300
_upload_piece_bytes = 1024 * 1024
_transcription_failure_message = (
    # The detail goes to the server's own output: on Windows that is
    # server.stderr.log in the install directory, and a server the user
    # started by hand writes it to the terminal. The message must not promise
    # a log file the user cannot open.
    "Local transcription failed. The details are in the local transcription server's output."
)

# The server is reachable by every process on the machine, so every route
# requires a bearer token that only the desktop app knows (#1270). The one
# exception is the health check's proof challenge, which carries a nonce
# instead of the token. The token lives in a per-user file so an app that
# started the server and an app that found one already running agree on it.
TOKEN_FILE_NAME = "bugnarrator-transcription.token"
TOKEN_ENVIRONMENT_VARIABLE = "BUGNARRATOR_TRANSCRIPTION_TOKEN"
DEFAULT_MAX_UPLOAD_BYTES = 512 * 1024 * 1024

# A configurable resident-memory ceiling for transcription work (#1229), enforced
# on the MLX backend: the window shrinks while the process is over the ceiling,
# down to a floor of _min_window_seconds, instead of driving a small machine
# into swap; a job that starts with the process already over the ceiling is
# refused with a clear error. The floor is not an error: the job keeps going at
# the smallest window. The ONNX backend transcribes in fixed windows and does
# not enforce the ceiling; main() warns when one is set there. 0 disables it.
DEFAULT_MAX_MEMORY_MB = 0
_min_window_seconds = 15.0

_auth_token: Optional[str] = None
_auth_authority = "127.0.0.1:8422"
_max_upload_bytes = DEFAULT_MAX_UPLOAD_BYTES
_max_memory_bytes = 0
# not_loaded | loading | loaded | failed. The health check reports it, so a
# client can tell "the server is still starting" from "the server cannot
# load its model".
_model_load_state = "not_loaded"
_model_load_error: Optional[str] = None
_model_lock = threading.Lock()


def default_token_file() -> Path:
    """The per-user file that carries the token between the server and the app.

    The path follows the same convention as the managed server install, so the
    token sits next to the executable it belongs to on both platforms. The
    contract fixture pins it; the desktop ports compute the same path.
    """
    if sys.platform == "win32":
        base = os.environ.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Local")
        return Path(base) / "BugNarrator" / "LocalTranscription" / TOKEN_FILE_NAME
    return (
        Path.home()
        / "Library"
        / "Application Support"
        / "BugNarrator"
        / "LocalTranscription"
        / TOKEN_FILE_NAME
    )


def read_token_file(path: Path) -> Optional[str]:
    """The token stored in `path`, or None when there is no usable token."""
    try:
        value = path.read_text(encoding="utf-8").strip()
    except OSError:
        return None
    return value or None


def write_token_file(path: Path, token: str) -> None:
    """Store `token` in `path`, protected so that only its owner can read it.

    The token is written to a temporary file next to it and moved into place
    in one step. That way a reader never sees a missing or an empty token
    file, the token never sits in a file anyone else can read, and a failure
    never leaves an empty file where the token was.

    On POSIX the temporary file is created with mode 0600. Windows has no
    POSIX permission bits: there `os.chmod` only toggles the read-only
    attribute, and the file's access is decided by the access control list
    it inherits from the directory it is created in.
    """
    path.parent.mkdir(parents=True, exist_ok=True)
    staging = None
    descriptor = -1
    temporary = None
    try:
        if sys.platform == "darwin":
            # Secure an empty directory before any token file exists. Removing
            # a file ACL cannot revoke a handle opened before the ACL was cleared.
            staging = tempfile.mkdtemp(dir=path.parent, prefix=f".{path.name}.")
            try:
                # Fixed system executable and separate argv; no shell or token argument.
                # nosemgrep: security.semgrep.python.lang.security.audit.dangerous-subprocess-use-audit.dangerous-subprocess-use-audit
                subprocess.run(
                    ["/bin/chmod", "-N", staging], check=True,
                    capture_output=True, env=_child_environment(),
                )
            except subprocess.CalledProcessError as error:
                raise OSError("Could not secure the server token directory") from error
        descriptor, temporary = tempfile.mkstemp(
            dir=staging or path.parent, prefix=f".{path.name}.", suffix=".tmp"
        )
        os.chmod(temporary, 0o600)
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            descriptor = -1
            handle.write(token)
        os.replace(temporary, path)
    finally:
        if descriptor >= 0:
            os.close(descriptor)
        if temporary is not None:
            with contextlib.suppress(OSError):
                os.unlink(temporary)
        if staging is not None:
            with contextlib.suppress(OSError):
                os.rmdir(staging)


def resolve_auth_token(
    token_file: Optional[Path] = None,
    explicit_token: Optional[str] = None,
    environment_token: Optional[str] = None,
) -> str:
    """Work out the token this server runs with, and record it.

    The explicit token wins, then the environment, then a token already on
    disk, and only then a fresh random one. The result is always written back
    to the token file so a client that reads the file and a client that was
    handed the token directly agree.
    """
    path = token_file or default_token_file()
    candidates = (explicit_token, environment_token, read_token_file(path))
    token = next((value.strip() for value in candidates if value and value.strip()), None)
    if token is None:
        # A token nobody else can find is a server nobody can talk to: the
        # client reads it from the file, so a file that cannot be written
        # leaves the local provider dead. Fail here rather than run with a
        # token no client will ever present.
        token = secrets.token_urlsafe(32)
        write_token_file(path, token)
        return token
    try:
        write_token_file(path, token)
    except OSError:
        # The client was handed this token directly, so an unwritable file
        # does not stop the server: it still refuses every request that does
        # not carry the token (the health check's proof challenge excepted).
        logger.warning(f"Could not write the server token to {path}")
    return token


def _authorization_failure(authorization: Optional[str]) -> Optional[tuple]:
    """Why an Authorization header is not acceptable, or None when it is.

    The comparison is constant-time. It compares bytes rather than `str`
    values: `hmac.compare_digest` refuses to compare two strings that carry
    non-ASCII characters, and the header is attacker-controlled, so a
    non-ASCII token has to be refused with a 401 rather than crash the
    request with a 500.
    """
    if not _auth_token:
        return (503, "The server token is not configured")
    if not authorization:
        return (401, "Missing Authorization header")
    # The scheme is case-insensitive (RFC 7235), so `bearer` is as good as
    # `Bearer`. The token itself is compared as it was given.
    scheme, separator, presented = authorization.partition(" ")
    if separator != " " or scheme.lower() != "bearer":
        return (401, "Invalid Authorization header")
    if not hmac.compare_digest(presented.encode("utf-8"), _auth_token.encode("utf-8")):
        return (401, "Invalid bearer token")
    return None


def proof_for_nonce(nonce: str) -> str:
    """The proof that this process knows the token.

    It is an HMAC of nonce + newline + the configured bind authority, keyed
    by the token. A relay on another authority cannot reuse this proof.
    """
    return hmac.new(
        _auth_token.encode("utf-8"),
        f"{nonce}\n{_auth_authority}".encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()


def require_bearer_token(authorization: Optional[str] = Header(None)) -> None:
    """Reject every request that does not carry the server's bearer token.

    Without this, any process on the machine could drive the model or, worse,
    receive the user's microphone audio. The health check's proof challenge is
    the one exception, and it does not use this dependency.
    """
    failure = _authorization_failure(authorization)
    if failure is not None:
        raise HTTPException(status_code=failure[0], detail=failure[1])


def configure_auth(
    token: str, max_upload_bytes: int = DEFAULT_MAX_UPLOAD_BYTES,
    authority: str = "127.0.0.1:8422",
) -> None:
    """Install the token, configured bind authority, and upload ceiling."""
    global _auth_token, _max_upload_bytes, _auth_authority
    _auth_token = token
    _auth_authority = authority.lower()
    _max_upload_bytes = max_upload_bytes


# The hosts that name this machine's loopback interface under another name.
_LOOPBACK_AUTHORITY_HOSTS = {"localhost", "127.0.0.1", "0.0.0.0", "::"}


def proof_authority_for(host: str, port: int) -> str:
    """The authority the health check's proof is bound to.

    The desktop apps connect to 127.0.0.1 and expect the proof over
    "127.0.0.1:<port>". A server started with "--host localhost", or with a
    wildcard address, binds an address the app can reach but signs its proof
    over a name the app never uses, so the app reports its own server as a
    foreign listener with nothing pointing at the cause. A loopback alias and
    a wildcard address are this machine, so the proof is bound to the address
    the apps connect to. Any other host keeps its own name.
    """
    name = host.strip().lower()
    if name.startswith("[") and name.endswith("]"):
        name = name[1:-1]
    if name in _LOOPBACK_AUTHORITY_HOSTS:
        return f"127.0.0.1:{port}"
    return f"{host}:{port}"


def _reject_oversized_upload(request: Request) -> None:
    """Refuse an upload whose declared length is already over the limit.

    The length is a hint, not a promise, so the streaming loop enforces the
    same ceiling. This check exists to reject an oversized upload before any
    of it is written to disk.
    """
    declared = request.headers.get("content-length")
    if declared is None:
        return
    try:
        declared_bytes = int(declared)
    except ValueError:
        return
    if declared_bytes > _max_upload_bytes:
        raise HTTPException(
            status_code=413,
            detail=f"The upload exceeds the {_max_upload_bytes} byte limit",
        )


def _upload_too_large_detail(limit: int) -> str:
    return f"The upload exceeds the {limit} byte limit"


def _scope_header(scope, name: bytes) -> Optional[str]:
    """Read one header out of an ASGI scope."""
    for key, value in scope.get("headers", []):
        if key.lower() == name:
            return value.decode("latin-1")
    return None


def _is_challenge(scope) -> bool:
    """Whether the request asks the server to prove that it is the server.

    A challenge is a health request that carries a nonce and no usable
    token. It carries no token of its own, so nothing secret leaves the
    client before the peer has proved it knows the token.
    """
    if scope.get("path") != "/health":
        return False
    nonce = _scope_header(scope, b"x-bugnarrator-nonce")
    return bool(nonce and nonce.strip())


def _capped_receive(receive, limit: int):
    """A receive channel that refuses to deliver more than `limit` bytes.

    A request that declares no length is still bounded: the body is refused
    as soon as it exceeds the ceiling, so it never reaches the spooled
    temporary file the multipart parser writes to.
    """
    delivered = 0

    async def capped():
        nonlocal delivered
        message = await receive()
        if message["type"] == "http.request":
            delivered += len(message.get("body", b""))
            if delivered > limit:
                raise HTTPException(status_code=413, detail=_upload_too_large_detail(limit))
        return message

    return capped


class _BearerTokenMiddleware:
    """Refuse a request before its body is read.

    FastAPI parses a multipart body before it solves the route's
    dependencies, so a check that lives in a dependency runs only after the
    body has been spooled to disk. An unauthenticated caller could therefore
    make the server write an unbounded amount of data to its temporary
    directory before it was refused — and a web page the user visits could
    make that call cross-origin, because `multipart/form-data` is a
    CORS-safelisted content type.

    This middleware sits in front of the router. It reads the headers, so
    the body is never touched when the request is refused, and it caps how
    many bytes the body may deliver when the request is accepted.
    """

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        failure = _authorization_failure(_scope_header(scope, b"authorization"))
        if failure is not None and not _is_challenge(scope):
            await self._respond(scope, receive, send, failure[0], failure[1])
            return

        limit = _max_upload_bytes
        declared = _scope_header(scope, b"content-length")
        if declared is not None:
            try:
                declared_bytes = int(declared)
            except ValueError:
                declared_bytes = None
            if declared_bytes is not None and declared_bytes > limit:
                await self._respond(scope, receive, send, 413, _upload_too_large_detail(limit))
                return

        await self.app(scope, _capped_receive(receive, limit), send)

    @staticmethod
    async def _respond(scope, receive, send, status: int, detail: str) -> None:
        # The same envelope the app-level handler renders: the clients read
        # {"error": {"message": ...}} and fall back to the bare status text when
        # they cannot find one, so a bare "detail" would lose the actionable
        # message - "the upload exceeds the limit".
        response = JSONResponse(
            {"error": {"message": detail, "type": "invalid_request_error"}},
            status_code=status,
        )
        await response(scope, receive, send)


app.add_middleware(_BearerTokenMiddleware)


class _SignalPreservingServer(uvicorn.Server):
    """Keep process handlers installed while pinned Uvicorn 0.47 serves."""

    @contextlib.contextmanager
    def capture_signals(self):
        yield


class MemoryCeilingError(RuntimeError):
    """The process is already over its memory ceiling when the job starts, so
    no window size can bring it under; the job is refused with a clear message
    instead of growing into swap. Once a job has started, each next window is
    sized from the resident memory measured after the previous one: while the
    process is over the ceiling the window shrinks, down to a floor, and the
    job keeps going; no error is raised at the floor."""


def _memory_ceiling_message() -> str:
    """The ceiling refusal text, built from the operator's own configuration
    and literals — never from exception internals. The same words are logged
    and returned to the client (#1229)."""
    return (
        f"The server is over its {_max_memory_bytes // (1024 * 1024)} MB memory limit. "
        "Raise --max-memory-mb or use a machine with more memory."
    )


def configure_memory_ceiling(max_memory_mb: int) -> None:
    global _max_memory_bytes
    _max_memory_bytes = max(0, int(max_memory_mb)) * 1024 * 1024


def _warn_if_memory_ceiling_is_inert(max_memory_mb: int) -> bool:
    """Warn when a memory ceiling is set on a backend that does not enforce one.

    Only the MLX path reads the ceiling; the ONNX path transcribes in fixed
    windows, so a ceiling set there would look active and do nothing.
    """
    if max_memory_mb <= 0 or _backend == "mlx":
        return False
    logger.warning(
        "--max-memory-mb has no effect on the %s backend: its transcription window is fixed at %s seconds",
        _backend,
        _chunk_duration_seconds,
    )
    return True


def _resident_bytes() -> int:
    """The process's current resident set, or 0 when it cannot be read."""
    try:
        with open("/proc/self/statm", "r", encoding="ascii") as handle:
            return int(handle.read().split()[1]) * os.sysconf("SC_PAGE_SIZE")
    except (OSError, ValueError, IndexError):
        pass
    try:
        result = subprocess.run(
            ["ps", "-o", "rss=", "-p", str(os.getpid())],
            capture_output=True,
            text=True,
            timeout=5,
            # The environment is scrubbed like every other child's: `ps eww`
            # prints the environments of owned processes, so the token must
            # not ride along even to this child.
            env=_child_environment(),
        )
        return int((result.stdout or "0").strip() or "0") * 1024
    except (OSError, ValueError, subprocess.SubprocessError):
        # A silent 0 would fail the ceiling open; say so.
        logger.warning("Could not read the server's resident memory; the memory ceiling is not enforced for this check")
        return 0


def _window_seconds_under_ceiling(window_seconds: float, resident: int) -> float:
    """The next window's size under the memory ceiling: smaller while the
    process is over the limit, floored at the smallest window (#1229). A job
    whose baseline already busts the ceiling is refused at the door instead;
    see `_transcribe_mlx`."""
    if _max_memory_bytes <= 0 or resident <= _max_memory_bytes:
        return window_seconds
    return max(_min_window_seconds, window_seconds / 2)


def configure_default_model(model_name: str):
    """Set the server-wide default model used for lazy-loaded requests."""
    global _default_model_name
    value = model_name.strip()
    _default_model_name = (
        _canonical_model_name
        if not value or value in _model_aliases
        else value
    )


class ModelDiskSpaceError(Exception):
    """The cache volume cannot hold the remaining model download."""


def _model_file_matches(path: Path, size: int, digest: str) -> bool:
    if path.stat().st_size != size:
        return False
    with path.open("rb") as model_file:
        return hashlib.file_digest(model_file, "sha256").hexdigest() == digest


def _download_managed_model_file(filename, partial, size, on_progress):
    import httpx

    # HTTP request logs include the CDN's temporary download URLs.
    logging.getLogger("httpx").setLevel(logging.WARNING)
    existing = partial.stat().st_size if partial.is_file() else 0
    received = existing
    if received == size:
        return
    if received > size:
        partial.unlink()
        existing = received = 0
    if shutil.disk_usage(partial.parent).free < size - received:
        raise ModelDiskSpaceError

    on_progress(received)
    url = f"https://huggingface.co/{_canonical_model_name}/resolve/{_MANAGED_REVISION}/{filename}"
    headers = {"Accept-Encoding": "identity"}
    if received:
        headers["Range"] = f"bytes={received}-"
    with httpx.stream("GET", url, headers=headers, follow_redirects=True, timeout=30) as response:
        if response.status_code == 206 and received:
            if response.headers.get("Content-Range") != f"bytes {received}-{size - 1}/{size}":
                raise ValueError("Invalid model download range")
            mode = "ab"
        elif response.status_code == 200:
            mode = "wb"
            received = 0
            if shutil.disk_usage(partial.parent).free + existing < size:
                raise ModelDiskSpaceError
        else:
            raise ValueError("Unexpected model download response")

        initial = received
        started = time.monotonic()
        with partial.open(mode) as target:
            for chunk in response.iter_raw(chunk_size=1024 * 1024):
                received += len(chunk)
                if received > size:
                    raise ValueError("Model download exceeded its expected size")
                target.write(chunk)
                elapsed = time.monotonic() - started
                rate = int((received - initial) / elapsed) if elapsed >= 0.5 else 0
                on_progress(received, rate)
    if received != size:
        raise OSError("Model download was interrupted")


def _verified_managed_snapshot() -> Path:
    from filelock import FileLock
    from huggingface_hub import constants, try_to_load_from_cache

    total = sum(size for _, size, _ in _MANAGED_FILES)
    completed = 0
    cache = Path(constants.HF_HUB_CACHE) / "sureforge-parakeet" / _MANAGED_REVISION
    cache.mkdir(parents=True, exist_ok=True)

    def publish(stage: str, received: int, rate: int = 0) -> None:
        global _model_install
        # Only fixed stages and numeric transfer data go on the public health route.
        _model_install = {
            "stage": stage,
            "received_bytes": received,
            "total_bytes": total,
            "bytes_per_second": rate,
        }

    def show_download(received: int, rate: int = 0) -> None:
        publish("downloading", completed + received, rate)

    with FileLock(cache / ".lock", timeout=10):
        for filename, size, digest in _MANAGED_FILES:
            path = cache / filename
            if not path.is_file():
                previous = try_to_load_from_cache(
                    _canonical_model_name, filename, revision=_MANAGED_REVISION,
                )
                if isinstance(previous, str):
                    # Reuse the existing Hub cache on this volume without a second
                    # copy of the weights. Verify the link before loading it.
                    try:
                        os.link(Path(previous).resolve(), path)
                    except OSError as exc:
                        if exc.errno not in (errno.ENOENT, errno.EXDEV, errno.ENOTSUP, errno.EPERM):
                            raise
            if path.is_file():
                publish("verifying", completed + size)
                if _model_file_matches(path, size, digest):
                    completed += size
                    continue
                # Discard only the invalid managed name before checking
                # space for its replacement. A legacy Hub link stays intact.
                path.unlink()

            partial = path.with_suffix(path.suffix + ".part")
            _download_managed_model_file(filename, partial, size, show_download)
            publish("verifying", completed + size)
            if not _model_file_matches(partial, size, digest):
                partial.unlink()
                raise ValueError("Model checksum mismatch")
            os.replace(partial, path)
            completed += size

    publish("loading", total)
    return cache


def get_model(model_name: Optional[str] = None):
    """Lazy-load the Parakeet model. Keeps it warm after first load."""
    global _model, _model_name, _model_load_error, _model_load_state, _model_install
    resolved_model_name = _resolve_model_id(model_name)
    if _model is not None and _model_name == resolved_model_name:
        return _model

    # The startup load and a request that arrives while it is still running
    # must not load the model twice.
    with _model_lock:
        if _model is not None and _model_name == resolved_model_name:
            return _model

        logger.info(f"Loading model: {resolved_model_name} ({_backend})")
        start = time.time()

        if _backend == "mlx":
            from parakeet_mlx import from_pretrained

            if resolved_model_name == _canonical_model_name and os.getenv("BUGNARRATOR_MANAGED_MODEL") == "1":
                _model = from_pretrained(str(_verified_managed_snapshot()))
            else:
                _model = from_pretrained(resolved_model_name)
        else:
            import onnx_asr

            _model = onnx_asr.load_model(
                _onnx_model_for(resolved_model_name),
                quantization=_onnx_quantization,
            ).with_timestamps()
        _model_name = resolved_model_name
        _model_load_error = None
        _model_load_state = "loaded"
        _model_install = None
        elapsed = time.time() - start
        logger.info(f"Model loaded in {elapsed:.1f}s")
        return _model


# The health route answers the client's challenge without a token, so every
# local account on the machine can read that answer. The loader's own error
# text can name the user's home directory, their model cache or a Windows
# profile path, and no regex can be relied on to take those out: the path
# syntax differs per platform, a directory name can contain a space, and a
# path can arrive wrapped in a file:// URL. So the published answer carries
# one of two fixed messages and nothing else, and the detail stays in the
# server's own log, which only the user reads.
_PUBLIC_MODEL_ERROR_MISSING = (
    "The model is not available locally. It may still need to be downloaded."
)
_PUBLIC_MODEL_ERROR_FAILED = "The model could not be loaded."


def _public_model_error(detail: str) -> str:
    """A message that is safe to publish on the token-free health route.

    Only one of the fixed messages above is returned, so no part of the
    loader's own text - a home directory, a cache path, a URL, an account
    name - can reach a caller that only knows the port.
    """
    lowered = detail.lower()
    if "not found" in lowered or "no such file" in lowered or "missing" in lowered:
        return _PUBLIC_MODEL_ERROR_MISSING
    return _PUBLIC_MODEL_ERROR_FAILED


def _known_model_ids() -> set:
    """The model ids this server knows, and may publish."""
    return {
        _canonical_model_name,
        *_model_aliases,
        *_onnx_model_names.keys(),
        *_onnx_model_names.values(),
    }


def _safe_model_name(value: Optional[str]) -> Optional[str]:
    """A model name that is safe to publish.

    Only the ids this server knows are published. An operator may point the
    server at a model in a local directory, and that path names the user's
    account and cache layout - and a relative path is indistinguishable from
    an "owner/name" repository id, so nothing else is published either.
    """
    if not value:
        return None
    if value in _known_model_ids():
        return value
    return "custom"


def _public_model_name() -> Optional[str]:
    """The model name the health route publishes."""
    return _safe_model_name(_model_name)


def _load_model_in_background(model_name: Optional[str]) -> None:
    """Load the model without holding up the server's startup.

    The health check reports whether the model is loaded, and the desktop app
    will not hand the server a recording until the health check passes. A
    server that only loaded its model on the first request could therefore
    never become healthy: the app waited for the model, and the model only
    arrived with a request the app was not allowed to make.

    A failure here leaves the server up and says why in the health check: the
    model may be missing or may need to be downloaded, and the user is better
    served by the server's own answer than by a refused connection.
    """
    global _model_load_state
    _model_load_state = "loading"

    def load() -> None:
        # Both names are module-level: without `global` here the assignment
        # would create a local, and the server would report the model as
        # "loading" for ever after a failure.
        global _model_load_error, _model_load_state, _model_install
        try:
            _inference_executor.submit(get_model, model_name).result()
        except Exception as exc:  # noqa: BLE001 - the server stays up and says why
            stage = _model_install.get("stage") if _model_install else None
            if isinstance(exc, ModelDiskSpaceError) or getattr(exc, "errno", None) == errno.ENOSPC:
                _model_load_error = "Free up space on the model drive, then retry the download."
            elif stage == "downloading":
                _model_load_error = "Parakeet could not finish downloading. Check your connection and retry."
            elif stage == "verifying":
                _model_load_error = "Parakeet could not verify its model files. Retry to repair the download."
            else:
                _model_load_error = _public_model_error(str(exc))
            _model_load_state = "failed"
            _model_install = None
            # Managed download errors can contain temporary CDN URLs.
            detail = type(exc).__name__ if stage else str(exc)
            logger.error("Could not load the model at startup: %s", detail)

    threading.Thread(target=load, name="model-preload", daemon=True).start()


@app.get("/health")
async def health(
    challenge: Annotated[Optional[str], Header(alias=CHALLENGE_HEADER)] = None,
):
    """Health check endpoint for BugNarrator to verify the server is running.

    The middleware has already refused a caller that carries neither the
    token nor a challenge. A challenge is answered with a proof that only a
    peer that knows the token can produce, so the client can tell the
    server apart from a listener that merely answers on the port.
    """
    if _model_load_state == "loaded":
        status = "ok"
    elif _model_load_state == "failed":
        status = "degraded"
    else:
        status = _model_load_state
    body = {
        "status": status,
        "model_loaded": _model is not None,
        "model_name": _public_model_name(),
        "model_error": _model_load_error,
    }
    if _backend == "mlx" and os.getenv("BUGNARRATOR_MANAGED_MODEL") == "1":
        body["model_install_supported"] = True
    install = _model_install
    if install is not None and status == "loading":
        body["model_install"] = install
    if challenge and challenge.strip():
        return JSONResponse(body, headers={PROOF_HEADER: proof_for_nonce(challenge.strip())})
    return body


@app.get("/v1/models", dependencies=[Depends(require_bearer_token)])
async def list_models():
    """Minimal /v1/models endpoint so BugNarrator's 'Validate Connection' works."""
    return {
        "object": "list",
        "data": [
            {
                # The route is token-protected, so it may report the operator's
                # own model id. The app does not read this field - it shows
                # the model from its own settings - but a caller that holds
                # the token is already trusted with the model id.
                "id": _model_name or _default_model_name,
                "object": "model",
                "owned_by": "local",
            }
        ],
    }


@app.post(
    "/v1/audio/transcriptions",
    dependencies=[Depends(require_bearer_token), Depends(_reject_oversized_upload)],
)
async def transcribe(
    file: UploadFile = File(...),
    model: Optional[str] = Form(None),
    response_format: str = Form("verbose_json"),
    temperature: str = Form("0"),
    language: Optional[str] = Form(None),
    prompt: Optional[str] = Form(None),
):
    """
    OpenAI-compatible transcription endpoint.

    Accepts the same multipart form fields as api.openai.com/v1/audio/transcriptions.
    Returns verbose_json format with segments containing start, end, text,
    and no_speech_prob fields that BugNarrator expects.
    """
    # The model id is resolved before any audio is decoded and before the
    # model is touched, and the refusal uses the error envelope the clients
    # know how to read. The framework parses the multipart form before this
    # handler runs, so a large upload can already have been spooled to the
    # framework's temporary file by now: the refusal stops the work, not the
    # upload.
    try:
        model_id = _resolve_model_id(model)
    except HTTPException:
        return JSONResponse(
            status_code=400,
            content={
                "error": {
                    "message": "This server does not load that model.",
                    "type": "invalid_request_error",
                }
            },
        )

    # File names are client-controlled; only media bytes influence decoding.
    tmp = None
    try:
        # A full disk refuses the temporary file before a byte of the upload is
        # read. The refusal has to be answered in the envelope the clients read,
        # not as a bare framework 500.
        tmp = tempfile.NamedTemporaryFile(delete=False, suffix=".audio")
        # Stream the upload to disk in bounded pieces: a long recording must not be
        # held in memory as one buffer (#1229).
        written = 0
        while True:
            piece = await file.read(_upload_piece_bytes)
            if not piece:
                break
            written += len(piece)
            if written > _max_upload_bytes:
                raise HTTPException(
                    status_code=413,
                    detail=f"The upload exceeds the {_max_upload_bytes} byte limit",
                )
            tmp.write(piece)
        tmp.flush()
        tmp.close()

        file_size_mb = written / (1024 * 1024)

        logger.info(
            f"Transcribing uploaded audio ({file_size_mb:.1f} MB) "
            f"with model {model_id} in {_chunk_duration_seconds}s chunks"
        )
        start = time.time()
        result = await asyncio.get_running_loop().run_in_executor(
            _inference_executor,
            _run_inference,
            model_id,
            tmp.name,
        )

        elapsed = time.time() - start
        logger.info(f"Transcription completed in {elapsed:.1f}s")

        full_text = result.text if hasattr(result, "text") else str(result)

        segments = []
        if hasattr(result, "sentences"):
            for sentence in result.sentences:
                seg = {
                    "start": getattr(sentence, "start", 0.0),
                    "end": getattr(sentence, "end", 0.0),
                    "text": getattr(sentence, "text", ""),
                    "no_speech_prob": 0.0,
                }
                segments.append(seg)

        if response_format == "verbose_json":
            return JSONResponse(
                content={
                    "text": full_text,
                    "segments": segments,
                    "language": language or "en",
                    "duration": segments[-1]["end"] if segments else 0.0,
                }
            )
        else:
            return JSONResponse(content={"text": full_text})

    except UnsupportedAudioError as error:
        logger.warning(f"Rejected unsupported audio upload: {error}")
        return JSONResponse(
            status_code=400,
            content={
                "error": {
                    "message": _unsupported_audio_message,
                    "type": "invalid_request_error",
                }
            },
        )
    except HTTPException:
        # An upload that breaks the size limit is the client's mistake, not a
        # transcription failure: report it as such instead of a generic error.
        raise
    except MemoryCeilingError:
        # The response text is rebuilt from the configuration, not taken from
        # the exception: nothing an exception carries reaches the client.
        logger.warning("Transcription stopped at the memory ceiling")
        return JSONResponse(
            status_code=500,
            content={
                "error": {
                    "message": _memory_ceiling_message(),
                    "type": "server_error",
                }
            },
        )
    except Exception:
        logger.exception("Transcription failed")
        return _transcription_failure_response()
    finally:
        if tmp is not None:
            with contextlib.suppress(OSError):
                tmp.close()
            with contextlib.suppress(OSError):
                os.unlink(tmp.name)


def _allowed_model_ids() -> set:
    """The model ids a request is allowed to name.

    The canonical id and the default the operator configured for this
    server - so the id the app was told to use is always one the server
    accepts, and nothing else is. The aliases the app sends are handled
    before this set is consulted: they name the server's own default.
    """
    return {_canonical_model_name, _default_model_name}


def _resolve_model_id(model: Optional[str]) -> str:
    """
    Map model names from BugNarrator's settings to parakeet-mlx model IDs.

    Only the model this server is built around is accepted. The value ends up
    as an argument to the model loader, where it is either a Hugging Face
    repo id or a local directory: the loader turns any hub error into a
    local path, so an unrestricted value lets a caller read local files
    (config.json, model.safetensors) and load weights from a repo it
    chooses, at a revision that is not pinned to a digest.
    """
    if model is None:
        return _default_model_name
    if len(model) > 4096 or model and not model.isprintable():
        raise HTTPException(
            status_code=400,
            detail="Model identifiers must be printable text no longer than 4096 characters",
        )
    value = model.strip()
    if not value:
        return _default_model_name
    if value in _model_aliases:
        return _default_model_name
    if value == _canonical_model_name and _default_model_name != _canonical_model_name:
        # The operator configured a different model, so a request that names
        # the canonical id must not pull the upstream repository instead: the
        # server loads the model it was configured to load, and only that.
        return _default_model_name
    if value in _allowed_model_ids():
        return value

    raise HTTPException(status_code=400, detail="Unknown model identifier")


def _onnx_model_for(model_id: str) -> str:
    """The onnx-asr model name for a request-facing id; anything unknown passes through
    (a local ONNX directory or a Hugging Face repo onnx-asr can load)."""
    return _onnx_model_names.get(model_id, model_id)


@dataclass
class _Sentence:
    start: float
    end: float
    text: str


@dataclass
class _Transcription:
    """The result shape the route reads: the same attributes parakeet-mlx returns."""

    text: str
    sentences: list = field(default_factory=list)


@dataclass
class _WindowResult:
    """One transcribed window: where it starts, how long it is, what it said."""

    start: float
    seconds: float
    text: str
    sentences: list = field(default_factory=list)


_sentence_terminators = (".", "?", "!")


class UnsupportedAudioError(ValueError):
    """The ONNX backend decodes PCM WAV only (what BugNarrator's Windows recorder writes);
    anything else is refused up front as a 400 rather than failing inside inference."""


_unsupported_audio_message = (
    "The local transcription server accepts PCM WAV audio on this platform. "
    "Other formats need the OpenAI or an OpenAI-compatible provider."
)


_WAVE_FORMAT_PCM = 1
_WAVE_FORMAT_IEEE_FLOAT = 3
_WAVE_FORMAT_EXTENSIBLE = 0xFFFE
_pcm_window_byte_limit = 64 * 1024 * 1024


def _parse_wav(handle):
    """Scan a RIFF/WAVE container → (format tag, channels, rate, bits, data offset, data size).

    Python's wave module only accepts integer PCM; BugNarrator's system-audio recorder writes
    WASAPI loopback captures as IEEE float (often wrapped in WAVE_FORMAT_EXTENSIBLE), so the
    container is parsed here and the subformat of an extensible header is honoured. The file
    is scanned with reads and seeks so a long recording is never loaded whole (#1229)."""
    header = handle.read(12)
    if len(header) < 12 or header[:4] != b"RIFF" or header[8:12] != b"WAVE":
        raise UnsupportedAudioError("not a RIFF/WAVE file")

    handle.seek(0, os.SEEK_END)
    file_size = handle.tell()
    handle.seek(12)

    fmt = None
    data_offset = None
    data_size = None
    while handle.tell() + 8 <= file_size:
        chunk_header = handle.read(8)
        if len(chunk_header) < 8:
            break
        chunk_id = chunk_header[:4]
        (size,) = struct.unpack("<I", chunk_header[4:])
        body_offset = handle.tell()
        if chunk_id == b"fmt ":
            body = handle.read(min(size, 26))
            if len(body) < 16:
                raise UnsupportedAudioError("truncated fmt chunk")
            tag, channels, rate, _, _, bits = struct.unpack_from("<HHIIHH", body, 0)
            if tag == _WAVE_FORMAT_EXTENSIBLE:
                if len(body) < 26:
                    raise UnsupportedAudioError("truncated extensible fmt chunk")
                (tag,) = struct.unpack_from("<H", body, 24)  # first bytes of the SubFormat GUID
            fmt = (tag, channels, rate, bits)
        elif chunk_id == b"data":
            # Clamp to the file like a byte-slice did, so a header that overruns the
            # actual capture still reads what exists.
            data_offset = body_offset
            data_size = min(size, file_size - body_offset)
        if fmt is not None and data_offset is not None:
            break
        handle.seek(body_offset + size + (size & 1))

    if fmt is None or data_offset is None:
        raise UnsupportedAudioError("missing fmt or data chunk")

    tag, channels, rate, bits = fmt
    if channels < 1 or rate < 1:
        raise UnsupportedAudioError("invalid WAV header")
    if not (
        tag == _WAVE_FORMAT_PCM and bits in (8, 16, 24, 32)
        or tag == _WAVE_FORMAT_IEEE_FLOAT and bits in (32, 64)
    ):
        raise UnsupportedAudioError(f"unsupported WAV format tag {tag} with {bits} bits per sample")
    return (*fmt, data_offset, data_size)


def _decode_pcm_frames(frames: bytes, tag: int, channels: int, bits: int):
    """Sample bytes → mono float32 in [-1, 1]; integer PCM (8/16/24/32-bit) and IEEE float
    (32/64-bit) are decoded — the microphone and system-audio recorders' formats — and anything
    else is refused before inference."""
    import numpy as np

    # A recording that stopped mid-sample leaves a data chunk that is not a whole
    # number of samples. numpy refuses such a buffer with a ValueError that no
    # handler catches, so the upload answers a bare 500 instead of the refusal
    # the clients read. The partial sample is refused with the rest of the audio.
    sample_width = bits // 8
    if sample_width > 0 and len(frames) % sample_width != 0:
        raise UnsupportedAudioError(
            f"truncated WAV data: {len(frames)} bytes is not a whole number of {bits}-bit samples"
        )

    if tag == _WAVE_FORMAT_PCM and bits == 16:
        samples = np.frombuffer(frames, dtype="<i2").astype(np.float32) / 32768.0
    elif tag == _WAVE_FORMAT_PCM and bits == 8:
        samples = (np.frombuffer(frames, dtype=np.uint8).astype(np.float32) - 128.0) / 128.0
    elif tag == _WAVE_FORMAT_PCM and bits == 24:
        raw = np.frombuffer(frames, dtype=np.uint8).reshape(-1, 3)
        as_int = (raw[:, 0].astype(np.int32) | (raw[:, 1].astype(np.int32) << 8) | (raw[:, 2].astype(np.int32) << 16))
        as_int = np.where(as_int >= 1 << 23, as_int - (1 << 24), as_int)
        samples = as_int.astype(np.float32) / float(1 << 23)
    elif tag == _WAVE_FORMAT_PCM and bits == 32:
        samples = np.frombuffer(frames, dtype="<i4").astype(np.float32) / 2147483648.0
    elif tag == _WAVE_FORMAT_IEEE_FLOAT and bits == 32:
        samples = np.frombuffer(frames, dtype="<f4").astype(np.float32)
    elif tag == _WAVE_FORMAT_IEEE_FLOAT and bits == 64:
        samples = np.frombuffer(frames, dtype="<f8").astype(np.float32)
    else:
        raise UnsupportedAudioError(f"unsupported WAV format tag {tag} with {bits} bits per sample")

    if channels > 1:
        samples = samples[: len(samples) - len(samples) % channels].reshape(-1, channels).mean(axis=1)

    return np.ascontiguousarray(samples)


def _read_wav(audio_path: str):
    """WAV → (float32 mono samples, sample rate), read in one bounded pass over the data chunk."""
    with open(audio_path, "rb") as handle:
        tag, channels, rate, bits, data_offset, data_size = _parse_wav(handle)
        if channels < 1 or rate < 1:
            raise UnsupportedAudioError("invalid WAV header")
        handle.seek(data_offset)
        frames = handle.read(data_size)

    return _decode_pcm_frames(frames, tag, channels, bits), rate


def _wav_windows(audio_path: str, window_seconds: int):
    """Yield (mono float32 samples, sample rate, start seconds) one bounded window at a time.

    Only one window's bytes are read and decoded at a time, so peak memory does not grow
    with recording length (#1229)."""
    with open(audio_path, "rb") as handle:
        tag, channels, rate, bits, data_offset, data_size = _parse_wav(handle)
        if channels < 1 or rate < 1:
            raise UnsupportedAudioError("invalid WAV header")
        block_align = max(1, channels * bits // 8)
        if block_align > _pcm_window_byte_limit or window_seconds <= 0:
            raise UnsupportedAudioError("WAV frame exceeds the decoding budget")
        # Duration and channel counts are untrusted file metadata. A duration
        # bound alone does not bound allocation when a header claims a huge rate.
        byte_budget = (_pcm_window_byte_limit // block_align) * block_align
        window_bytes = min(window_seconds * rate * block_align, byte_budget)
        position = 0
        while position < data_size:
            length = min(window_bytes, data_size - position)
            handle.seek(data_offset + position)
            frames = handle.read(length)
            position += length
            samples = _decode_pcm_frames(frames, tag, channels, bits)
            if len(samples) == 0:
                continue
            yield samples, rate, (position - length) / (rate * block_align)


def _group_sentences(tokens, timestamps, offset: float):
    """Tokens → sentences on terminal punctuation, timestamps shifted by the chunk offset."""
    sentences = []
    words = []
    start = None
    for token, stamp in zip(tokens or [], timestamps or []):
        if start is None:
            start = stamp
        words.append(token)
        if token.rstrip().endswith(_sentence_terminators):
            sentences.append(_Sentence(start + offset, stamp + offset, "".join(words).strip()))
            words, start = [], None

    if words:
        last = (timestamps[-1] if timestamps else 0.0) + offset
        sentences.append(_Sentence((start or 0.0) + offset, last, "".join(words).strip()))

    return sentences


def _transcribe_onnx(model, audio_path: str) -> _Transcription:
    """Chunk at the same 120 s bound as the MLX path and stitch the results back together.

    Verified with parakeet-tdt-0.6b-v3 on onnx-asr 0.12: a 226 s recording in 120 s chunks
    came back complete (40/40 sentences, 41 timed segments) in 21 s on an ARM64 CPU.
    Windows are read one at a time, so the whole recording is never in memory (#1229)."""
    texts = []
    sentences = []
    for samples, rate, offset in _wav_windows(audio_path, _chunk_duration_seconds):
        result = model.recognize(samples, sample_rate=rate)
        if result.text.strip():
            texts.append(result.text.strip())
        sentences.extend(
            _group_sentences(
                getattr(result, "tokens", None), getattr(result, "timestamps", None), offset
            )
        )

    return _Transcription(" ".join(texts), sentences)


def _child_environment() -> dict:
    """The environment for a child process, without the server's token.

    The token is in this process's environment so that a server the app did
    not start can still find it. A child process does not need it, and
    `ps eww` prints the environment of every process the user owns, so the
    token is removed rather than handed to ffmpeg.
    """
    environment = dict(os.environ)
    environment.pop(TOKEN_ENVIRONMENT_VARIABLE, None)
    return environment


def _unlink_quietly(path: str):
    with contextlib.suppress(OSError):
        os.unlink(path)


def _release_accelerator_cache():
    """Return freed Metal/MLX buffers to the system so resident memory drops after a job.

    parakeet-mlx's batch transcribe() never clears the MLX cache, so without this the
    cache keeps the high-water mark of everything decoded so far (#1229)."""
    if _backend != "mlx":
        return
    try:
        import mlx.core as mx

        mx.clear_cache()
    except Exception:
        logger.debug("Could not clear the MLX cache", exc_info=True)


_mlx_window_sample_rate = 16000  # parakeet's preprocessor rate: windows stay tiny
_packaged_audio_decoder = (
    os.path.join(sys._MEIPASS, "parakeet-audio-window")
    if sys.platform == "darwin" and getattr(sys, "frozen", False)
    else None
)
# The decoded windows are 16 kHz mono 16-bit PCM, so the data chunk's size is
# twice the number of samples in it.
_mlx_window_bytes_per_sample = 2
# parakeet's mel features hop every 10 ms, so a window shorter than one hop
# (160 samples at 16 kHz) holds no complete frame and the model cannot analyse
# it. A recording that ends just past a window boundary leaves exactly such a
# tail, and the job used to fail on it with a 500 that threw away the text
# already transcribed.
_default_minimum_analysis_samples = 160


def _minimum_analysis_samples(parakeet) -> int:
    """The model's shortest analysable window, in samples.

    parakeet-mlx publishes the hop its features use; a model that does not is
    held to the 10 ms hop the 16 kHz window rate implies."""
    config = getattr(parakeet, "preprocessor_config", None)
    try:
        hop = int(getattr(config, "hop_length", 0) or 0)
    except (TypeError, ValueError):
        hop = 0
    return hop if hop > 0 else _default_minimum_analysis_samples


def _window_sample_count(window: str) -> Optional[int]:
    """The number of samples in a decoded window, or None when it cannot be read.

    A window whose length cannot be read is not treated as a short one: the
    model decides, and a file that is not there is not a recording that ended
    early."""
    try:
        data_size = _wav_data_size(window)
    except (OSError, ValueError):
        return None
    return data_size // _mlx_window_bytes_per_sample


def _decode_audio_window(
    audio_path: str, start: float, duration: Optional[float] = None
) -> Optional[str]:
    """Decode one bounded window to a temp 16 kHz mono WAV, or None past the end."""
    if duration is None:
        duration = _chunk_duration_seconds
    tmp = tempfile.NamedTemporaryFile(delete=False, suffix=".wav")
    tmp.close()
    destination = tmp.name
    command = [
        "ffmpeg",
        "-nostdin",
        "-hide_banner",
        "-loglevel",
        "error",
        "-ss",
        str(start),
        "-t",
        str(duration),
        # Uploaded media is a self-contained recording, not instructions to
        # fetch a playlist, concatenate files, or read another local file.
        "-protocol_whitelist",
        "file",
        "-format_whitelist",
        "mov,mp3,wav,matroska,webm,ogg,flac,aac,aiff,caf,mpeg,mpegts",
        "-i",
        audio_path,
        "-f",
        "wav",
        "-ac",
        "1",
        "-ar",
        str(_mlx_window_sample_rate),
        "-acodec",
        "pcm_s16le",
        "-y",
        destination,
    ]
    if _packaged_audio_decoder is not None:
        command = [_packaged_audio_decoder, audio_path, destination, str(start), str(duration)]
    try:
        # Fixed executable and separate argv values; no shell interprets uploaded data.
        # nosemgrep: security.semgrep.python.lang.security.audit.dangerous-subprocess-use-audit.dangerous-subprocess-use-audit
        subprocess.run(
            command,
            check=True,
            capture_output=True,
            env=_child_environment(),
            timeout=_ffmpeg_timeout_seconds,
        )
        if _wav_data_size(destination) == 0:
            # The decoder writes an empty WAV when the recording is fully consumed.
            _unlink_quietly(destination)
            return None
        return destination
    except subprocess.TimeoutExpired as error:
        _unlink_quietly(destination)
        raise RuntimeError(
            f"Audio decoding did not finish within {_ffmpeg_timeout_seconds} seconds"
        ) from error
    except subprocess.CalledProcessError as error:
        _unlink_quietly(destination)
        detail = (error.stderr or b"").decode(errors="replace")
        detail = "".join(character if character.isprintable() else " " for character in detail)
        raise RuntimeError(f"Could not decode the audio window: {detail[-500:].strip()}") from error
    except BaseException:
        _unlink_quietly(destination)
        raise


def _wav_data_size(path: str) -> int:
    with open(path, "rb") as handle:
        *_, data_size = _parse_wav(handle)
    return data_size


def _transcribe_mlx_window(parakeet, window: str, window_seconds: float):
    if _packaged_audio_decoder is None:
        return parakeet.transcribe(window, chunk_duration=window_seconds)

    # parakeet-mlx's path-based API calls ffmpeg even for normalized WAV.
    # Feed the bounded PCM from the bundled decoder straight into the same model.
    import mlx.core as mx
    from parakeet_mlx.audio import get_logmel

    samples, rate = _read_wav(window)
    config = parakeet.preprocessor_config
    if rate != config.sample_rate or len(samples) < config.hop_length:
        raise ValueError("Audio window has too few samples or the wrong sample rate")
    return parakeet.generate(get_logmel(mx.array(samples), config))[0]


def _window_result(result, start: float, seconds: float) -> _WindowResult:
    """One window's transcription, with its sentence times in the recording's timeline."""
    text = (getattr(result, "text", "") or "").strip()
    sentences = [
        _Sentence(
            getattr(sentence, "start", 0.0) + start,
            getattr(sentence, "end", 0.0) + start,
            getattr(sentence, "text", ""),
        )
        for sentence in (getattr(result, "sentences", None) or [])
    ]
    return _WindowResult(start, seconds, text, sentences)


def _fold_short_tail(
    parakeet, audio_path: str, results: list, tail_samples: int
) -> bool:
    """Fold a tail that is too short to analyse into the previous window.

    The tail is decoded again as the last part of the previous window, and that
    window is transcribed once more, so the audio at the very end of the
    recording is neither dropped nor handed to the model on its own. The
    previous window's result is replaced, not duplicated."""
    if not results:
        # The whole recording is shorter than one hop: there is no complete
        # frame to analyse and no window to fold it into.
        logger.info(
            "The recording holds %d samples, less than one analysis hop; there is no audio to transcribe",
            tail_samples,
        )
        return False

    previous = results[-1]
    # The folded window is asked for one sample more than the tail holds, so
    # the decoder's own rounding cannot drop the tail's last sample.
    folded_samples = (
        int(previous.seconds * _mlx_window_sample_rate) + tail_samples + 1
    )
    folded_seconds = folded_samples / float(_mlx_window_sample_rate)
    folded = _decode_audio_window(audio_path, previous.start, folded_seconds)
    if folded is None:
        logger.warning("Could not decode the previous window again; the tail is skipped")
        return False
    try:
        result = _transcribe_mlx_window(parakeet, folded, folded_seconds)
        results[-1] = _window_result(result, previous.start, folded_seconds)
    finally:
        _unlink_quietly(folded)
        _release_accelerator_cache()
    logger.info(
        "Folded the last %d ms of the recording into the previous window",
        round(tail_samples * 1000 / _mlx_window_sample_rate),
    )
    return True


def _transcribe_mlx(parakeet, audio_path: str) -> _Transcription:
    """Decode and transcribe one bounded window at a time, offsetting each window's
    sentence timestamps back into the full recording's timeline.

    The MLX cache is released after every window (peak stays at one window's working set)
    and again when leaving, whether the job finished or failed (#1229)."""
    results = []
    start = 0
    # The default window stays the integer it always was, so the model sees no
    # change with the ceiling off; shrinking under the ceiling makes it a float.
    window_seconds = _chunk_duration_seconds
    minimum_samples = _minimum_analysis_samples(parakeet)
    try:
        if 0 < _max_memory_bytes < _resident_bytes():
            # The model and its baseline are already over the limit: no window
            # size can bring the peak under it, so the job stops with a clear
            # error instead of pushing the machine toward swap (#1229).
            raise MemoryCeilingError(_memory_ceiling_message())
        while True:
            window = _decode_audio_window(audio_path, start, window_seconds)
            if window is None:
                break
            try:
                samples = _window_sample_count(window)
                if samples is not None and samples < minimum_samples:
                    # The recording ends inside the first hop of this window:
                    # the tail holds no complete frame, so it is folded into
                    # the previous window instead of being handed to the model,
                    # which answered a 500 and threw away the text already
                    # transcribed.
                    _fold_short_tail(parakeet, audio_path, results, samples)
                    break
                result = _transcribe_mlx_window(parakeet, window, window_seconds)
                results.append(_window_result(result, start, window_seconds))
            finally:
                _unlink_quietly(window)
                _release_accelerator_cache()
            start += window_seconds
            # Under the memory ceiling the next window is smaller, so the
            # peak stays bounded by the model plus one window (#1229).
            window_seconds = _window_seconds_under_ceiling(
                window_seconds, _resident_bytes()
            )
    finally:
        _release_accelerator_cache()

    texts = [result.text for result in results if result.text]
    sentences = [sentence for result in results for sentence in result.sentences]
    return _Transcription(" ".join(texts), sentences)


def _transcribe_audio(parakeet, audio_path: str):
    """Dispatch on the model object rather than the platform so a test double with
    a transcribe method exercises the MLX contract on any OS."""
    if hasattr(parakeet, "transcribe"):
        return _transcribe_mlx(parakeet, audio_path)

    return _transcribe_onnx(parakeet, audio_path)


def _run_inference(model_id: str, audio_path: str):
    """Load and use MLX on the dedicated inference thread."""
    return _transcribe_audio(get_model(model_id), audio_path)


def _transcription_failure_response() -> JSONResponse:
    return JSONResponse(
        status_code=500,
        content={
            "error": {
                "message": _transcription_failure_message,
                "type": "server_error",
            }
        },
    )


_server = None
_drain_grace_seconds = 1.5


def _shutdown_handler(signum, frame):
    logger.info("Stopping transcription server...")
    if _backend == "onnx" and _server is not None:
        # Windows/ONNX: let uvicorn finish an in-flight request first. The supervisor
        # (LocalServerProcess) kills after its 2 s grace, and a bounded hard exit here keeps
        # a non-daemon inference thread from holding the process open past that.
        _server.should_exit = True
        threading.Timer(_drain_grace_seconds, os._exit, args=(0,)).start()
        return

    # MLX inference cannot be cancelled safely from another Python thread. Restore
    # the default handler and re-send the signal so the entire process exits.
    signal.signal(signum, signal.SIG_DFL)
    os.kill(os.getpid(), signum)


def _serve(host: str, port: int):
    config = uvicorn.Config(
        app,
        host=host,
        port=port,
        log_level="info",
    )
    global _server
    _server = _SignalPreservingServer(config)
    _server.run()


def main():
    global _model_load_state
    parser = argparse.ArgumentParser(
        description="BugNarrator Local Transcription Server"
    )
    parser.add_argument(
        "--port",
        type=int,
        default=8422,
        help="Port to listen on (default: 8422)",
    )
    parser.add_argument(
        "--host",
        default="127.0.0.1",
        help="Host to bind to (default: 127.0.0.1)",
    )
    parser.add_argument(
        "--model",
        default="mlx-community/parakeet-tdt-0.6b-v3",
        help="Parakeet model to load (default: mlx-community/parakeet-tdt-0.6b-v3; "
        "mapped to nemo-parakeet-tdt-0.6b-v3 on the ONNX backend)",
    )
    parser.add_argument(
        "--preload",
        action="store_true",
        help="Load the model at startup and wait for it before serving "
        "(the default is to load it in the background)",
    )
    parser.add_argument(
        "--lazy",
        action="store_true",
        help="Do not load the model at startup at all. The desktop app waits "
        "for a loaded model before it hands over a recording, so a lazy "
        "server never becomes usable to the app.",
    )
    parser.add_argument(
        "--token-file",
        default=None,
        help="File that carries the bearer token the desktop app presents "
        "(default: the per-user token file for this platform)",
    )
    parser.add_argument(
        "--max-memory-mb",
        type=int,
        default=DEFAULT_MAX_MEMORY_MB,
        help="Resident-memory ceiling for transcription on the MLX backend, in "
        "megabytes: the transcription window shrinks while the process is over "
        "it, down to a floor, and a job that starts over the ceiling is refused "
        "(default: %(default)s, no ceiling; the ONNX backend ignores it)",
    )
    parser.add_argument(
        "--max-upload-mb",
        type=int,
        default=DEFAULT_MAX_UPLOAD_BYTES // (1024 * 1024),
        help="Largest upload the server accepts, in megabytes "
        "(default: %(default)s)",
    )
    args = parser.parse_args()
    configure_default_model(args.model)
    configure_memory_ceiling(args.max_memory_mb)
    _warn_if_memory_ceiling_is_inert(args.max_memory_mb)

    token_file = Path(args.token_file).expanduser() if args.token_file else default_token_file()
    token = resolve_auth_token(
        token_file=token_file,
        environment_token=os.environ.get(TOKEN_ENVIRONMENT_VARIABLE),
    )
    host = args.host.lower()
    if ":" in host and not host.startswith("["):
        host = f"[{host}]"
    configure_auth(
        token, max_upload_bytes=max(1, args.max_upload_mb) * 1024 * 1024,
        authority=proof_authority_for(host, args.port),
    )

    signal.signal(signal.SIGTERM, _shutdown_handler)
    signal.signal(signal.SIGINT, _shutdown_handler)
    if hasattr(signal, "SIGBREAK"):
        # Windows: Ctrl+Break is what a supervisor can send to a process group.
        signal.signal(signal.SIGBREAK, _shutdown_handler)

    if args.preload:
        # A server that was asked to wait for its model and could not load it
        # does not start: the app that launched it reports the failure, and a
        # server that stays up without a model would only look healthy.
        _model_load_state = "loading"
        try:
            _inference_executor.submit(get_model, args.model).result()
        except HTTPException as error:
            # A model id the server refuses - control characters, an absurd
            # length - is the operator's own argument, not a runtime failure:
            # say so plainly instead of dying with a traceback.
            raise SystemExit(f"--model was refused: {error.detail}") from error
    elif not args.lazy:
        _load_model_in_background(args.model)

    logger.info(
        f"Starting BugNarrator transcription server on {args.host}:{args.port}"
    )
    logger.info(f"The bearer token is stored in {token_file}")
    _serve(args.host, args.port)


if __name__ == "__main__":
    main()
