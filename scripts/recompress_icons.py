#!/usr/bin/env python3
"""Recompress the app icon PNGs losslessly and prove nothing but the size moved.

The icons in Resources/ are written by the icon pipeline at whatever
compression level it happened to use, and the two 1024x1024 files alone are
about a megabyte. Re-encoding the image data with zlib level 9 and per-row
filter selection shrinks the set by about 28 % -- from under 1 % on the
smallest icon to 30 % on the largest -- without changing a pixel or a byte of
metadata: the colour profile, EXIF and XMP chunks are carried across untouched.

The recompressed file is decoded again and compared with the original, both
its rows and every chunk that is not the image data, before it is written; a
file that differs in either is never written, and the file is replaced whole
through a temporary file, so a reader never sees half of a PNG.

Usage:

    python3 scripts/recompress_icons.py            # recompress in place
    python3 scripts/recompress_icons.py --check    # report only, write nothing, exit 1 if a file would change

A run that is killed outright can leave one `*.recompress-tmp` file beside the icon
it was writing; the next run removes it once it is an hour old.

Only 8-bit RGBA, non-interlaced PNGs with intact chunk CRCs are handled;
anything else is left alone. A file that does not shrink is left untouched, so
re-running is a no-op.
"""

import os
import pathlib
import struct
import sys
import tempfile
import time
import zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
ICON_DIR = ROOT / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"
ICON_FILES = sorted(ICON_DIR.glob("*.png")) + [ROOT / "Resources" / "AppIconSource.png"]


def read_chunks(data):
    """Return the file's (kind, body) chunks, refusing a damaged one.

    A chunk whose stored CRC does not match its bytes is a damaged file, not a
    file to rewrite: re-encoding recomputes every CRC, so it would quietly
    repair the damage, and that is a change the proof cannot see.
    """
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos = 8
    chunks = []
    while pos < len(data):
        if pos + 12 > len(data):
            raise ValueError("truncated chunk header")
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        kind = data[pos + 4 : pos + 8]
        name = kind.decode(errors="replace")
        if pos + 12 + length > len(data):
            raise ValueError(f"truncated {name} chunk")
        body = data[pos + 8 : pos + 8 + length]
        stored = struct.unpack(">I", data[pos + 8 + length : pos + 12 + length])[0]
        if stored != (zlib.crc32(kind + body) & 0xFFFFFFFF):
            raise ValueError(f"damaged {name} chunk (CRC mismatch)")
        chunks.append((kind, body))
        pos += 12 + length
    if not chunks:
        raise ValueError("not a PNG (no chunks)")
    return chunks


def decode(data):
    """Return (width, height, rows, chunks) for an 8-bit RGBA, non-interlaced PNG.

    `chunks` is the file's chunk list in order, so a caller can compare
    everything that is not the image data: the ancillary chunks (colour
    profile, EXIF, XMP) are part of the file, and a rewrite that dropped them
    would be invisible to a comparison of pixels alone.
    """
    chunks = read_chunks(data)
    if chunks[-1][0] != b"IEND":
        raise ValueError("the file does not end with an IEND chunk")
    header = next((body for kind, body in chunks if kind == b"IHDR"), None)
    if header is None:
        raise ValueError("no IHDR chunk")
    width, height, depth, colour, _compression, _filter, interlace = struct.unpack(
        ">IIBBBBB", header
    )
    if depth != 8 or colour != 6 or interlace != 0:
        raise ValueError(f"unsupported PNG (depth={depth}, colour={colour}, interlace={interlace})")
    raw = zlib.decompress(b"".join(body for kind, body in chunks if kind == b"IDAT"))
    stride = width * 4
    if len(raw) != height * (1 + stride):
        raise ValueError("the decompressed image stream is not exactly the rows it claims")
    rows = []
    previous = bytearray(stride)
    pos = 0
    for _ in range(height):
        filter_type = raw[pos]
        line = bytearray(raw[pos + 1 : pos + 1 + stride])
        pos += 1 + stride
        if filter_type == 1:
            for index in range(4, stride):
                line[index] = (line[index] + line[index - 4]) & 0xFF
        elif filter_type == 2:
            for index in range(stride):
                line[index] = (line[index] + previous[index]) & 0xFF
        elif filter_type == 3:
            for index in range(stride):
                left = line[index - 4] if index >= 4 else 0
                line[index] = (line[index] + ((left + previous[index]) >> 1)) & 0xFF
        elif filter_type == 4:
            for index in range(stride):
                left = line[index - 4] if index >= 4 else 0
                up = previous[index]
                up_left = previous[index - 4] if index >= 4 else 0
                estimate = left + up - up_left
                pa, pb, pc = abs(estimate - left), abs(estimate - up), abs(estimate - up_left)
                predictor = left if pa <= pb and pa <= pc else (up if pb <= pc else up_left)
                line[index] = (line[index] + predictor) & 0xFF
        elif filter_type != 0:
            raise ValueError(f"unexpected filter {filter_type}")
        rows.append(bytes(line))
        previous = line
    return width, height, rows, chunks


