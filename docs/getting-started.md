# Getting started

Run all commands from the repository root on Linux. Start with a disposable QEMU setup. The scripts can generate large disk images and patch local copies of kernel source and ramdisks.

During installation, the patched ramdisk provides an unauthenticated root shell on the local console and over telnet port 23. Keep the installer on an isolated network. This helper is not installed into the disk-based DSM system.

## Tested input versions

| Model | DSM archive | Kernel source platform |
| --- | --- | --- |
| DS920+ | [DSM 7.4.1-90080](https://archive.synology.com/download/Os/DSM/7.4.1-90080), `DSM_DS920+_90080.pat` | [Synology GPL source 7.4-90080](https://archive.synology.com/download/ToolChain/Synology%20NAS%20GPL%20Source/7.4-90080), `linux-4.4.x.txz` for `geminilake` |
| DS923+ | [DSM 7.2.2-72806](https://archive.synology.com/download/Os/DSM/7.2.2-72806), `DSM_DS923+_72806.pat` | [Synology GPL source 7.2-72806](https://archive.synology.com/download/ToolChain/Synology%20NAS%20GPL%20Source/7.2-72806), `linux-4.4.x.txz` for `r1000` |

The patch scripts match specific binary patterns. Other DSM builds may stop with an unsupported-kernel assertion. Start with the versions above.

## Inputs you supply locally

| Local path | Used for |
| --- | --- |
| `ds920/reference/ds920/` or `ds923/reference/ds923/` | Model firmware files extracted from a DSM release, including `zImage`, `rd.gz`, and `VERSION` |
| `ds920/dev/kernel-src/linux-4.4.x/` or `ds923/dev/kernel-src/linux-4.4.x/` | Matching kernel source, if building a VGA kernel |
| `assets/boot/splash-720p.png` and `assets/boot/splash-maintenance-720p.png` | GRUB splash art; generate plain versions with `python3 scripts/make-splashes.py` |
| `assets/packages/*.spk` | Optional recovery tools packaged into boot media |

Extract the model `.pat` you downloaded into the matching `reference/` directory. At minimum, this build path reads `zImage`, `rd.gz`, `VERSION`, and `model.dtb` from that directory; preserve the other extracted files for model-specific behavior. Some PAT releases use a Synology archive format rather than an ordinary tarball, so use an extractor compatible with your legally obtained release. This repository does not include an extractor, decryption keys, or firmware. Keep all extracted files local and check their individual licenses.

Extract the matching Synology `linux-4.4.x.txz` under the model's `dev/kernel-src/` directory so its `linux-4.4.x/Makefile` and `linux-4.4.x/synoconfigs/geminilake` or `r1000` exist. For example, after downloading the **r1000** archive to your own machine:

```bash
mkdir -p ds923/dev/kernel-src
tar -xJf /path/to/r1000-linux-4.4.x.txz -C ds923/dev/kernel-src
python3 scripts/make-splashes.py
python3 scripts/check-inputs.py ds923
```

Use the **geminilake** archive and `ds920/dev/kernel-src/` for DS920+. `check-inputs.py` lists missing local files and host commands. Add `--netboot` when preparing a PXE build. Do not copy vendor inputs into Git.

## Host tools

The scripts call Python 3, Bash, QEMU, OVMF, `grub-mkstandalone`, `grub-mknetdir`, `grub-mkimage`, `sgdisk`, `mkfs.vfat`, `mkfs.ext2`, `mkfs.ext4`, `mtools` (`mmd` and `mcopy`), `dd`, `tar`, `make`, GCC 12, and `musl-gcc`. Install the packages that provide these commands for your Linux distribution. Kernel builds also require the dependencies of the matching Synology kernel source, such as a C compiler, `bison`, `flex`, OpenSSL headers, and ELF headers.

## Example: DS923+ QEMU NAT test

After supplying the inputs above:

```bash
bash ds923/scripts/start-ds923-nat.sh
```

On first run, this builds helper binaries, patches the local kernel source, compiles a VGA kernel with the `r1000` configuration, creates a patched ramdisk and UEFI USB image, and creates two 24 GB sparse QEMU disks in `ds923/dev/ds923-runtime/`. The web installer is forwarded to `http://127.0.0.1:15010/`. The script selects KVM when available and otherwise uses software emulation. Use `DSM_NAT_NO_FORWARD=1` to omit the port forwards.

For DS920+, use `bash ds920/scripts/start-ds920-nat.sh` with the corresponding DS920+ inputs and `geminilake` kernel configuration. The kernel scripts modify the extracted source tree; use a fresh copy for each experiment.

## Build without starting QEMU

```bash
bash ds923/scripts/build-tools.sh
bash ds923/scripts/build-custom-kernel-4.4.sh
python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --usb ds923/dev/ds923-runtime/dsm-usb.img
```

`build-ds923.py --netboot DIR` creates a PXE tree instead of a USB image. The DS920+ script has the same `--usb`, `--netboot`, `--kernel`, and `--disable-ncq` options. Choose an output path inside `dev/` so Git ignores the generated files.

## Verify the source before use

```bash
find scripts ds920/scripts ds923/scripts -name '*.sh' -print0 | xargs -0 -n1 bash -n
python3 -m compileall -q scripts ds920/scripts ds923/scripts
```

The second command creates ignored `__pycache__` directories. Syntax checks do not prove that a boot image is safe or bootable; test with disposable images before using physical hardware.
