# Validation record

This record separates clean local image-build and QEMU boot checks from operator-supplied physical deployment evidence. Build tests used a clean local clone and separately obtained official Synology inputs with **no** third-party `extra-modules/`. No generated images or firmware are published here.

## DS923+

- Checked prerequisites with `python3 scripts/check-inputs.py ds923 --qemu --netboot` after extracting official `r1000/linux-4.4.x.txz` and DSM 7.2.2-72806 reference inputs (without `extra-modules/`).
- Built the static C helper binaries (`build-tools.sh`) and compiled the custom Linux 4.4.302+ VGA kernel (`build-custom-kernel-4.4.sh`) with EFI framebuffer console, built-in Intel NICs (`igb`, `e1000e`, `e1000`), and PS/2 keyboard (`i8042`, `atkbd`).
- Built both a 1 GiB sparse UEFI USB image (`dsm-usb.img`) and a PXE netboot tree (`ds923-netboot` with `boot/grub/x86_64-efi/core.efi`, `boot/zImage`, `boot/rd.gz`).
- Verified the GPT layout with `sgdisk -v` and `sgdisk -p` (`DSMBOOT`, `SYNOBOOT2`, `DSMLOGS`, `BIOSBOOT`, `DSMTOOLS`).
- Booted the USB image in QEMU with OVMF (`start-ds923-nat.sh`, headless 45-second check):
  - UEFI booted `DSMBOOT`, GRUB loaded Linux 4.4.302+ and the patched ramdisk.
  - Built-in `igb` brought `eth0` up at 1000 Mbps and received a NAT IP (`10.0.2.15`).
  - Built-in `i8042`/`atkbd` registered the PS/2 keyboard, `xhci_hcd`/`usb-storage` attached the USB stick, and `synobios` loaded cleanly as `DS-923+`.
  - `dtbmap` mapped both virtual AHCI disks as `/dev/sata1` and `/dev/sata2` (`DSM install target`), and the guest reached the `installer-root#` prompt with the web installer listening on `http://10.0.2.15:5000` (forwarded to `http://127.0.0.1:15010/`).
  - Full web-installer `.pat` upload and long-term runtime stability were not part of this 45-second automated boot check.

## DS920+

- Checked prerequisites with `python3 scripts/check-inputs.py ds920 --qemu --netboot` after downloading official `7.4-90080/geminilake/linux-4.4.x.txz` and extracting DSM 7.4.1-90080 reference inputs (without `extra-modules/`).
- Built the static C helper binaries (`build-tools.sh`) and compiled the custom Linux 4.4.302+ VGA kernel (`build-custom-kernel-4.4.sh`) with EFI framebuffer console, built-in Intel NICs (`igb`, `e1000e`, `e1000`), and `CONFIG_MODULE_SIG=y` preserved via an auto-generated local build key.
- Built both a 1 GiB sparse UEFI USB image (`dsm-usb.img`) and a multi-model PXE netboot tree (`NETBOOT_SUBDIR=ds920/boot/grub`, producing `ds920/boot/grub/x86_64-efi/core.efi`, `ds920/boot/zImage`, `ds920/boot/rd.gz`).
- Verified the GPT layout with `sgdisk -v` and `sgdisk -p` (`DSMBOOT`, `SYNOBOOT2`, `DSMLOGS`, `BIOSBOOT`, `DSMTOOLS`).
- Booted the USB image in QEMU with OVMF (`start-ds920-nat.sh`, headless 45-second check):
  - UEFI booted `DSMBOOT`, GRUB loaded Linux 4.4.302+ and the patched ramdisk.
  - Stock `usbcore.ko`, `xhci-hcd.ko`, `usb-storage.ko`, `btrfs.ko`, and `synobios.ko` (`DS-920+`) loaded cleanly with no unknown symbols.
  - Built-in `igb` brought `eth0` up at 1000 Mbps and received a NAT IP (`10.0.2.15`).
  - `dtbmap` mapped both virtual AHCI disks as `/dev/sata1` and `/dev/sata2` (`DSM install target`), and the guest reached the `installer-root#` prompt with the web installer listening on `http://10.0.2.15:5000` (forwarded to `http://127.0.0.1:15010/`).
  - Full web-installer `.pat` upload and long-term runtime stability were not part of this 45-second automated boot check.

For physical hardware, verify the target NIC MAC, boot parameters, storage mapping, and recovery path before installing DSM. See [Bare-metal deployment and PXE](deployment.md) and [Boot and hardware tuning](boot-tuning.md).

## Physical deployment evidence

Operator-provided screenshots show a DS923+ profile running DSM 7.4.1-90080 Update 2 with a Healthy status. An SSH terminal screenshot shows Linux 4.4.302+ on `synology_r1000_923+`. This deployment uses a later DSM release than the 7.2.2-72806 inputs used in the disposable DS923+ image-build check above. The screenshots are kept separate from the build test so the two results are not confused.

The images below are original screenshots supplied by the operator. Black rectangles hide hostnames, a LAN address, account names, and application paths. The visible status and kernel text were not regenerated.

**DSM status and version**

![DSM Control Panel showing a Healthy DS923+ profile and DSM version](images/dsm-healthy-redacted.png)

**Kernel reported by the running system**

![Terminal showing Linux 4.4.302+ on the Synology r1000 DS923+ platform](images/kernel-terminal-redacted.png)

**Resource activity**

![htop showing uptime, load, and process activity with identifiers redacted](images/htop-redacted.png)