def _paeth(row, previous):
    out = bytearray(len(row))
    for index in range(len(row)):
        left = row[index - 4] if index >= 4 else 0
        up = previous[index]
        up_left = previous[index - 4] if index >= 4 else 0
        estimate = left + up - up_left
        pa, pb, pc = abs(estimate - left), abs(estimate - up), abs(estimate - up_left)
        predictor = left if pa <= pb and pa <= pc else (up if pb <= pc else up_left)
        out[index] = (row[index] - predictor) & 0xFF
    return bytes(out)


def _sub(row):
    return bytes((row[index] - (row[index - 4] if index >= 4 else 0)) & 0xFF for index in range(len(row)))


def _up(row, previous):
    return bytes((row[index] - previous[index]) & 0xFF for index in range(len(row)))


def _average(row, previous):
    return bytes(
        (row[index] - (((row[index - 4] if index >= 4 else 0) + previous[index]) >> 1)) & 0xFF
        for index in range(len(row))
    )


def encode(width, height, rows, chunks):
    """Re-encode the image data, keeping every other chunk where it was.

    The original chunk order is preserved and only the IDAT run is replaced, so
    the colour profile, EXIF and XMP blocks survive exactly as they were.
    """
    filtered = bytearray()
    previous = bytes(len(rows[0]))
    for row in rows:
        candidates = (
            (0, row),
            (1, _sub(row)),
            (2, _up(row, previous)),
            (3, _average(row, previous)),
            (4, _paeth(row, previous)),
        )
        best_type, best_line = min(
            candidates, key=lambda item: sum(min(byte, 256 - byte) for byte in item[1])
        )
        filtered.append(best_type)
        filtered.extend(best_line)
        previous = row

    def chunk(kind, body):
        return (
            struct.pack(">I", len(body))
            + kind
            + body
            + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)
        )

    image_data = chunk(b"IDAT", zlib.compress(bytes(filtered), 9))
    out = [b"\x89PNG\r\n\x1a\n"]
    wrote_image_data = False
    for kind, body in chunks:
        if kind == b"IDAT":
            if not wrote_image_data:
                out.append(image_data)
                wrote_image_data = True
            continue
        out.append(chunk(kind, body))
    return b"".join(out)


def _collapsed_chunks(chunks):
    """The chunk list with the IDAT run collapsed to a single entry.

    Re-encoding writes one IDAT where the original may have had several, so a
    comparison of everything else has to normalise that first. Every other
    chunk is compared by kind and body, which is what catches a dropped colour
    profile, EXIF or XMP block.
    """
    collapsed = []
    for kind, body in chunks:
        if kind == b"IDAT":
            if collapsed and collapsed[-1][0] == b"IDAT":
                continue
            collapsed.append((b"IDAT", b""))
        else:
            collapsed.append((kind, body))
    return collapsed


