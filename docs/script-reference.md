# Script reference

The model scripts under `ds920/scripts/` and `ds923/scripts/` follow the same layout. Replace `ds923` with `ds920` when working with DS920+ (`geminilake`) inputs.

## Model scripts (`ds923/scripts/` and `ds920/scripts/`)

| Script | Purpose and output |
| --- | --- |
| `build-tools.sh` | Compiles shared C helpers (`setconsole`, `bytepatch`, `dtbmap`, `drivedb`, `hddboot`) statically with `musl-gcc` into `dev/fbcon-build/out/`. |
| `build-custom-kernel-4.4.sh` | Patches local `dev/kernel-src/linux-4.4.x/`, enables EFI framebuffer console + Intel NICs (`igb`, `e1000e`, `e1000`) + PS/2 keyboard (and `MY_DEF_HERE` symbols on DS920+), and compiles `dev/fbcon-build/out/zImage-<model>-vga`. |
| `build-efifb-4.4.sh` | Optional alternative for the stock-kernel path: compiles out-of-tree `efifb_<model>.ko` into `dev/fbcon-build/out/`. Not needed when using the custom VGA kernel (`DSM_BUILTIN_FB=1`). |
| `patch-<model>-kernel.py` | Binary-patches the stock reference `zImage` into `dev/<model>-runtime/zImage-<model>` (used only when no VGA kernel is supplied or present). |
| `patch-<model>-rd.py` | Patches the stock reference `rd.gz` into `dev/<model>-runtime/rd-<model>.gz`, embedding early-boot scripts, static helpers, DTB GPIO stripping, `synobios` hardware stubs, and optional `extra-modules/*.ko`. |
| `build-<model>.py` | Builds a 1 GiB sparse UEFI USB image (`--usb FILE`, default `dev/<model>-runtime/dsm-usb.img`) or a PXE netboot tree (`--netboot DIR`). |
| `create-<model>-boot-media.py` | Creates a writable QEMU `synoboot.img` from local generated files (used by `start-<model>.sh` direct-kernel modes). |
| `start-<model>-nat.sh` | Builds the VGA kernel/USB image if missing, creates two 24 GiB sparse QCOW2 disks, and launches a UEFI OVMF QEMU VM with localhost-only NAT forwards (`127.0.0.1:15010 -> :5000`, `127.0.0.1:12333 -> :23`). |
| `start-<model>.sh` | Launches QEMU in direct-kernel (`--installer`, `--run`) or UEFI USB (`--usb`) mode with localhost-only forwards (`5000`, `2222`, `2323`). |
| `qemu-sync-hdd.sh` | Embedded into the patched ramdisk; copies mapped `model.dtb`, drive DB helper, `hdd-boot-guard.service`, `console-redirect.service`, and hardware workarounds into the installed DSM root before handover. |

### `build-ds923.py` and `build-ds920.py` options and environment variables

- `--kernel FILE`: use a specific kernel image (sets `DSM_BUILTIN_FB=1` when patching the ramdisk). If omitted, both builders automatically use `dev/fbcon-build/out/zImage-<model>-vga` if present, otherwise they binary-patch stock `zImage`.
- `--usb FILE`: output path for the UEFI USB image (default `dev/<model>-runtime/dsm-usb.img`).
- `--netboot DIR`: build a PXE TFTP/HTTP directory tree instead of a USB image.
- `--disable-ncq`: append `libata.force=noncq` to generated GRUB entries.
- `DSM_BOOT_MAC`: 12 hexadecimal digits without separators (default `525400923001`). Written as `mac1=` on DS920+ and `macs=` on DS923+.
- `DSM_CPU_IDLE_ARGS`: CPU idle kernel arguments (default `idle=nomwait processor.max_cstate=1`). Set to `''` to omit both flags.
- `NETBOOT_SUBDIR`: GRUB subdirectory baked into `core.efi` for `--netboot` builds (default `boot/grub`; use `ds920/boot/grub` when serving both DS920+ and DS923+ from one TFTP root).

### QEMU launcher environment variables

- `DSM_DISPLAY`: QEMU display backend (`sdl` default in `start-*-nat.sh`; set `DSM_DISPLAY=none` for headless serial output).
- `DSM_NAT_NO_FORWARD=1`: disable localhost port forwarding in `start-*-nat.sh`.
- `DSM_BOOT_IMAGE`: override the USB image path used by `start-*-nat.sh`.
- `DSM_TAP`: optional TAP interface name for `start-*.sh`.

---

## Shared tools (`scripts/`)

| Path | Purpose |
| --- | --- |
| `scripts/check-inputs.py` | Verifies local inputs and host tools for `ds920` or `ds923`. Accepts `--netboot` and `--qemu`. |
| `scripts/make-splashes.py` | Generates plain 1280x720 GRUB splash PNGs in `assets/boot/` without external libraries or copyrighted artwork. |
| `scripts/core/` | Embedded by model ramdisk patchers: `storage-map.sh`, `synoboot-alias.sh`, `hw-check.sh`, `installer-console.sh`, `installer-save-logs.sh`, `load-console.sh`, `syno-drive-db.sh`, plus standalone `patch-installed-drive-db.py`. |
| `scripts/hddboot/hdd-boot-setup.sh` | Installs the 64 MiB FAT32 boot partition (`DSMHDD`) and GRUB loaders onto DSM system disks in `/dev/md0`. |
| `scripts/hddboot/hdd-boot-guard.sh` | Runs inside installed DSM via `hdd-boot-guard.service` to restore slot-4 disk boot partitions from `/usr/local/hddboot/`. |
| `scripts/hddboot/hdd-boot-update-prep.sh` | Prepares `/upd@te` with `noflashupdate` and stages updated kernel/ramdisk files on HDD-booted systems. |
| `scripts/network/push-pxe.sh` | Builds (`--build`) and uploads (`--full` or kernel/ramdisk only) a model PXE tree over SSH. Requires `PXE_HOST` and `PXE_HTTP`; optional `PXE_ROOT` (default `/opt/pxe/tftp`). |
| `scripts/network/router-pxe.sh` | Starts/stops TFTP (`dnsmasq`) and HTTP (`nginx` on `:8080`) on an Entware-based router USB stick. Requires `PXE_ADDR`; review interface names and firewall rules before use. |
| `scripts/qemu/qemu-updater.sh` | Wraps Synology's installer `updater` in the ramdisk to skip vendor flash/BIOS updates and run `hdd-boot-setup`. |
| `scripts/qemu/sharefs-logs.py` | Minimal local HTTP receiver for capturing installer logs during QEMU tests. |

### Legacy / separate-experiment scripts

These files are kept in the tree as shared references from an earlier RS6426xs+ (Linux 5.10.55) experiment and are **not** required for DS920+ or DS923+ builds:

- `scripts/build/build-fbcon.sh` and `scripts/build/fbcon/{Kbuild,efifb_compat.h,efifb_license.c,input/Kbuild,usb/Kbuild}` (requires an external local `rs6426/` source and toolkit tree, not included).
- `scripts/hddboot/hdd-boot-repatch.sh` (references `patch-rs6426-*.py`; not invoked by `ds920` or `ds923` `qemu-sync-hdd.sh`).
- `scripts/qemu/qemu-sync-hdd.sh` (RS6426xs+ variant; DS920+ and DS923+ use `ds920/scripts/qemu-sync-hdd.sh` and `ds923/scripts/qemu-sync-hdd.sh` instead).
