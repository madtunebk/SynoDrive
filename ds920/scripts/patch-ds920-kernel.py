#!/usr/bin/env python3
"""Patch the DS920+ (kernel 4.4) DSM kernel so it accepts our boot media and custom modules."""
import hashlib
import json
import lzma
import os
from pathlib import Path
import re
import struct
import zlib

root = Path(__file__).resolve().parent.parent
reference = Path(os.environ.get('DSM_REFERENCE', root / 'reference/ds920'))
runtime = Path(os.environ.get('DSM_RUNTIME', root / 'dev/ds920-runtime'))
source = reference / 'zImage'
runtime.mkdir(parents=True, exist_ok=True)
image = bytearray(source.read_bytes())
setup = ((image[0x1f1] or 4) + 1) * 512
offset, length = struct.unpack_from('<II', image, 0x248)
start = setup + offset
decoder = lzma.LZMADecompressor(format=lzma.FORMAT_ALONE)
kernel = bytearray(decoder.decompress(image[start:start + length]))

VADDR_BASE = 0xffffffff80e00000


def only_match(pattern, what, group=0):
    matches = [m.start(group) for m in re.finditer(pattern, kernel, re.S)]
    if len(matches) != 1:
        raise SystemExit(f'Unsupported kernel: {what} found {len(matches)} times (expected 1)')
    return matches[0]


# 1. do_mount refuses sources containing "synoboot" unless Synology's hardware
#    unlock is set: mov rdi,<&"synoboot">; call strstr; test eax,eax; jne -EINVAL.
#    NOP the jne so our virtual/USB synoboot partitions can be mounted.
string_offset = only_match(rb'(?<=[/\x00])synoboot\0', 'the "synoboot" string')
imm = struct.pack('<I', (VADDR_BASE + string_offset) & 0xffffffff)
guard = only_match(re.escape(b'\x48\xc7\xc7' + imm) + rb'\xe8....\x85\xc0(\x75.)',
                   'the synoboot mount guard', 1)
guard_original = bytes(kernel[guard:guard + 2])
kernel[guard:guard + 2] = b'\x90\x90'

# 2. The rebuilt initramfs has no Synology hydro signature. The native kernel
#    sets ramdisk_check_failed and then rejects MS_BIND and MS_MOVE, so its
#    switch_root can never hand over to installed DSM. Clear that flag while
#    preserving the native unpack and error reporting paths.
# Derived, not hard-coded: find the "ramdisk corrupt" string, then the
# mov rdi,<&string>; mov byte[rip+disp],1; call site that reports it.
corrupt_off = only_match(rb'\x013ramdisk corrupt\0', 'the "ramdisk corrupt" string')
corrupt_imm = struct.pack('<I', (VADDR_BASE + corrupt_off) & 0xffffffff)
ramdisk_site = only_match(re.escape(b'\x48\xc7\xc7' + corrupt_imm) + rb'\xc6\x05....\x01\xe8',
                          'ramdisk signature failure flag')
kernel[ramdisk_site + 13] = 0

# 3. Bypass module signature verification so custom drivers (igb, fbcon, virtio) load cleanly:
#    Jump directly to the success block that marks info->sig_ok = true.
sig_site = only_match(rb'(\x48\x83\xfa\x1c\x0f\x86....)\x48\xbf\x7e\x4d\x6f\x64\x75\x6c\x65\x20',
                      'module signature validation', 1)
# The jbe at sig_site already points at the "signature ok" block: derive its
# target rather than hard-coding one (it differs per model/build).
sig_target = sig_site + 10 + struct.unpack_from('<i', kernel, sig_site + 6)[0]
rel = sig_target - (sig_site + 5)
kernel[sig_site:sig_site + 10] = b'\xe9' + struct.pack('<i', rel) + b'\x90\x90\x90\x90\x90'

compressed = lzma.compress(kernel, format=lzma.FORMAT_ALONE,
                           filters=[{'id': lzma.FILTER_LZMA1,
                                     'preset': 9 | lzma.PRESET_EXTREME, 'lc': 4}])
payload = compressed + struct.pack('<I', len(kernel))
if len(payload) > length:
    raise SystemExit('Patched kernel does not fit the original compressed payload')
image[start:start + length] = payload + b'\0' * (length - len(payload))
image[-4:] = struct.pack('<I', zlib.crc32(image[:-4]) ^ 0xffffffff)
target = runtime / 'zImage-ds920'
target.write_bytes(image)
report = {
    'source': str(source),
    'source_sha256': hashlib.sha256(source.read_bytes()).hexdigest(),
    'output_sha256': hashlib.sha256(image).hexdigest(),
    'mount_guard': {
        'address': hex(VADDR_BASE + guard), 'raw_offset': hex(guard),
        'original_bytes': guard_original.hex(), 'replacement_bytes': '9090',
        'purpose': 'Allow virtual/net synoboot mounts without physical hardware unlock',
    },
    'ramdisk_signature_flag': {
        'raw_offset': hex(ramdisk_site + 13),
        'original_bytes': '01', 'replacement_bytes': '00',
        'purpose': 'Allow bind and move mounts for the rebuilt initramfs',
    },
    'module_sig_bypass': {
        'raw_offset': hex(sig_site), 'target': hex(sig_target),
        'purpose': 'Allow custom modules (igb, fbcon) to load without Synology signature',
    }
}
(runtime / 'kernel-mount-patch.json').write_text(json.dumps(report, indent=2) + '\n')
print(f'Patched kernel: {target} ({len(payload)}/{length} payload bytes)')
