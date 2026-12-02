# Validation record

This record separates image construction from a completed DSM installation. Tests used a disposable local clone and separately obtained model firmware. No generated images or firmware are published here.

## DS923+

- Built the helper binaries and compiled a VGA kernel from a fresh `r1000` `linux-4.4.x` source archive.
- Built a 1 GiB sparse UEFI USB image using that kernel and a patched ramdisk from DSM 7.2.2-72806 inputs.
- Verified the GPT layout and the EFI partition contents: `EFI/BOOT/BOOTX64.EFI`, `boot/grub/grub.cfg`, `boot/zImage`, and `boot/rd.gz`.
- Booted the disposable image in QEMU with OVMF and software emulation. UEFI selected the USB device, GRUB passed the configured arguments, and Linux 4.4.302+ started and detected a network interface. The 50-second check ended before DSM installation or long-term runtime checks.

## DS920+

- Built a 1 GiB sparse UEFI USB image from DSM 7.4.1-90080 inputs and an existing locally built VGA kernel.
- Verified the GPT partition table with `sgdisk -v` and inspected the generated GRUB arguments.
- A fresh DS920+ kernel compilation and full DSM boot were not part of this validation pass.

For physical hardware, verify the target NIC MAC, boot parameters, storage mapping, and recovery path before installing DSM. See [boot and hardware tuning](boot-tuning.md).
