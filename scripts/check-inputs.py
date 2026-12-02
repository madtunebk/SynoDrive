#!/usr/bin/env python3
"""Check local prerequisites for a model's UEFI USB or QEMU NAT build."""

import argparse
from pathlib import Path
import shutil


ROOT = Path(__file__).resolve().parent.parent
COMMANDS = (
    'python3', 'bash', 'make', 'gcc-12', 'musl-gcc', 'grub-mkstandalone',
    'grub-mkimage', 'sgdisk', 'mkfs.vfat', 'mkfs.ext2', 'mkfs.ext4',
    'mmd', 'mcopy', 'dd', 'tar', 'qemu-system-x86_64', 'qemu-img',
)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('model', choices=('ds920', 'ds923'))
    parser.add_argument('--netboot', action='store_true',
                        help='also check the PXE build tool')
    args = parser.parse_args()
    platform = 'geminilake' if args.model == 'ds920' else 'r1000'
    model_dir = ROOT / args.model
    reference = model_dir / 'reference' / args.model
    kernel = model_dir / 'dev/kernel-src/linux-4.4.x'
    paths = (
        reference / 'zImage', reference / 'rd.gz', reference / 'VERSION',
        reference / 'model.dtb', kernel / 'Makefile',
        kernel / 'synoconfigs' / platform,
        ROOT / 'assets/boot/splash-720p.png',
        ROOT / 'assets/boot/splash-maintenance-720p.png',
        Path('/usr/share/grub/unicode.pf2'),
        Path('/usr/lib/grub/i386-pc/boot.img'),
        Path('/usr/share/OVMF/OVMF_CODE_4M.fd'),
        Path('/usr/share/OVMF/OVMF_VARS_4M.fd'),
    )
    missing = [str(path) for path in paths if not path.is_file()]
    commands = COMMANDS + (('grub-mknetdir',) if args.netboot else ())
    missing += [f'command: {name}' for name in commands if shutil.which(name) is None]
    if missing:
        print(f'{args.model}: missing prerequisites:')
        for item in missing:
            print(f'  {item}')
        raise SystemExit(1)
    print(f'{args.model}: checked prerequisites found')


if __name__ == '__main__':
    main()
