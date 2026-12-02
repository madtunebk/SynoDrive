#!/usr/bin/env python3
"""Check local prerequisites for a model's boot-image build."""

import argparse
from pathlib import Path
import shutil


ROOT = Path(__file__).resolve().parent.parent
BUILD_COMMANDS = (
    'python3', 'bash', 'make', 'gcc-12', 'musl-gcc', 'bc', 'bison', 'flex',
    'openssl', 'grub-mkstandalone', 'grub-mkimage', 'sgdisk', 'mkfs.vfat',
    'mkfs.ext2', 'mkfs.ext4', 'mmd', 'mcopy', 'dd', 'tar',
)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('model', choices=('ds920', 'ds923'))
    parser.add_argument('--netboot', action='store_true',
                        help='also check the PXE build tool (grub-mknetdir)')
    parser.add_argument('--qemu', action='store_true',
                        help='also check QEMU and OVMF for the NAT test launcher')
    args = parser.parse_args()

    platform = 'geminilake' if args.model == 'ds920' else 'r1000'
    gpl_rel = '7.4-90080' if args.model == 'ds920' else '7.2-72806'
    dsm_pat = 'DSM_DS920+_90080.pat' if args.model == 'ds920' else 'DSM_DS923+_72806.pat'
    model_dir = ROOT / args.model
    reference = model_dir / 'reference' / args.model
    kernel = model_dir / 'dev/kernel-src/linux-4.4.x'

    checks = [
        (reference / 'zImage', f'extract {dsm_pat} into {reference}'),
        (reference / 'rd.gz', f'extract {dsm_pat} into {reference}'),
        (reference / 'VERSION', f'extract {dsm_pat} into {reference}'),
        (reference / 'model.dtb', f'extract {dsm_pat} into {reference}'),
        (kernel / 'Makefile',
         f'extract {gpl_rel}/{platform}/linux-4.4.x.txz into {model_dir / "dev/kernel-src"}'),
        (kernel / 'synoconfigs' / platform,
         f'extract {gpl_rel}/{platform}/linux-4.4.x.txz into {model_dir / "dev/kernel-src"}'),
        (ROOT / 'assets/boot/splash-720p.png', 'run: python3 scripts/make-splashes.py'),
        (ROOT / 'assets/boot/splash-maintenance-720p.png', 'run: python3 scripts/make-splashes.py'),
        (Path('/usr/share/grub/unicode.pf2'), 'install host package: grub-common'),
        (Path('/usr/lib/grub/i386-pc/boot.img'), 'install host package: grub-pc-bin'),
        (Path('/usr/lib/grub/x86_64-efi/moddep.lst'), 'install host package: grub-efi-amd64-bin'),
    ]
    if args.qemu:
        checks += [
            (Path('/usr/share/OVMF/OVMF_CODE_4M.fd'), 'install host package: ovmf'),
            (Path('/usr/share/OVMF/OVMF_VARS_4M.fd'), 'install host package: ovmf'),
        ]

    missing = [(str(path), hint) for path, hint in checks if not path.is_file()]
    commands = BUILD_COMMANDS
    if args.netboot:
        commands += ('grub-mknetdir',)
    if args.qemu:
        commands += ('qemu-system-x86_64', 'qemu-img')
    missing += [(f'command: {name}', 'install the host packages listed in docs/getting-started.md')
                for name in commands if shutil.which(name) is None]

    if missing:
        print(f'{args.model}: missing prerequisites:')
        for item, hint in missing:
            print(f'  - {item}\n      -> {hint}')
        raise SystemExit(1)
    print(f'{args.model}: all checked prerequisites found')


if __name__ == '__main__':
    main()
