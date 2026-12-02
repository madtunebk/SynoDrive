#!/usr/bin/env python3
"""Prepare writable DS920+ boot media for QEMU test."""
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
reference = root / 'reference/ds920'
runtime = root / 'dev/ds920-runtime'
runtime.mkdir(parents=True, exist_ok=True)
target = runtime / 'synoboot.img'
if target.exists():
    print(f'Keeping existing boot media: {target}')
    raise SystemExit(0)

with tempfile.TemporaryDirectory(prefix='boot-media-', dir=runtime) as temporary:
    work = Path(temporary)
    seed = work / 'seed'
    seed.mkdir()
    for source, name in ((runtime / 'zImage-ds920', 'zImage'),
                         (runtime / 'rd-ds920.gz', 'rd.gz'),
                         (reference / 'VERSION', 'VERSION')):
        shutil.copyfile(source, seed / name)
    partitions = [(2048, 65536, 0x0e), (67584, 524288, 0x83)]
    for index, (_, sectors, _) in enumerate(partitions, 1):
        image = work / f'partition{index}.img'
        with image.open('xb') as stream:
            stream.truncate(sectors * 512)
        if index == 1:
            subprocess.run(['mkfs.vfat', '-F', '16', '-n', 'SYNOBOOT', str(image)], check=True)
        else:
            subprocess.run(['mkfs.ext2', '-q', '-F', '-L', 'SYNOBOOT2',
                            '-d', str(seed), str(image)], check=True)
    mbr = bytearray(512)
    for index, (start, sectors, kind) in enumerate(partitions):
        struct.pack_into('<B3sB3sII', mbr, 446 + index * 16,
                         0, b'\xfe\xff\xff', kind, b'\xfe\xff\xff', start, sectors)
    mbr[510:512] = b'\x55\xaa'
    assembled = work / 'synoboot.img'
    with assembled.open('xb') as stream:
        stream.truncate(320 * 1024**2)
        stream.write(mbr)
        for index, (start, _, _) in enumerate(partitions, 1):
            stream.seek(start * 512)
            with (work / f'partition{index}.img').open('rb') as partition:
                shutil.copyfileobj(partition, stream)
    assembled.rename(target)
print(f'Created writable DS920+ boot media: {target}')
