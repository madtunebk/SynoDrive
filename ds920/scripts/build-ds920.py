#!/usr/bin/env python3
"""Build DS920+ netboot tree and UEFI boot media for AMD Lenovo Tiny / generic hardware."""
import argparse
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
WORKSPACE = ROOT.parent
REFERENCE = ROOT / 'reference/ds920'
RUNTIME = ROOT / 'dev/ds920-runtime'
TARGET = RUNTIME / 'dsm-usb.img'
GRUB_PC = Path('/usr/lib/grub/i386-pc')
SPLASH = WORKSPACE / 'assets/boot/splash-720p.png'
SPLASH_MAINTENANCE = WORKSPACE / 'assets/boot/splash-maintenance-720p.png'
GRUB_FONT = Path('/usr/share/grub/unicode.pf2')
SECTOR = 512
MIB = 1024 * 1024
ESP_MIB = SYNOBOOT2_MIB = 128
TOOLS_MIB = 448
HDD_BOOT_MIB = 64
PACKAGES = WORKSPACE / 'assets/packages'
HOST_UTF8_LOCALE = Path('/usr/lib/locale/C.utf8')
BOOT_MAC = os.environ.get('DSM_BOOT_MAC', '525400923001')
if not re.fullmatch(r'[0-9a-fA-F]{12}', BOOT_MAC):
    raise SystemExit('DSM_BOOT_MAC must be 12 hexadecimal digits without separators')
CPU_IDLE_ARGS = os.environ.get('DSM_CPU_IDLE_ARGS', 'idle=nomwait processor.max_cstate=1')

BOOT_ARGS = (
    'root=/dev/md0 syno_hw_version=DS920+ vender_format_version=2 '
    f'netif_num=1 mac1={BOOT_MAC} skip_vender_mac_interfaces=0,1,2,3,4,5,6,7 '
    'syno_ttyS0=serial,0x3f8 syno_ttyS1=serial,0x2f8 syno_ttyS2=serial,0x3e8 '
    f'console=ttyS0,115200n8 console=tty0 loglevel=7 fbcon=map:0 panic=10 {CPU_IDLE_ARGS} '
    'brd.max_part=4 ramdisk_size=327680 systemd.show_status=1'
)

EMBEDDED_CFG = '''search --no-floppy --label DSMBOOT --set=root
set prefix=($root)/boot/grub
configfile /boot/grub/grub.cfg
'''


def run(*command, **kwargs):
    subprocess.run(command, check=True, **kwargs)


def partition_start(image, number):
    info = subprocess.run(['sgdisk', '-i', str(number), str(image)],
                          check=True, capture_output=True, text=True).stdout
    return int(re.search(r'First sector: (\d+)', info).group(1))


def copy_into(source, image, offset_sectors):
    run('dd', f'if={source}', f'of={image}', 'bs=4M', 'conv=notrunc,sparse',
        f'seek={offset_sectors * SECTOR}', 'oflag=seek_bytes', 'status=none')


def grub_cfg(boot_from, disable_ncq=False, base=''):
    args = f'{BOOT_ARGS} dsm_boot={boot_from}'
    if disable_ncq:
        args += ' libata.force=noncq'
    if boot_from == 'net':
        args += ' dsm_net=tftp://$net_default_server'

    src = '${src}' if boot_from == 'net' else ''
    head = f'''insmod http
set src=
if [ -n "$net_default_server" ]; then
    if loadfont (http,${{net_default_server}}:8080){base}/boot/grub/fonts/unicode.pf2; then
        set src=(http,${{net_default_server}}:8080)
    fi
fi
export src
''' if boot_from == 'net' else ''

    return f'''{head}set timeout=5
set default=0
insmod all_video
insmod gfxterm
insmod gfxterm_background
insmod png
loadfont {src}{base}/boot/grub/fonts/unicode.pf2
set gfxmode=1280x720x32,1280x720,auto
set gfxpayload=keep
export gfxmode
export gfxpayload
terminal_output gfxterm
if background_image {src}{base}/boot/grub/splash.png; then
    set menu_color_normal=white/black
    set menu_color_highlight=black/cyan
fi

menuentry "Run DSM (DS920+)" {{
    echo "Loading DSM DS920+..."
    linux {src}{base}/boot/zImage {args}
    initrd {src}{base}/boot/rd.gz
}}

menuentry "Install / Recover DSM (DS920+)" {{
    background_image {src}{base}/boot/grub/maintenance.png
    echo "Loading DSM DS920+ installer..."
    linux {src}{base}/boot/zImage {args} force_junior
    initrd {src}{base}/boot/rd.gz
}}

menuentry "UEFI firmware settings" {{
    fwsetup
}}
'''


