# Script reference

The model scripts under `ds920/scripts/` and `ds923/scripts/` follow the same basic layout. Replace `ds923` with `ds920` in the examples when using DS920+ inputs.

| Script | Purpose and output |
| --- | --- |
| `build-tools.sh` | Compiles shared C helpers into `ds923/dev/fbcon-build/out/` with `musl-gcc`. |
| `build-custom-kernel-4.4.sh` | Patches local kernel source, enables framebuffer console options, and builds a VGA kernel under `dev/fbcon-build/out/`. |
| `patch-ds923-kernel.py` | Patches the local reference kernel into `dev/ds923-runtime/`. |
| `patch-ds923-rd.py` | Patches the local reference ramdisk into `dev/ds923-runtime/`. |
| `build-ds923.py` | Builds a UEFI USB image by default, or a PXE tree with `--netboot DIR`. |
| `create-ds923-boot-media.py` | Creates a writable QEMU synoboot image from local generated files. |
| `start-ds923-nat.sh` | Starts a UEFI QEMU VM with user-mode NAT and disposable sparse disks. |
| `start-ds923.sh` | Starts a direct-kernel QEMU test; `--installer`, `--run`, and `--usb` select the boot mode. |

`build-ds923.py` and `build-ds920.py` accept `--kernel FILE` for an existing kernel and `--disable-ncq` to add `libata.force=noncq` to generated boot entries. Without `--kernel`, they patch the reference kernel; DS920+ also uses an existing local VGA kernel when available.

Both builders accept `DSM_BOOT_MAC` (12 hexadecimal digits) and `DSM_CPU_IDLE_ARGS` through the environment. The defaults suit a single QEMU test; set a unique MAC and review CPU idle settings for each physical machine. See [boot and hardware tuning](boot-tuning.md).

## Shared tools

| Path | Purpose |
| --- | --- |
| `scripts/core/` | Early boot storage mapping, console, hardware checks, installer logs, and drive database helpers. These are embedded by the model build scripts. |
| `scripts/hddboot/` | Boot partition creation and repair on DSM system disks. These scripts can modify disk boot structures. |
| `scripts/qemu/` | QEMU disk synchronization and a local log receiver. |
| `scripts/network/push-pxe.sh` | Builds or uploads a model PXE tree over SSH. Requires `PXE_HOST` and `PXE_HTTP`; optional `PXE_ROOT` changes the remote directory. |
| `scripts/network/router-pxe.sh` | Starts or stops TFTP and nginx on a specific router layout. Requires `PXE_ADDR`; review interface names and `/opt` paths before use. |
| `scripts/build/build-fbcon.sh` | Builds framebuffer modules for a separate RS6426xs+ experiment. Requires a local `rs6426/` source and toolkit tree, which is not included. |

Example PXE upload after a local build:

```bash
PXE_HOST=your-pxe-host PXE_HTTP=http://your-pxe-host:8080 \
    bash scripts/network/push-pxe.sh ds923 --full
```

`--build` rebuilds the tree first. `--full` replaces the remote tree, so inspect `PXE_ROOT`, `PXE_HOST`, and the script before using it. The generated tree includes firmware-derived kernel and ramdisk files; do not publish it as part of this source repository.
