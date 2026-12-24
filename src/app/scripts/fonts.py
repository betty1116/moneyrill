#!/usr/bin/env python3
"""Unpack the web app's Instrument Serif .woff files to .ttf, which iOS can load. Standard library only.

A WOFF 1 file is a TrueType file whose tables are each zlib-compressed.
Usage (from the repository root, after npm ci):  python3 src/app/scripts/fonts.py
"""
import pathlib
import shutil
import struct
import zlib

ROOT = pathlib.Path(__file__).resolve().parents[3]
SOURCE = ROOT / "node_modules/@fontsource/instrument-serif"
TARGET = ROOT / "src/app/Shared/Fonts"
FONTS = {"400-normal": "InstrumentSerif-Regular.ttf", "400-italic": "InstrumentSerif-Italic.ttf"}


def woff_to_sfnt(data: bytes) -> bytes:
    signature, flavor, _, count = struct.unpack(">4sIIH", data[:14])
    if signature != b"wOFF":
        raise ValueError("not a WOFF 1 file")
    entries = [struct.unpack(">4sIIII", data[44 + i * 20 : 64 + i * 20]) for i in range(count)]
    power, exponent = 1, 0
    while power * 2 <= count:
        power, exponent = power * 2, exponent + 1
    header = struct.pack(">IHHHH", flavor, count, power * 16, exponent, count * 16 - power * 16)
    start = 12 + 16 * count
    records, body = b"", b""
    for tag, offset, compressed, original, checksum in entries:
        table = data[offset : offset + compressed]
        if compressed != original:
            table = zlib.decompress(table)
        if len(table) != original:
            raise ValueError("damaged table")
        records += struct.pack(">4sIII", tag, checksum, start + len(body), original)
        body += table + b"\0" * (-original % 4)
    return header + records + body


def main() -> None:
    TARGET.mkdir(parents=True, exist_ok=True)
    for weight, name in FONTS.items():
        source = SOURCE / "files" / f"instrument-serif-latin-{weight}.woff"
        (TARGET / name).write_bytes(woff_to_sfnt(source.read_bytes()))
        print(f"wrote {name}")
    shutil.copyfile(SOURCE / "LICENSE", TARGET / "LICENSE")


if __name__ == "__main__":
    main()