def build_hdd_bundle(work, kernel, ramdisk, disable_ncq=False):
    bundle = work / 'hddboot'
    bundle.mkdir()
    embedded = work / 'hdd-embedded.cfg'
    embedded.write_text(EMBEDDED_CFG.replace('--label DSMBOOT', '--label DSMHDD'))
    efi = work / 'HDD-BOOTX64.EFI'
    run('grub-mkstandalone', '-O', 'x86_64-efi', '-o', str(efi),
        '--modules=part_msdos part_gpt fat search search_label linux normal configfile '
        'echo test all_video gfxterm gfxterm_background png efi_gop efi_uga',
        f'boot/grub/grub.cfg={embedded}')
    run('grub-mkimage', '-O', 'i386-pc', '-o', str(bundle / 'core.img'), '-c', str(embedded),
        '-p', '/boot/grub', 'biosdisk', 'part_msdos', 'fat', 'search', 'search_label',
        'normal', 'linux', 'configfile', 'echo', 'test')
    shutil.copy(GRUB_PC / 'boot.img', bundle / 'boot.img')
    cfg = work / 'hdd-grub.cfg'
    cfg.write_text(grub_cfg('hdd', disable_ncq))
    fat = bundle / 'hdd-boot.img'
    with fat.open('xb') as stream:
        stream.truncate(HDD_BOOT_MIB * MIB)
    run('mkfs.vfat', '-F', '32', '-n', 'DSMHDD', str(fat), stdout=subprocess.DEVNULL)
    run('mmd', '-i', str(fat), '::/EFI', '::/EFI/BOOT', '::/boot', '::/boot/grub',
        '::/boot/grub/fonts', '::/boot/grub/i386-pc')
    for source, destination in ((efi, '::/EFI/BOOT/BOOTX64.EFI'), (cfg, '::/boot/grub/grub.cfg'),
                                (SPLASH, '::/boot/grub/splash.png'),
                                (SPLASH_MAINTENANCE, '::/boot/grub/maintenance.png'),
                                (GRUB_FONT, '::/boot/grub/fonts/unicode.pf2'),
                                (kernel, '::/boot/zImage'), (ramdisk, '::/boot/rd.gz')):
        run('mcopy', '-i', str(fat), str(source), destination)
    modules = sorted(str(f) for f in GRUB_PC.iterdir() if f.suffix in ('.mod', '.lst'))
    run('mcopy', '-i', str(fat), *modules, '::/boot/grub/i386-pc/')
    return bundle


def unpack_tools(destination):
    destination.mkdir(parents=True, exist_ok=True)
    for spk in sorted(PACKAGES.glob('*.spk')):
        names = subprocess.run(['tar', '-tf', str(spk)], check=True,
                               capture_output=True, text=True).stdout.split()
        info = subprocess.run(['tar', '-xOf', str(spk), 'INFO'], check=True,
                              capture_output=True, text=True).stdout
        package = re.search(r'^package="([^"]+)"', info, re.M).group(1)
        if 'package.tgz' not in names:
            raise SystemExit(f'{spk.name}: no package.tgz')
        pkg_dir = destination / package
        pkg_dir.mkdir(parents=True, exist_ok=True)
        payload = subprocess.run(['tar', '-xOf', str(spk), 'package.tgz'],
                                 check=True, capture_output=True).stdout
        subprocess.run(['tar', '-xz', '-C', str(pkg_dir)], input=payload, check=True)
    if HOST_UTF8_LOCALE.is_dir():
        locale_dir = destination / 'locale'
        locale_dir.mkdir(parents=True, exist_ok=True)
        if (locale_dir / 'C.UTF-8').exists():
            shutil.rmtree(locale_dir / 'C.UTF-8')
        shutil.copytree(HOST_UTF8_LOCALE, locale_dir / 'C.UTF-8')


