#!/usr/bin/env python3
"""Package a Kindle build for the over-the-air updater (Menu > Update).

    make_ota.py BUILD_DIR PLATFORM OUT_DIR [--previous OLD.kotasync]

BUILD_DIR is what pixel/deploy-kindle.sh leaves in build/<platform>. Writes:

    koreader-pixel-<platform>-<build>.tar.xz    every file, one xz block each
    koreader-pixel-<platform>-latest.kotasync   the list of files, with hashes

The Kindle fetches the small list, compares it with what is installed, and then
downloads only the blocks it needs. The format is the one ffi/kotasync.lua in
koreader-base reads. --previous keeps unchanged files in their old order and
puts changed ones first, so an update is one download instead of many.

Needs the python3-xxhash and python3-zstandard packages.
"""
import argparse
import binascii
import calendar
import concurrent.futures
import io
import json
import lzma
import os
import re
import struct
import sys
import tarfile
import time

import xxhash
import zstandard

XZ_HEADER_SIZE = 12
XZ_CHECK = lzma.CHECK_CRC64
# These belong to the reader, not to the app: an update must never carry them.
PERSONAL = re.compile(
    r"^koreader/(settings|history|docsettings|hashdocsettings|clipboard|screenshots|cache|patches)(/|\.|$)"
    r"|claude_api_key|\.sdr/|^koreader/ota/(?!package\.index$)")


def vli(n):
    """xz variable-length integer."""
    out = bytearray()
    while n >= 0x80:
        out.append(n & 0x7F | 0x80)
        n >>= 7
    out.append(n)
    return bytes(out)


def read_vli(data, pos):
    n = shift = 0
    while True:
        byte = data[pos]
        pos += 1
        n |= (byte & 0x7F) << shift
        if not byte & 0x80:
            return n, pos
        shift += 7


def xz_block(data):
    """Compress data into one xz block. Returns (padded block, unpadded size)."""
    # A dictionary larger than the file only costs the Kindle memory.
    dict_size = max(4096, min(len(data), 32 << 20))
    stream = lzma.compress(data, lzma.FORMAT_XZ, XZ_CHECK, filters=[
        {"id": lzma.FILTER_LZMA2, "preset": 9, "dict_size": dict_size}])
    # stream = header, block, index, footer; the footer gives the index size.
    index_size = (struct.unpack("<I", stream[-8:-4])[0] + 1) * 4
    index = stream[-XZ_HEADER_SIZE - index_size:-XZ_HEADER_SIZE]
    records, pos = read_vli(index, 1)
    assert index[0] == 0 and records == 1
    unpadded, pos = read_vli(index, pos)
    block = stream[XZ_HEADER_SIZE:-XZ_HEADER_SIZE - index_size]
    assert len(block) == (unpadded + 3) & ~3
    return block, unpadded


def tar_member(root, path, mtime):
    with open(os.path.join(root, path), "rb") as f:
        data = f.read()
    info = tarfile.TarInfo(path)
    info.size = len(data)
    info.mtime = mtime
    info.mode = 0o755 if os.access(os.path.join(root, path), os.X_OK) else 0o644
    if len(path.encode()) > 100:  # the updater doesn't read long tar names
        sys.exit(f"path too long: {path}")
    member = info.tobuf(tarfile.USTAR_FORMAT) + data
    return data, member + b"\0" * (-len(member) % 512)


def pack(root, path, mtime):
    data, member = tar_member(root, path, mtime)
    block, unpadded = xz_block(member)
    entry = {
        "path": path,
        "size": len(data),
        "xz_hash": xxhash.xxh3_64_hexdigest(block),
        "xz_size": unpadded,
    }
    if data:
        entry["hash"] = xxhash.xxh3_64_hexdigest(data)
    return entry, block, len(member)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("build_dir")
    ap.add_argument("platform")
    ap.add_argument("out_dir")
    ap.add_argument("--previous")
    args = ap.parse_args()

    root = args.build_dir
    with open(os.path.join(root, "koreader/pixel-build")) as f:
        build = f.read().strip()
    if not re.fullmatch(r"\d{12}-g[0-9a-f]+", build):
        sys.exit(f"bad build stamp: {build!r}")
    with open(os.path.join(root, "koreader/ota/package.index")) as f:
        paths = f.read().splitlines()
    # The Kindle deletes files that were in its old list but not in the new one.
    if len(paths) < 500 or not {"koreader/reader.lua", "koreader/luajit", "koreader/koreader.sh"} <= set(paths):
        sys.exit("package.index looks incomplete")
    personal = [p for p in paths if PERSONAL.search(p)]
    if personal:
        sys.exit(f"refusing to publish personal files: {personal}")

    mtime = calendar.timegm(time.strptime(build[:12], "%Y%m%d%H%M"))
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        packed = list(pool.map(lambda p: pack(root, p, mtime), paths))

    if args.previous:
        with open(args.previous, "rb") as f:
            raw = zstandard.ZstdDecompressor().decompressobj().decompress(f.read())
        old = {e["path"]: (i, e.get("hash")) for i, e in enumerate(json.loads(raw)["files"])}

        def order(item):
            i, old_hash = old.get(item[0]["path"], (0, ""))
            return (1, i) if old_hash == item[0].get("hash") else (0, 0)
        packed.sort(key=order)

    os.makedirs(args.out_dir, exist_ok=True)
    name = f"koreader-pixel-{args.platform}-{build}.tar.xz"
    flags = bytes([0, XZ_CHECK])
    index = io.BytesIO()
    index.write(b"\0" + vli(len(packed) + 1))
    with open(os.path.join(args.out_dir, name), "wb") as out:
        out.write(b"\xfd7zXZ\0" + flags + struct.pack("<I", binascii.crc32(flags)))
        end_block, end_unpadded = xz_block(b"\0" * 1024)  # tar's end marker
        for entry, block, tar_size in packed:
            entry["xz_offset"] = out.tell()
            out.write(block)
            index.write(vli(entry["xz_size"]) + vli(tar_size))
        out.write(end_block)
        index.write(vli(end_unpadded) + vli(1024))
        index.write(b"\0" * (-index.tell() % 4))
        body = index.getvalue()
        out.write(body + struct.pack("<I", binascii.crc32(body)))
        tail = struct.pack("<I", (len(body) + 4) // 4 - 1) + flags
        out.write(struct.pack("<I", binascii.crc32(tail)) + tail + b"YZ")

    manifest = {"filename": name, "files": [e for e, _, _ in packed], "xz_check": XZ_CHECK}
    with open(os.path.join(args.out_dir, f"koreader-pixel-{args.platform}-latest.kotasync"), "wb") as f:
        # zstd must record the uncompressed size: the Kindle's reader asks for it.
        f.write(zstandard.ZstdCompressor(level=19, write_content_size=True).compress(
            json.dumps(manifest, separators=(",", ":")).encode()))
    print(name)


if __name__ == "__main__":
    main()
