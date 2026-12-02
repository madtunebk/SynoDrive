# Getting started

Run all commands from the repository root on an x86_64 Linux host. Start with a disposable QEMU test before touching physical hardware.

> [!WARNING]
> During installation (`Install / Recover DSM`), the patched ramdisk provides an **unauthenticated root shell** on the local console and over **telnet port 23**. Keep the installer on an isolated network. This helper is not installed into the disk-based DSM system.

---

## Step 1: Install host Linux prerequisites

On Debian / Ubuntu:

```bash
sudo apt-get update
sudo apt-get install -y \
    build-essential gcc-12 musl-tools make bc bison flex \
    libssl-dev libelf-dev openssl xz-utils python3 \
    gdisk dosfstools e2fsprogs mtools \
    grub-common grub-pc-bin grub-efi-amd64-bin curl
```

If you also want to test boot images locally in QEMU with UEFI (recommended):

```bash
sudo apt-get install -y qemu-system-x86 qemu-utils ovmf
```

No extra Python packages (`pip`) are required; all Python scripts use the standard library.

---

## Step 2: Download official Synology inputs

Download the matching official DSM `.pat` and Synology GPL kernel source archive (`linux-4.4.x.txz`) for your target model directly from Synology's public archive:

| Model | Platform | DSM release (`.pat`) | Synology GPL kernel source (`linux-4.4.x.txz`) |
| --- | --- | --- | --- |
| **DS923+** | `r1000` | [DSM_DS923+_72806.pat](https://global.synologydownload.com/download/DSM/release/7.2.2/72806/DSM_DS923%2B_72806.pat) ([index](https://archive.synology.com/download/Os/DSM/7.2.2-72806)) | [r1000/linux-4.4.x.txz](https://global.synologydownload.com/download/ToolChain/Synology%20NAS%20GPL%20Source/7.2-72806/r1000/linux-4.4.x.txz) ([index](https://archive.synology.com/download/ToolChain/Synology%20NAS%20GPL%20Source/7.2-72806)) |
| **DS920+** | `geminilake` | [DSM_DS920+_90080.pat](https://global.synologydownload.com/download/DSM/release/7.4.1/90080/DSM_DS920%2B_90080.pat) ([index](https://archive.synology.com/download/Os/DSM/7.4.1-90080)) | [geminilake/linux-4.4.x.txz](https://global.synologydownload.com/download/ToolChain/Synology%20NAS%20GPL%20Source/7.4-90080/geminilake/linux-4.4.x.txz) ([index](https://archive.synology.com/download/ToolChain/Synology%20NAS%20GPL%20Source/7.4-90080)) |

> [!NOTE]
> The patch scripts check exact binary and source patterns. Other DSM builds may fail with an unsupported-kernel assertion. Start with the tested versions above. Keep all downloaded and extracted files local (they are ignored by `.gitignore`) and respect each component's license.

Example download commands (DS923+):

```bash
mkdir -p ds923/download ds923/dev/kernel-src ds923/reference/ds923

curl -fL -o ds923/download/DSM_DS923+_72806.pat \
    'https://global.synologydownload.com/download/DSM/release/7.2.2/72806/DSM_DS923%2B_72806.pat'

curl -fL -o ds923/dev/linux-4.4.x.txz \
    'https://global.synologydownload.com/download/ToolChain/Synology%20NAS%20GPL%20Source/7.2-72806/r1000/linux-4.4.x.txz'
```

For DS920+:

```bash
mkdir -p ds920/download ds920/dev/kernel-src ds920/reference/ds920

curl -fL -o ds920/download/DSM_DS920+_90080.pat \
    'https://global.synologydownload.com/download/DSM/release/7.4.1/90080/DSM_DS920%2B_90080.pat'

curl -fL -o ds920/dev/linux-4.4.x.txz \
    'https://global.synologydownload.com/download/ToolChain/Synology%20NAS%20GPL%20Source/7.4-90080/geminilake/linux-4.4.x.txz'
```

---

## Step 3: Prepare the local input directories

### 3.1 Extract the GPL kernel source

Verify that you downloaded `linux-4.4.x.txz` (not another source tarball from the GPL directory) and extract it under `<model>/dev/kernel-src/`:

```bash
# DS923+ (r1000)
tar -xJf ds923/dev/linux-4.4.x.txz -C ds923/dev/kernel-src
ls ds923/dev/kernel-src/linux-4.4.x/Makefile ds923/dev/kernel-src/linux-4.4.x/synoconfigs/r1000

# DS920+ (geminilake)
tar -xJf ds920/dev/linux-4.4.x.txz -C ds920/dev/kernel-src
ls ds920/dev/kernel-src/linux-4.4.x/Makefile ds920/dev/kernel-src/linux-4.4.x/synoconfigs/geminilake
```

### 3.2 Extract your local DSM `.pat` into `reference/<model>/`

Check the archive format first:

```bash
file ds923/download/DSM_DS923+_72806.pat
```

- If `file` reports a standard `POSIX tar archive`, extract it directly with `tar -xf <file>.pat -C ds923/reference/ds923`.
- Newer DSM 7.x `.pat` files (including 7.2.2-72806 and 7.4.1-90080) report `Synology archive` (encrypted container) rather than a plain tar archive. Unpack your legally obtained `.pat` into `ds923/reference/ds923/` (or `ds920/reference/ds920/`) using an extractor compatible with your release in accordance with applicable terms. This repository does **not** include any extractor, decryption keys, or firmware.

After extraction, the reference directory must contain at least:

```text
ds923/reference/ds923/        (or ds920/reference/ds920/)
├── VERSION
├── model.dtb
├── rd.gz
├── zImage
└── ... (preserve the other extracted files)
```

Keep the original `.pat` file in `<model>/download/`: you will upload it in the DSM web installer during Step 6.

### 3.3 Generate GRUB splash images (and optional recovery tools)

Generate plain 1280x720 GRUB background PNGs under `assets/boot/`:

```bash
python3 scripts/make-splashes.py
```

Optional: if you want extra CLI recovery tools (`mc`, `htop`, `nano`, `testdisk`, `lsblk`, etc.) available in the installer shell, place x64 `.spk` archives (such as SynoCli packages) into `assets/packages/`. The builders skip this partition/tarball automatically if `assets/packages/` is empty or absent.

### 3.4 Verify all prerequisites

Run `scripts/check-inputs.py` before compiling. Add `--qemu` if testing with QEMU and/or `--netboot` if building a PXE tree:

```bash
python3 scripts/check-inputs.py ds923 --qemu
# Or for DS920+:
python3 scripts/check-inputs.py ds920 --qemu
```

Fix every item reported as missing before proceeding.

---

## Step 4: Build the helper binaries and custom VGA kernel

Replace `ds923` with `ds920` for DS920+.

### 4.1 Compile the static C helpers

```bash
bash ds923/scripts/build-tools.sh
```

This compiles `setconsole`, `bytepatch`, `dtbmap`, `drivedb`, and `hddboot` statically with `musl-gcc` into `ds923/dev/fbcon-build/out/`.

### 4.2 Patch and compile the custom Linux 4.4 VGA kernel

```bash
bash ds923/scripts/build-custom-kernel-4.4.sh
```

What this script does to your local `dev/kernel-src/linux-4.4.x/` tree:

1. Disables Synology's `ramdisk_check_failed` guard (`init/initramfs.c`) so the patched ramdisk can hand over to installed DSM.
2. Removes the `synoboot` mount restriction (`fs/namespace.c`) so virtual/USB/RAM `synoboot` devices mount cleanly.
3. Re-enables Linux Virtual Terminals (`drivers/tty/vt/vt.c`) so a local display works after GRUB handoff.
4. *(DS920+ only)* Exposes `gSynoCastratedXhcAddr`, `gSynoCastratedXhcPortBitmap` (`kernel/sysctl.c`), and `syno_cpu_temperature` (`drivers/hwmon/coretemp.c`) so stock `usbcore.ko` and `synobios.ko` load without unknown-symbol errors, and enables `CONFIG_SYNO_SMBUS_HDD_POWERCTL=y`.
5. Enables EFI framebuffer console (`CONFIG_EFI_STUB`, `CONFIG_FB`, `CONFIG_FB_EFI`, `CONFIG_FB_SIMPLE`, `CONFIG_X86_SYSFB`, `CONFIG_FRAMEBUFFER_CONSOLE`, `CONFIG_FONT_8x16`), built-in Intel Ethernet drivers (`CONFIG_IGB`, `CONFIG_E1000E`, `CONFIG_E1000`), and PS/2 keyboard support (`CONFIG_INPUT_KEYBOARD`, `CONFIG_KEYBOARD_ATKBD`, `CONFIG_SERIO_I8042` on DS923+; already enabled on DS920+).
6. Compiles `bzImage` with `gcc-12` and writes `dev/fbcon-build/out/zImage-<model>-vga`.

> [!TIP]
> `build-custom-kernel-4.4.sh` patches files inside `dev/kernel-src/linux-4.4.x/` in place. Keep your `linux-4.4.x.txz` tarball if you want a clean tree for future experiments.

*(Alternative stock-kernel path: if you intentionally want to patch Synology's stock `zImage` binary instead of compiling a VGA kernel, run `bash ds923/scripts/build-efifb-4.4.sh` first so `efifb_ds923.ko` exists, and omit `--kernel` when building the image. Note that stock kernels without `extra-modules/` only include the vendor's original NIC driver, `r8168.ko`.)*

---

## Step 5: Build the UEFI USB image (or PXE netboot tree)

### UEFI USB image (1 GiB sparse GPT image)

For a disposable QEMU test (defaults to example MAC `525400923001`):

```bash
python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --usb ds923/dev/ds923-runtime/dsm-usb.img
```

For a **physical machine**, always set `DSM_BOOT_MAC` to that machine's unique 12-hex-digit NIC MAC (no colons), and decide whether to keep or omit `DSM_CPU_IDLE_ARGS` (see [boot and hardware tuning](boot-tuning.md)):

```bash
DSM_BOOT_MAC=525400000001 python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --usb ds923/dev/ds923-runtime/dsm-usb.img
```

Inspect the generated GPT layout and EFI files before booting or flashing:

```bash
sgdisk -v ds923/dev/ds923-runtime/dsm-usb.img
sgdisk -p ds923/dev/ds923-runtime/dsm-usb.img
```

The image contains five partitions:
- Partition 1 (`DSMBOOT`, 128 MiB FAT32 ESP): `EFI/BOOT/BOOTX64.EFI`, `boot/grub/grub.cfg`, `boot/zImage`, `boot/rd.gz`, splashes, font.
- Partition 2 (`SYNOBOOT2`, 128 MiB ext2): `zImage`, `rd.gz`, `VERSION`.
- Partition 3 (`DSMLOGS`, FAT32): installer log destination and `hddboot/` bundle for stickless HDD boot.
- Partition 4 (`BIOSBOOT`, ~1 MiB): BIOS boot slot.
- Partition 5 (`DSMTOOLS`, 448 MiB ext4): populated only when `assets/packages/*.spk` files are present.

### PXE netboot tree

```bash
python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --netboot ds923/dev/ds923-netboot
```

Pass `--disable-ncq` to add `libata.force=noncq` if a controller or VM needs NCQ disabled. See [Bare-metal deployment and PXE](deployment.md) for flashing USB media and configuring a PXE server.

---

## Step 6: Test end-to-end in QEMU NAT

The NAT test script creates a UEFI USB image (if missing), two 24 GiB sparse QCOW2 disks under `<model>/dev/<model>-runtime/`, and starts QEMU with OVMF:

```bash
bash ds923/scripts/start-ds923-nat.sh
# Or for DS920+:
bash ds920/scripts/start-ds920-nat.sh
```

Use `DSM_DISPLAY=none` for headless serial-only testing (`DSM_DISPLAY=sdl` is the default). Use `DSM_NAT_NO_FORWARD=1` to omit localhost port forwards.

### Walkthrough inside the VM

1. **GRUB menu**: On blank disks, select **`Install / Recover DSM`**. (After DSM is installed, let GRUB boot the default **`Run DSM`** entry.)
2. **Early boot and console**: Watch the VGA display or serial terminal. Once the installer shell prompt (`installer-root# `) appears, run `hw-check` to confirm:
   - The AHCI controller and two `DSMTEST-HDD` install targets are detected.
   - `eth0` has an IPv4 address (`10.0.2.15` under QEMU user-mode NAT).
3. **Web installer**: Open `http://127.0.0.1:15010/` in your host browser, upload your local `.pat` file from `<model>/download/`, and complete the installation wizard.
4. **Reboot into DSM**: When the installer finishes, it writes the stickless HDD boot partition onto the disks and reboots. Choose **`Run DSM`** in GRUB (or let the 5-second timeout run) and reconnect to `http://127.0.0.1:15010/`.

---

## Step 7: Verify repository syntax before changes

```bash
find scripts ds920/scripts ds923/scripts -name '*.sh' -print0 | xargs -0 -n1 bash -n
python3 -m compileall -q scripts ds920/scripts ds923/scripts
```

Syntax validation alone does not prove bootability; always test changes on a disposable QEMU image before deploying to physical hardware.