def build_netboot(root, runtime, kernel, ramdisk, disable_ncq=False):
    if root.exists():
        shutil.rmtree(root)
    root.mkdir(parents=True)
    # The prefix baked into core.efi must match where the tree is served from.
    # NETBOOT_SUBDIR lets several models share one TFTP root (ds920/boot/grub).
    subdir = os.environ.get('NETBOOT_SUBDIR', 'boot/grub')
    boot_dir = str(Path(subdir).parent)  # e.g. "ds920/boot" or "boot"
    run('grub-mknetdir', f'--net-directory={root}', f'--subdir={subdir}',
        stdout=subprocess.DEVNULL)
    grub = root / subdir
    grub.mkdir(parents=True, exist_ok=True)
    (grub / 'fonts').mkdir(exist_ok=True)
    net_base = '' if boot_dir == 'boot' else '/' + str(Path(boot_dir).parent)
    (grub / 'grub.cfg').write_text(grub_cfg('net', disable_ncq, net_base))
    for source, destination in ((SPLASH, grub / 'splash.png'),
                                (SPLASH_MAINTENANCE, grub / 'maintenance.png'),
                                (GRUB_FONT, grub / 'fonts/unicode.pf2'),
                                (kernel, root / boot_dir / 'zImage'),
                                (ramdisk, root / boot_dir / 'rd.gz')):
        shutil.copyfile(source, destination)
    with tempfile.TemporaryDirectory(prefix='netboot-', dir=runtime) as temporary:
        shutil.copytree(build_hdd_bundle(Path(temporary), kernel, ramdisk, disable_ncq), root / 'hddboot')
    if PACKAGES.is_dir() and any(PACKAGES.glob('*.spk')):
        print("Packaging installer recovery tools (SynoCli) for Netboot...")
        with tempfile.TemporaryDirectory(prefix='tools-', dir=runtime) as temporary:
            tools_dir = Path(temporary) / 'tools'
            unpack_tools(tools_dir)
            run('tar', '-czf', str(root / 'tools.tar.gz'), '-C', str(tools_dir), '.')
    print(f'DS920+ Netboot TFTP root: {root}')
    print('  UEFI PXE boot file: boot/grub/x86_64-efi/core.efi')
    print('  BIOS PXE boot file: boot/grub/i386-pc/core.0')