def recompress(path, write):
    """Return (original_bytes, new_bytes, wrote) for one icon."""
    original = path.read_bytes()
    width, height, rows, chunks = decode(original)
    recompressed = encode(width, height, rows, chunks)
    if len(recompressed) >= len(original):
        return original, original, False
    # The proof: the recompressed bytes must decode to the same pixels and
    # keep every chunk that is not the image data, in the same order. A
    # comparison of pixels alone cannot see a dropped colour profile.
    kept_width, kept_height, kept_rows, kept_chunks = decode(recompressed)
    if (kept_width, kept_height, kept_rows) != (width, height, rows):
        raise SystemExit(f"{path}: the recompressed file does not decode to the same pixels; not written")
    # The image data legitimately collapses from several IDAT chunks into one,
    # so the comparison runs over the chunk list with the IDAT run collapsed.
    if _collapsed_chunks(kept_chunks) != _collapsed_chunks(chunks):
        raise SystemExit(
            f"{path}: the recompressed file changed a chunk that is not the image data; not written"
        )
    if write:
        # Replace the file whole, the way the repository's own writers do: a
        # reader must never see half of a written PNG, the temporary file takes
        # the mode of the file it replaces rather than the umask's, and a
        # failed write leaves nothing behind in the asset catalog. Its name is
        # unique, so a second run on the same icon cannot truncate the file this
        # one is about to rename into place.
        temporary = None
        try:
            descriptor, name = tempfile.mkstemp(dir=path.parent, prefix=path.name + ".", suffix=".recompress-tmp")
            temporary = pathlib.Path(name)
            os.close(descriptor)
            temporary.write_bytes(recompressed)
            os.chmod(temporary, path.stat().st_mode & 0o7777)
            os.replace(temporary, path)
        except BaseException:
            # The file exists from the moment mkstemp returns, so a failure to close the
            # descriptor or to write must remove it too.
            if temporary is not None:
                temporary.unlink(missing_ok=True)
            raise
    return original, recompressed, write


def remove_stale_temporaries(path):
    """Remove temporary files a killed run left beside an icon.

    A unique temporary name is never reused, so nothing else reclaims one, and a
    stray file inside an asset catalog is an unassigned child for the asset
    compiler. Only files older than an hour are removed, so a run that is still
    writing its own temporary file is not disturbed. Reporting mode leaves them
    alone: `--check` writes nothing.
    """
    cutoff = time.time() - 3600
    # Both names a temporary file has ever had: the unique one this script writes, and
    # the fixed `<icon>.recompress-tmp` an earlier version wrote.
    for pattern in (path.name + ".*.recompress-tmp", path.name + ".recompress-tmp"):
        for candidate in path.parent.glob(pattern):
            try:
                if candidate.stat().st_mtime < cutoff:
                    candidate.unlink()
            except OSError:
                continue


def main(argv):
    check_only = "--check" in argv
    total_before = total_after = 0
    changed = 0
    for path in ICON_FILES:
        if not path.is_file():
            continue
        if not check_only:
            remove_stale_temporaries(path)
        try:
            before, after, wrote = recompress(path, write=not check_only)
        except (ValueError, zlib.error, struct.error, IndexError) as error:
            print(f"{path.relative_to(ROOT)}: skipped ({error})")
            continue
        total_before += len(before)
        total_after += len(after)
        if before != after:
            changed += 1
            state = "rewritten" if wrote else "would rewrite"
            saved = len(before) - len(after)
            print(
                f"{path.relative_to(ROOT)}: {len(before)} -> {len(after)} bytes "
                f"({saved} saved, {saved / len(before) * 100:.1f}%), pixels identical: {state}"
            )
    print(
        f"{changed} file(s) {'rewritten' if not check_only else 'would change'}; "
        f"{total_before} -> {total_after} bytes "
        f"({total_before - total_after} saved)"
    )
    if check_only and changed:
        # A check that always exits 0 cannot gate anything.
        raise SystemExit(1)


if __name__ == "__main__":
    main(sys.argv[1:])
