#!/usr/bin/env bash
# Build a local screen + keyboard console for the RS6426xs+ DSM kernel
# (5.10.55+), which ships with only a dummy console and no keyboard drivers.
# Produces rs6426/dev/fbcon-build/out/:
#   fbdev.ko -> fb.ko (fbcon inside) -> efifbdrv.ko (UEFI) / vesafb.ko (BIOS)
#   hid-generic.ko (USB keyboards), i8042.ko + atkbd.ko (PS/2 keyboards)
#   uhci-hcd.ko, ohci-hcd.ko + ohci-pci.ko (USB 1.1 controllers, for the stick)
#   setconsole (redirects /dev/console to the screen)
#   bytepatch (pattern-checked binary patches for the boot hook)
#   dtbmap (maps drive slots to this machine's SATA ports at boot)
#   drivedb (marks the attached drives as supported for the installer)
#   hddboot (installs the boot partition and GRUB on DSM data disks)
# Needs rs6426/download/linux-5.10.55.tar.xz and the unpacked Synology
# icelaked 7.4 toolkit in rs6426/dev/icelaked-kit.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.."
toolchain="$PWD/rs6426/dev/icelaked-kit/usr/local/x86_64-pc-linux-gnu"
kernel_build="$toolchain/x86_64-pc-linux-gnu/sys-root/usr/lib/modules/DSM-7.4/build"
tarball="$PWD/rs6426/download/linux-5.10.55.tar.xz"
work="$PWD/rs6426/dev/fbcon-build"
src="$work/src/drivers/video/fbdev"
for path in "$toolchain/bin/x86_64-pc-linux-gnu-gcc" "$kernel_build/Module.symvers" "$tarball"; do
    [[ -e $path ]] || { echo "Missing $path" >&2; exit 1; }
done
rm -rf "$work/src"
mkdir -p "$src" "$work/out"
tar -xJf "$tarball" -C "$work/src" --strip-components=1 \
    linux-5.10.55/drivers/video/fbdev/core linux-5.10.55/drivers/video/fbdev/edid.h \
    linux-5.10.55/drivers/video/fbdev/efifb.c linux-5.10.55/drivers/video/fbdev/vesafb.c
tar -xJf "$tarball" -O linux-5.10.55/arch/x86/video/fbdev.c > "$src/fbdev.c"
cp scripts/build/fbcon/Kbuild scripts/build/fbcon/efifb_license.c scripts/build/fbcon/efifb_compat.h "$src/"
input="$work/src/input"
mkdir -p "$input"
for file in drivers/hid/hid-generic.c drivers/input/keyboard/atkbd.c \
    drivers/input/serio/i8042.c drivers/input/serio/i8042.h \
    drivers/input/serio/i8042-io.h drivers/input/serio/i8042-x86ia64io.h; do
    tar -xJf "$tarball" -O "linux-5.10.55/$file" > "$input/${file##*/}"
done
cp scripts/build/fbcon/input/Kbuild "$input/"
usb="$work/src/usb"
mkdir -p "$usb"
for file in uhci-hcd.c uhci-hcd.h uhci-debug.c uhci-hub.c uhci-q.c uhci-pci.c \
    ohci-hcd.c ohci-pci.c ohci.h ohci-dbg.c ohci-hub.c ohci-mem.c ohci-q.c pci-quirks.h; do
    tar -xJf "$tarball" -O "linux-5.10.55/drivers/usb/host/$file" > "$usb/$file"
done
cp scripts/build/fbcon/usb/Kbuild "$usb/"
for dir in "$src" "$input" "$usb"; do
    PATH="$toolchain/bin:$PATH" make -C "$kernel_build" M="$dir" ARCH=x86_64 \
        CROSS_COMPILE=x86_64-pc-linux-gnu- -j"$(nproc)" modules
done
for module in "$src"/{fbdev,fb,efifbdrv,vesafb}.ko "$input"/{hid-generic,i8042,atkbd}.ko \
    "$usb"/{uhci-hcd,ohci-hcd,ohci-pci}.ko; do
    cp "$module" "$work/out/"
done
# The toolkit sysroot is missing the kernel UAPI headers (linux/limits.h...);
# fall back to the ones in the kernel build tree.
uapi=(-idirafter "$kernel_build/include/uapi" -idirafter "$kernel_build/arch/x86/include/uapi"
      -idirafter "$kernel_build/arch/x86/include/generated/uapi")
for tool in setconsole bytepatch dtbmap drivedb hddboot; do
    "$toolchain/bin/x86_64-pc-linux-gnu-gcc" -O2 -s -Wall "${uapi[@]}" \
        -o "$work/out/$tool" "scripts/build/fbcon/$tool.c"
done
echo "Framebuffer console modules: $work/out"
