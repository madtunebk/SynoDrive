# Boot and hardware tuning

These are reusable findings from local DS920+ and DS923+ tests. They are separate from the basic QEMU image build. Hardware-specific changes should be made in a disposable image and verified on the target machine before installation.

## Included in the build scripts

- The DS920+ VGA kernel build enables the `e1000` and `e1000e` drivers and exposes Synology symbols needed by stock USB and hardware modules. If `usbcore.ko` or `synobios.ko` reports unknown symbols, check that the ramdisk and kernel came from the same model and build path.
- The DS920+ ramdisk patch handles `model.dtb`, `model_r1.dtb`, and `model_r2.dtb`. The early `storage-map.sh` helper maps available drive controller paths at boot. A missing disk may still require a matching driver or a hardware-specific investigation.
- The model image builders create a GRUB recovery bundle. The HDD boot guard can restore a disk boot partition from that bundle after DSM modifies it.

## Set a unique boot MAC for each physical machine

The image builders default to a generic QEMU MAC. Set `DSM_BOOT_MAC` to the target machine's 12 hexadecimal MAC digits, without colons, when generating boot media for a physical machine. For example:

```bash
DSM_BOOT_MAC=525400000001 python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --usb ds923/dev/ds923-runtime/dsm-usb.img
```

Replace the example value with the target NIC's actual MAC. The DS920+ builder writes it as `mac1=`; the DS923+ builder writes it as `macs=`. A unique value per machine avoids collisions when multiple systems boot on one network. Inspect the generated GRUB configuration before deployment.

## CPU idle boot arguments

The builders default to `idle=nomwait processor.max_cstate=1`, which was used during older-kernel boot testing. On some physical systems, these arguments restrict CPU idle states and affect power behavior. To omit them while generating an image for a tested target, set the variable to an empty string:

```bash
DSM_BOOT_MAC=525400000001 DSM_CPU_IDLE_ARGS='' \
    python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --usb ds923/dev/ds923-runtime/dsm-usb.img
```

Choose the setting from observed stability on your hardware. Check `/proc/cmdline` and `/sys/devices/system/cpu/cpuidle/current_driver` after boot. Keep a working USB or PXE recovery path when changing boot parameters.

## Keep HDD boot changes persistent

The HDD boot guard uses `/usr/local/hddboot/hdd-boot.img` as its recovery image. Editing only an installed HDD's `grub.cfg` can be undone by the guard. Rebuild the USB or PXE boot bundle with the intended MAC and CPU idle arguments, then update the recovery bundle using a tested maintenance procedure. Avoid copying one machine's bundle to another: it may contain that machine's MAC and boot settings.

## Optional post-install checks

- On DS920+ with a custom framebuffer kernel, `systemd-modules-load.service` may report duplicate framebuffer symbols if DSM loads its own video modules. Diagnose the reported module first; an override in `/etc/modules-load.d/` is specific to the installed kernel and graphics requirements.
- For drive compatibility diagnostics, `scripts/core/syno-drive-db.sh` can update the installed compatibility database. Review it before running as root, then use DSM's disk compatibility check for your release.
- CPU frequency governors and hardware monitor modules must match the running kernel and hardware. The local maintenance experiments did not establish a portable configuration. Build such modules from the exact deployed kernel tree and test each target separately.
- The adapted NVMe storage panel helper is omitted from this public repository. NVMe system installation is experimental and needs separately licensed support and target-specific validation.

## Example: Intel hardware monitoring

The operator supplied this sensor snapshot from an Intel test machine. It illustrates how CPU, PCH, and fan readings can be checked after boot. Values and alarm thresholds depend on the board and sensor driver; they are not recommended settings for another machine.

![Terminal sensor readings on an Intel test machine with the terminal title redacted](images/intel-sensors-redacted.png)
