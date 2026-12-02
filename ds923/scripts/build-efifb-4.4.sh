#!/usr/bin/env bash
set -euo pipefail

model_dir=$(cd "$(dirname "$0")/.." && pwd)
kernel="$model_dir/dev/kernel-src/linux-4.4.x"
build="$model_dir/dev/efifb-4.4-build"
output="$model_dir/dev/fbcon-build/out"
source_file="$kernel/drivers/video/fbdev/efifb.c"

if [[ ! -f $source_file ]]; then
    echo "Missing Synology r1000 kernel source: $source_file" >&2
    exit 1
fi

mkdir -p "$build" "$output"
if [[ ! -f $kernel/.config ]]; then
    cp "$kernel/synoconfigs/r1000" "$kernel/.config"
    make -C "$kernel" olddefconfig
fi
make -C "$kernel" LOCALVERSION=+ modules_prepare

python3 - "$source_file" "$build/efifb_ds923.c" <<'PY'
from pathlib import Path
import re
import sys

source = Path(sys.argv[1]).read_text()
# CONFIG_X86_SYSFB is disabled in r1000, so its DMI override table is absent.
# GOP supplies the mode for QEMU; retain only the numeric efifb boot options.
source, count = re.subn(r'\t\t\tfor \(i = 0; i < M_UNKNOWN; i\+\+\) \{.*?\n\t\t\t\}\n',
                        '', source, count=1, flags=re.S)
assert count == 1, 'Review efifb DMI override block'
source = source.replace('\tint i;\n', '', 1)
old = 'module_platform_driver(efifb_driver);\nMODULE_LICENSE("GPL");\n'
assert source.count(old) == 1, 'Review Synology efifb source before building'
new = '''/* Synology r1000 disables CONFIG_X86_SYSFB, so create the platform device. */
static struct platform_device *efifb_device;

static int __init efifb_ds923_init(void)
{
    int ret = platform_driver_register(&efifb_driver);
    if (ret)
        return ret;
    efifb_device = platform_device_register_simple("efi-framebuffer", -1, NULL, 0);
    if (IS_ERR(efifb_device)) {
        ret = PTR_ERR(efifb_device);
        platform_driver_unregister(&efifb_driver);
        return ret;
    }
    return 0;
}

static void __exit efifb_ds923_exit(void)
{
    platform_device_unregister(efifb_device);
    platform_driver_unregister(&efifb_driver);
}

module_init(efifb_ds923_init);
module_exit(efifb_ds923_exit);
MODULE_LICENSE("GPL");
'''
Path(sys.argv[2]).write_text(source.replace(old, new))
PY
printf 'obj-m := efifb_ds923.o\n' > "$build/Makefile"
make -C "$kernel" M="$build" LOCALVERSION=+ KBUILD_MODPOST_WARN=1 modules
cp "$build/efifb_ds923.ko" "$output/efifb_ds923.ko"
modinfo -F vermagic "$output/efifb_ds923.ko"
