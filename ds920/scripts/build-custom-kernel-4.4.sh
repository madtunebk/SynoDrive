#!/usr/bin/env bash
set -euo pipefail

model_dir=$(cd "$(dirname "$0")/.." && pwd)
kernel="$model_dir/dev/kernel-src/linux-4.4.x"
build="$model_dir/dev/kernel-vga-build"
output="$model_dir/dev/fbcon-build/out/zImage-ds920-vga"

[[ -f $kernel/synoconfigs/geminilake ]] || {
    echo "Missing Synology geminilake kernel source under $kernel" >&2
    exit 1
}

python3 - "$kernel" <<'PY'
from pathlib import Path
import re
import sys

kernel = Path(sys.argv[1])
initramfs = kernel / 'init/initramfs.c'
source = initramfs.read_text()
if 'ramdisk_check_failed = true;' in source:
    assert source.count('ramdisk_check_failed = true;') == 1
    source = source.replace('ramdisk_check_failed = true;', 'ramdisk_check_failed = false;')
    initramfs.write_text(source)
assert 'ramdisk_check_failed = false;' in source

namespace = kernel / 'fs/namespace.c'
source = namespace.read_text()
marker = 'The virtual/USB synoboot device is selected by its filesystem label.'
if marker not in source:
    guard = (r'#ifdef (?:MY_ABC_HERE|CONFIG_SYNO_INSTALL_FLAG)\n\textern int gSynoInstallFlag;\n'
             r'\tif \( 0 == gSynoInstallFlag &&.*?'
             r'strstr\(dev_name, CONFIG_SYNO_USB_FLASH_DEVICE_PATH\)\) \{'
             r'\n\t\treturn -EINVAL;\n\t\}\n#endif /\*(?:MY_ABC_HERE|CONFIG_SYNO_INSTALL_FLAG)\*/')
    source, count = re.subn(guard, f'/* {marker} */', source, count=1, flags=re.S)
    assert count == 1, 'Review Synology synoboot mount guard'
    namespace.write_text(source)
assert marker in source

vt = kernel / 'drivers/tty/vt/vt.c'
source = vt.read_text()
for macro in ('MY_ABC_HERE', 'CONFIG_SYNO_X86_TTY_CONSOLE_OUTPUT'):
    target = f'#ifdef {macro}\n/*\n * virtual terminal is not actvated in our implementation,\n * so the related functions is not needed.\n */'
    if target in source:
        source = source.replace(target, '#if 0')
vt.write_text(source)

sysctl = kernel / 'kernel/sysctl.c'
source = sysctl.read_text()
if '#ifdef MY_DEF_HERE\nchar gSynoCastratedXhcAddr' in source:
    source = source.replace(
        '#ifdef MY_DEF_HERE\nchar gSynoCastratedXhcAddr',
        '#if 1\nchar gSynoCastratedXhcAddr'
    )
    sysctl.write_text(source)

coretemp = kernel / 'drivers/hwmon/coretemp.c'
source = coretemp.read_text()
if '#ifdef MY_DEF_HERE\n#include <linux/synobios.h>' in source:
    source = source.replace(
        '#ifdef MY_DEF_HERE\n#include <linux/synobios.h>',
        '#if 1\n#include <linux/synobios.h>'
    )
    coretemp.write_text(source)
PY

mkdir -p "$build" "$(dirname "$output")"
# Synology's Kconfig writes this generated header directly into the output
# tree, unlike upstream Kconfig's generated-header path.
mkdir -p "$build/include/linux"
cp "$kernel/synoconfigs/geminilake" "$build/.config"

"$kernel/scripts/config" --file "$build/.config" \
    -e EFI_STUB -e FB -e FB_EFI -e FB_SIMPLE -e X86_SYSFB -e FRAMEBUFFER_CONSOLE \
    -e FRAMEBUFFER_CONSOLE_DETECT_PRIMARY -e FONT_8x16 \
    -e SYNO_SMBUS_HDD_POWERCTL \
    -e IGB -e E1000E -e E1000
# Synology's 7.4 GPL archive omits crypto/hydrogen.h and private signing keys
# under certs/. Keep CONFIG_MODULE_SIG=y for stock .ko ABI compatibility using
# an auto-generated local build key, and disable ramdisk integrity checking when
# hydrogen.h is absent.
if [[ ! -f $kernel/include/crypto/hydrogen.h ]]; then
    "$kernel/scripts/config" --file "$build/.config" \
        -d SYNO_RAMDISK_INTEGRITY_CHECK -d SYNO_KEXEC_TEST
fi
if [[ ! -f $kernel/certs/signing_key ]]; then
    "$kernel/scripts/config" --file "$build/.config" \
        -d SYNO_KEY -d SYNO_SYSTEM_UNTRUSTED_KEYRING \
        --set-str MODULE_SIG_KEY "certs/signing_key.pem" \
        --set-str SYSTEM_TRUSTED_KEYS ""
fi
# geminilake (a Realtek-only model) disables CONFIG_E1000E and builds CONFIG_IGB
# as a module not shipped in stock rd.gz. Building IGB, E1000E, and E1000 in
# gives network support on QEMU (-device igb) and Intel PCH NICs without extra
# third-party modules.
# geminilake leaves CONFIG_SYNO_SMBUS_HDD_POWERCTL off, but libata-core.c still
# calls syno_smbus_hdd_powerctl_init() (its MY_ABC_HERE maps to another symbol
# that IS set), so ata_syno_i2c.o must be built or vmlinux fails to link.

make -C "$kernel" O="$build" CC=gcc-12 HOSTCC=gcc-12 LOCALVERSION=+ olddefconfig
for setting in EFI_STUB FB FB_EFI FB_SIMPLE X86_SYSFB FRAMEBUFFER_CONSOLE \
    IGB E1000E E1000; do
    grep -qx "CONFIG_${setting}=y" "$build/.config" || {
        echo "Kernel configuration rejected CONFIG_${setting}=y" >&2
        exit 1
    }
done
make -C "$kernel" O="$build" CC=gcc-12 HOSTCC=gcc-12 LOCALVERSION=+ -j"$(nproc)" bzImage
cp "$build/arch/x86/boot/bzImage" "$output"
echo "DS920+ custom VGA kernel: $output"
