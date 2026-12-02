# SynoDrive — Source-Only DSM Boot Guide and Tools

Source scripts and step-by-step documentation for local **DS920+** (`geminilake`) and **DS923+** (`r1000`) Synology DSM boot experiments with **QEMU**, **UEFI USB images**, **UEFI PXE netboot**, and **stickless HDD boot**.

This repository is a **source-only copy**: it contains **no** DSM `.pat` files, extracted firmware, `.spk` packages, prebuilt `.ko` modules, disk images, downloaded kernel source, decryption keys, device logs, or credentials. Every build starts from official Synology downloads that you supply locally.

## Documentation

| Guide | What it covers |
| --- | --- |
| [Getting started](docs/getting-started.md) | Host Linux packages, exact official Synology archive URLs, local input layout, helper and VGA kernel compilation, USB/PXE image creation, and a full QEMU NAT walkthrough |
| [Bare-metal deployment and PXE](docs/deployment.md) | BIOS/UEFI checklist, flashing a USB drive safely, PXE (`dnsmasq` + `nginx`) setup, bare-metal installation, stickless HDD boot, troubleshooting, and recovery |
| [Boot and hardware tuning](docs/boot-tuning.md) | Per-machine MAC addresses, CPU idle boot flags, persistent GRUB edits with the HDD boot guard, drive compatibility DB, DS920+ framebuffer module conflicts, optional CPU scaling/sensors, and verification |
| [Script reference](docs/script-reference.md) | Every model and shared script, CLI options, environment variables, and generated paths |
| [Validation record](docs/validation.md) | What was built and boot-tested from clean inputs, separated from operator-supplied physical deployment screenshots |
| [Publishing and licensing](docs/publishing.md) | Pre-push legal/privacy checklist, SPDX licensing breakdown, and third-party boundaries |

## Architecture overview

```text
  UEFI USB stick  ──or──  UEFI PXE (TFTP core.efi + HTTP :8080)
                               │
                               ▼
                 GRUB (Run DSM / Install or Recover DSM)
                               │
                               ▼
       Custom Linux 4.4 VGA kernel (EFI fbcon + Intel NICs + keyboard)
         + Patched ramdisk (dtbmap, synoboot-alias, hw-check, hddboot)
                               │
              ┌────────────────┴────────────────┐
              ▼                                 ▼
     Install / Recover DSM                  Run DSM
   (web installer on :5000 +         (normal DSM boot; HDD boot
    stickless HDD boot setup)         guard preserves boot slot 4)
```

## Repository layout

| Path | Purpose |
| --- | --- |
| `ds920/scripts/`, `ds923/scripts/` | Model-specific kernel, ramdisk, USB/PXE builder, and QEMU scripts |
| `scripts/check-inputs.py` | Verifies local Synology inputs and host tools before building |
| `scripts/make-splashes.py` | Generates plain 720p GRUB splash PNGs with no external dependencies |
| `scripts/build/` | Shared C helper sources (`setconsole`, `bytepatch`, `dtbmap`, `drivedb`, `hddboot`) |
| `scripts/core/` | Early boot storage mapping, synoboot emulation, console, hardware checks, and drive DB helpers |
| `scripts/hddboot/` | Stickless HDD boot partition creation and automatic guard scripts |
| `scripts/network/` | PXE upload (`push-pxe.sh`) and router helper (`router-pxe.sh`) |
| `scripts/qemu/` | Shared QEMU helpers and local log receiver |

Local input and output directories (`dev/`, `reference/`, `download/`, `assets/`, `logs/`) are intentionally absent and ignored by `.gitignore`.

## Security and scope

> [!WARNING]
> During installation (`Install / Recover DSM` / `force_junior`), the patched ramdisk opens an **unauthenticated root shell** on the local console and over **telnet port 23**. Run the installer only on an isolated test network or localhost-forwarded QEMU. The installer console is never installed into disk-based DSM.

- These are experimental scripts for isolated test systems, not a packaged consumer installer.
- Review all paths, device names, MAC addresses, and boot arguments before running commands against physical hardware or disks.
- This project is independent of Synology Inc. and is not affiliated with or endorsed by Synology. *Synology*, *DSM*, *DS920+*, and *DS923+* are trademarks of Synology Inc.

## License

- Original scripts and documentation are dedicated to the public domain under [the Unlicense](UNLICENSE).
- Files carrying `SPDX-License-Identifier: GPL-2.0` (including the C helpers in `scripts/build/fbcon/`) remain under [GPL-2.0-only](LICENSES/GPL-2.0-only.txt).
- The public repository omits the NVMe storage panel helper adapted from another project; users who want NVMe system-disk experiments must supply a separately licensed local copy.
- No license in this repository applies to Synology firmware, Synology open-source packages, or other third-party material.
