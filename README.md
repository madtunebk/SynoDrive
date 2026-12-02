# DSM boot experiments

Source scripts for local DS920+ and DS923+ boot experiments with QEMU, UEFI USB images, and PXE. This repository is a **source-only copy**: it does not contain DSM firmware, packages, disk images, downloaded kernel source, boot media, device logs, or credentials.

## Start here

1. Read [Getting started](docs/getting-started.md) for the tested DSM versions, official source links, local input layout, kernel compilation, tools, and a QEMU example.
2. Use the [script reference](docs/script-reference.md) to choose a build or boot path.
3. Check [boot and hardware tuning](docs/boot-tuning.md) before deploying an image on physical hardware.
4. Read [publishing and licensing](docs/publishing.md) before sharing any generated output or adding files.

The [validation record](docs/validation.md) states what was built and booted in a disposable test, and what remains untested.

The scripts expect your own legally obtained DSM files under `ds920/reference/ds920/` or `ds923/reference/ds923/`. They may modify local disk images, kernel source, or a PXE server. Review paths and commands for your environment before execution.

## Repository layout

| Path | Purpose |
| --- | --- |
| `ds920/scripts/`, `ds923/scripts/` | Model-specific kernel, ramdisk, image, and QEMU scripts |
| `scripts/build/` | Shared build helpers and C source |
| `scripts/core/` | Early boot and installer helpers |
| `scripts/hddboot/` | Disk boot installation and repair helpers |
| `scripts/network/` | PXE server and upload scripts |
| `scripts/qemu/` | Shared QEMU and log collection helpers |

The `dev/`, `reference/`, `download/`, `assets/`, and log directories are local inputs or outputs and are intentionally absent. Generated artifacts are ignored by Git.

## Scope

These are experimental scripts for isolated test systems. They have not been packaged as a portable installer. Some paths and hardware choices are model specific. During installation, the console helper gives unauthenticated root access on the local console and over telnet port 23. Use it only on an isolated network. The helper is not installed into DSM on the disks.

This project is independent of Synology and is not endorsed by it.

## License

The original scripts and documentation are dedicated to the public domain under [the Unlicense](UNLICENSE). Files with `SPDX-License-Identifier: GPL-2.0` remain under [GPL-2.0-only](LICENSES/GPL-2.0-only.txt), including the C helpers in `scripts/build/fbcon/`. The public copy omits the NVMe panel helper adapted from another project; users can supply a separately licensed local copy if needed. No license here applies to Synology or other third-party inputs.