def build_usb_image(output_path, runtime, kernel, ramdisk, disable_ncq=False, size_mib=1024):
    with tempfile.TemporaryDirectory(prefix='ds920-usb-', dir=runtime) as temporary:
        work = Path(temporary)
        image = work / 'dsm-usb.img'
        with image.open('xb') as stream:
            stream.truncate(size_mib * MIB)
        part2_start = 2048 + ESP_MIB * MIB // SECTOR
        part5_start = part2_start + SYNOBOOT2_MIB * MIB // SECTOR
        part3_start = part5_start + TOOLS_MIB * MIB // SECTOR
        run('sgdisk', '--clear', '-a', '1',
            '-n', '4:34:2047', '-t', '4:ef02', '-c', '4:BIOSBOOT',
            '-n', f'1:2048:+{ESP_MIB}M', '-t', '1:ef00', '-c', '1:DSMBOOT',
            '-n', f'2:{part2_start}:+{SYNOBOOT2_MIB}M', '-t', '2:8300', '-c', '2:SYNOBOOT2',
            '-n', f'5:{part5_start}:+{TOOLS_MIB}M', '-t', '5:8300', '-c', '5:DSMTOOLS',
            '-n', f'3:{part3_start}:0', '-t', '3:0700', '-c', '3:DSMLOGS',
            str(image), stdout=subprocess.DEVNULL)

        # Partition 1: EFI system partition
        (work / 'embedded.cfg').write_text(EMBEDDED_CFG)
        (work / 'grub.cfg').write_text(grub_cfg('usb', disable_ncq))
        run('grub-mkstandalone', '-O', 'x86_64-efi', '-o', str(work / 'BOOTX64.EFI'),
            '--modules=part_gpt fat ext2 search search_label linux normal configfile '
            'echo test all_video gfxterm gfxterm_background png efi_gop efi_uga',
            f'boot/grub/grub.cfg={work / "embedded.cfg"}')
        esp = work / 'esp.img'
        with esp.open('xb') as stream:
            stream.truncate(ESP_MIB * MIB)
        run('mkfs.vfat', '-F', '32', '-n', 'DSMBOOT', str(esp), stdout=subprocess.DEVNULL)
        run('mmd', '-i', str(esp), '::/EFI', '::/EFI/BOOT', '::/boot', '::/boot/grub',
            '::/boot/grub/fonts')
        for source, destination in ((work / 'BOOTX64.EFI', '::/EFI/BOOT/BOOTX64.EFI'),
                                    (SPLASH, '::/boot/grub/splash.png'),
                                    (SPLASH_MAINTENANCE, '::/boot/grub/maintenance.png'),
                                    (GRUB_FONT, '::/boot/grub/fonts/unicode.pf2'),
                                    (kernel, '::/boot/zImage'),
                                    (ramdisk, '::/boot/rd.gz'),
                                    (work / 'grub.cfg', '::/boot/grub/grub.cfg')):
            run('mcopy', '-i', str(esp), str(source), destination)
        copy_into(esp, image, partition_start(image, 1))

        # Partition 2: SYNOBOOT2
        seed = work / 'synoboot2'
        seed.mkdir()
        for source, name in ((kernel, 'zImage'), (ramdisk, 'rd.gz'),
                             (REFERENCE / 'VERSION', 'VERSION')):
            shutil.copyfile(source, seed / name)
        part2 = work / 'synoboot2.img'
        with part2.open('xb') as stream:
            stream.truncate(SYNOBOOT2_MIB * MIB)
        run('mkfs.ext2', '-q', '-F', '-L', 'SYNOBOOT2', '-d', str(seed), str(part2))
        copy_into(part2, image, partition_start(image, 2))

        # Partition 5: recovery tools for the installer shell
        if PACKAGES.is_dir() and any(PACKAGES.glob('*.spk')):
            tools = work / 'tools'
            unpack_tools(tools)
            part5 = work / 'tools.img'
            with part5.open('xb') as stream:
                stream.truncate(TOOLS_MIB * MIB)
            run('mkfs.ext4', '-q', '-F', '-L', 'DSMTOOLS', '-O', '^has_journal',
                '-d', str(tools), str(part5))
            copy_into(part5, image, partition_start(image, 5))

        # Partition 3: DSMLOGS + hddboot
        info = subprocess.run(['sgdisk', '-i', '3', str(image)], check=True,
                              capture_output=True, text=True).stdout
        sectors = int(re.search(r'Partition size: (\d+) sectors', info).group(1))
        logs = work / 'logs.img'
        with logs.open('xb') as stream:
            stream.truncate(sectors * SECTOR)
        run('mkfs.vfat', '-F', '32', '-n', 'DSMLOGS', str(logs), stdout=subprocess.DEVNULL)
        bundle = build_hdd_bundle(work, kernel, ramdisk, disable_ncq)
        run('mmd', '-i', str(logs), '::/hddboot')
        run('mcopy', '-i', str(logs), *(str(f) for f in sorted(bundle.iterdir())), '::/hddboot/')
        copy_into(logs, image, partition_start(image, 3))

        shutil.move(str(image), output_path)
    print(f'Created DS920+ UEFI USB image: {output_path}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--netboot', type=Path, metavar='DIR',
                        help='build a TFTP root for PXE in DIR')
    parser.add_argument('--usb', type=Path, default=TARGET,
                        help=f'build UEFI USB image (default: {TARGET})')
    parser.add_argument('--kernel', type=Path,
                        help='use an already built DS920+ kernel instead of patching stock zImage')
    parser.add_argument('--disable-ncq', action='store_true',
                        help='disable SATA NCQ in generated GRUB entries (QEMU disk workaround)')
    args = parser.parse_args()

    RUNTIME.mkdir(parents=True, exist_ok=True)
    vga_kernel = ROOT / 'dev/fbcon-build/out/zImage-ds920-vga'
    if args.kernel is None and not vga_kernel.is_file():
        print("Patching DS920+ kernel...")
        run('python3', str(ROOT / 'scripts/patch-ds920-kernel.py'))
    print("Patching DS920+ ramdisk...")
    patch_env = os.environ.copy()
    if args.kernel is not None or vga_kernel.is_file():
        patch_env['DSM_BUILTIN_FB'] = '1'
    run('python3', str(ROOT / 'scripts/patch-ds920-rd.py'), env=patch_env)

    if args.kernel:
        kernel = args.kernel.resolve()
    elif vga_kernel.is_file():
        kernel = vga_kernel.resolve()
    else:
        kernel = RUNTIME / 'zImage-ds920'
    if not kernel.is_file():
        parser.error(f'kernel does not exist: {kernel}')
    ramdisk = RUNTIME / 'rd-ds920.gz'

    if args.netboot:
        build_netboot(args.netboot.resolve(), RUNTIME, kernel, ramdisk, args.disable_ncq)
    else:
        build_usb_image(args.usb.resolve(), RUNTIME, kernel, ramdisk, args.disable_ncq)


if __name__ == '__main__':
    main()
