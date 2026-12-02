# Validation record

This record separates image construction checks from physical deployment evidence. Build tests used a disposable local clone and separately obtained model firmware. No generated images or firmware are published here.

## DS923+

- Built the helper binaries and compiled a VGA kernel from a fresh `r1000` `linux-4.4.x` source archive.
- Built a 1 GiB sparse UEFI USB image using that kernel and a patched ramdisk from DSM 7.2.2-72806 inputs.
- Verified the GPT layout and the EFI partition contents: `EFI/BOOT/BOOTX64.EFI`, `boot/grub/grub.cfg`, `boot/zImage`, and `boot/rd.gz`.
- As an engineering check, booted the disposable image in QEMU with OVMF and software emulation. UEFI selected the USB device, GRUB passed the configured arguments, and Linux 4.4.302+ started and detected a network interface. The 50-second check ended before DSM installation or long-term runtime checks.

## DS920+

- Built a 1 GiB sparse UEFI USB image from DSM 7.4.1-90080 inputs and an existing locally built VGA kernel.
- Verified the GPT partition table with `sgdisk -v` and inspected the generated GRUB arguments.
- A fresh DS920+ kernel compilation and full DSM boot were not part of this validation pass.

For physical hardware, verify the target NIC MAC, boot parameters, storage mapping, and recovery path before installing DSM. See [boot and hardware tuning](boot-tuning.md).

## Physical deployment evidence

Operator-provided screenshots show a DS923+ profile running DSM 7.4.1-90080 Update 2 with a Healthy status. An SSH terminal screenshot shows Linux 4.4.302+ on `synology_r1000_923+`. This deployment uses a later DSM release than the 7.2.2-72806 inputs used in the disposable DS923+ image-build check above. The screenshots are kept separate from the build test so the two results are not confused.

The images below are original screenshots supplied by the operator. Black rectangles hide hostnames, a LAN address, account names, and application paths. The visible status and kernel text were not regenerated.

**DSM status and version**

![DSM Control Panel showing a Healthy DS923+ profile and DSM version](images/dsm-healthy-redacted.png)

**Kernel reported by the running system**

![Terminal showing Linux 4.4.302+ on the Synology r1000 DS923+ platform](images/kernel-terminal-redacted.png)

**Resource activity**

![htop showing uptime, load, and process activity with identifiers redacted](images/htop-redacted.png)
