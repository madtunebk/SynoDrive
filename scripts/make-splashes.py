#!/usr/bin/env python3
"""Create plain GRUB splash PNGs without external artwork or dependencies."""

import argparse
from pathlib import Path
import struct
import zlib


def chunk(kind: bytes, data: bytes) -> bytes:
    payload = kind + data
    return struct.pack('>I', len(data)) + payload + struct.pack('>I', zlib.crc32(payload))


def write_png(path: Path, rgb: tuple[int, int, int]) -> None:
    width, height = 1280, 720
    scanline = b'\0' + bytes(rgb) * width
    compressed = zlib.compress(scanline * height, level=9)
    header = struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0)
    path.write_bytes(
        b'\x89PNG\r\n\x1a\n'
        + chunk(b'IHDR', header)
        + chunk(b'IDAT', compressed)
        + chunk(b'IEND', b'')
    )


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output-dir', type=Path,
                        default=Path(__file__).resolve().parent.parent / 'assets/boot')
    args = parser.parse_args()
    args.output_dir.mkdir(parents=True, exist_ok=True)
    for filename, color in (
        ('splash-720p.png', (19, 34, 52)),
        ('splash-maintenance-720p.png', (48, 29, 42)),
    ):
        path = args.output_dir / filename
        if path.exists():
            print(f'Keeping existing artwork: {path}')
            continue
        write_png(path, color)
        print(f'Created plain splash: {path}')


if __name__ == '__main__':
    main()
