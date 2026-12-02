# Boot and hardware tuning

These are reusable findings and maintenance procedures from local DS920+ and DS923+ deployments. They are separate from the basic QEMU image build. Test hardware-specific changes on a disposable image or during a maintenance window with a working USB/PXE recovery path.

---

## 1. Included automatically by the build scripts

- **DS920+ custom VGA kernel**: patches `MY_DEF_HERE` in `kernel/sysctl.c` and `drivers/hwmon/coretemp.c` so stock `usbcore.ko` and `synobios.ko` resolve all required Synology symbols, enables `CONFIG_SYNO_SMBUS_HDD_POWERCTL`, and builds in `igb`, `e1000e`, and `e1000`.
- **DS923+ custom VGA kernel**: enables EFI framebuffer console plus built-in `igb`, `e1000e`, `e1000`, and PS/2 keyboard (`i8042` + `atkbd`) drivers so QEMU and common x86 hardware work without third-party `extra-modules/`.
- **Dynamic storage mapping**: `storage-map.sh` runs `dtbmap` across `/etc.defaults/model*.dtb` and `/var/run/model*.dtb` at early boot to map the machine's SATA controller PCIe paths into the model DTB (and strips Synology GPIO detect/power pins from `model.dtb`, `model_r1.dtb`, and `model_r2.dtb` on DS920+).
- **Stickless HDD boot guard**: `hdd-boot-guard.service` preserves the 64 MiB FAT32 boot partition (`DSMHDD`, slot 4) on DSM system disks using the recovery bundle in `/usr/local/hddboot/`.

---

## 2. Set a unique boot MAC for each physical machine

The image builders default to a generic QEMU MAC (`525400923001`). Set `DSM_BOOT_MAC` to the target machine's 12 hexadecimal MAC digits (without colons) when generating boot media for physical hardware:

```bash
DSM_BOOT_MAC=525400000001 python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --usb ds923/dev/ds923-runtime/dsm-usb.img
```

Replace the example value with the target NIC's actual MAC. The DS920+ builder writes `mac1=`; the DS923+ builder writes `macs=`. Both also pass `skip_vender_mac_interfaces=0,1,2,3,4,5,6,7` so multi-node deployments avoid MAC/ARP collisions.

---

## 3. CPU idle boot arguments (`DSM_CPU_IDLE_ARGS`)

The builders default to `idle=nomwait processor.max_cstate=1`.

- **Why it is the default**: Linux 4.4 on some AMD Zen systems can freeze when entering deep CPU C-states (`mwait` / C6). Keeping this default is a conservative starting point for first boot and QEMU testing.
- **When to remove it**: On physical Intel systems (or AMD systems whose BIOS already handles C-states safely), restricting `max_cstate=1` prevents deeper idle states and can raise idle temperature and fan speed. To omit both flags when generating an image:

```bash
DSM_BOOT_MAC=525400000001 DSM_CPU_IDLE_ARGS='' \
    python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --usb ds923/dev/ds923-runtime/dsm-usb.img
```

> [!WARNING]
> Do not enable deep CPU C-states in BIOS on an AMD Zen machine without controlled testing if that board previously froze under Linux 4.4 idle states. Always keep a working USB or PXE recovery path when changing boot parameters.

After booting, check `/proc/cmdline` and `/sys/devices/system/cpu/cpuidle/current_driver`.

---

## 4. Keep HDD boot changes persistent

On stickless HDD-booted systems, `hdd-boot-guard.service` compares each disk's boot partition against `/usr/local/hddboot/hdd-boot.img` at startup and shutdown and restores mismatches. **Editing only the physical partition (`/dev/sata1p4`) will be reverted by the guard.**

You can either rebuild the USB/PXE boot bundle with the intended `DSM_BOOT_MAC` and `DSM_CPU_IDLE_ARGS`, or update the local master image atomically on an already installed system during a maintenance window.

> [!CAUTION]
> Never copy one machine's `/usr/local/hddboot/hdd-boot.img` to another machine without updating its MAC address and model-specific boot arguments. Ensure the physical boot partition is unmounted before running `hdd-boot-guard.sh`.

### Persistent editing procedure (as root inside DSM)

```sh
sudo -i
cd /usr/local/hddboot

# 1. Back up the current master image and mount a working copy
cp -p hdd-boot.img "hdd-boot.img.bak.$(date +%Y%m%d-%H%M%S)"
cp -p hdd-boot.img hdd-boot.img.new
mkdir -p /mnt/hddimage
mount -o loop -t vfat hdd-boot.img.new /mnt/hddimage
```

Proceed only if the mount succeeds. Edit `/mnt/hddimage/boot/grub/grub.cfg` (for example, to remove idle restrictions or update a placeholder MAC):

```sh
# Optional: remove idle restrictions from GRUB entries
sed -i \
    -e 's/ idle=nomwait//g' \
    -e 's/ processor\.max_cstate=1//g' \
    /mnt/hddimage/boot/grub/grub.cfg

# Optional: replace placeholder MAC (use mac1= on DS920+, macs= on DS923+)
# sed -i 's/macs=525400923001/macs=525400000001/g' /mnt/hddimage/boot/grub/grub.cfg

# Inspect every linux line before committing
grep -E 'linux|macs=|mac1=' /mnt/hddimage/boot/grub/grub.cfg
```

Commit atomically, apply via the guard, and reboot:

```sh
sync
umount /mnt/hddimage
mv hdd-boot.img.new hdd-boot.img
sync

/usr/local/hddboot/hdd-boot-guard.sh
reboot
```

### Rollback

If a new boot parameter causes trouble:
- If the system is reachable over SSH: copy your timestamped `hdd-boot.img.bak.*` to `hdd-boot.img.new`, `mv hdd-boot.img.new hdd-boot.img`, run `/usr/local/hddboot/hdd-boot-guard.sh`, and reboot.
- If the system cannot boot from HDD: boot from your USB stick or PXE recovery image.

---

## 5. Drive compatibility database

`syno-drive-db.service` is installed automatically into DSM and runs `/usr/local/bin/syno-drive-db.sh` (falling back to the static C helper `/usr/local/bin/drivedb` when `jq` is absent) before `syno-check-disk-compatibility.service`. It marks attached SATA/SAS/NVMe drive models as supported in `/var/lib/disk-compatibility/*_host_v7.db`.

To trigger a manual refresh inside a running DSM system after adding drives:

```sh
sudo /usr/local/bin/syno-drive-db.sh
sudo synostgdisk --check-all-disks-compatibility
```

---

## 6. Optional post-install tuning

### 6.1 DS920+ Intel graphics module conflict (`systemd-modules-load.service`)

On DS920+ with the custom built-in framebuffer kernel, DSM's `systemd-modules-load.service` may fail because `/usr/lib/modules-load.d/70-video-kernel.conf` tries to load out-of-tree video modules whose framebuffer symbols (`fb_is_primary_device`, `cfb_imageblit`, `cfb_copyarea`, `cfb_fillrect`) are already compiled into `zImage-ds920-vga`.

If `systemctl --failed` shows `systemd-modules-load.service` failing with duplicate framebuffer symbols (DS920+ / Intel only; do not apply blindly on DS923+):

```sh
sudo mkdir -p /etc/modules-load.d
sudo cp -n /usr/lib/modules-load.d/70-video-kernel.conf /etc/modules-load.d/70-video-kernel.conf
sudo sed -i -E 's/^(fbdev|fb|cfbimgblt|cfbcopyarea|cfbfillrect|drm_kms_helper|i915)$/# \1/' \
    /etc/modules-load.d/70-video-kernel.conf
sudo systemctl restart systemd-modules-load.service
systemctl --failed
```

This preserves vendor files under `/usr/lib/modules-load.d/` and keeps local EFI framebuffer TTY output while disabling conflicting GPU modules. Remove `/etc/modules-load.d/70-video-kernel.conf` to revert.

### 6.2 Disable unused multimedia thumbnail services (optional)

If you do not use DSM video/photo thumbnail generation and want lower idle CPU usage (note: DSM's older `systemd` does not support `mask --now`):

```sh
sudo systemctl stop synomkflvd.service synomkthumbd.service
sudo systemctl disable synomkflvd.service synomkthumbd.service
sudo systemctl mask synomkflvd.service synomkthumbd.service
sudo systemctl reset-failed synomkflvd.service synomkthumbd.service
```

### 6.3 Out-of-tree CPU frequency governors and hardware sensors (advanced)

CPU frequency governors (`cpufreq_ondemand`, `cpufreq_conservative`) and motherboard sensor drivers (`it87`, `nct6683`, etc.) must be compiled against the **exact** local `dev/kernel-vga-build/` output tree of the deployed kernel (`LOCALVERSION=+`, `CC=gcc-12 HOSTCC=gcc-12`). Never mix DS920+ and DS923+ modules, and do not replace DSM's working `acpi-cpufreq.ko`.

- **DS923+ (`r1000`)**: `CONFIG_CPU_FREQ_GOV_COMMON=y` is already built in, so `M=drivers/cpufreq modules` produces loadable `cpufreq_ondemand.ko` and `cpufreq_conservative.ko`.
- **DS920+ (`geminilake`)**: `CPU_FREQ_GOV_COMMON` is disabled in the stock config; if you want `ondemand`/`conservative` without rebuilding `zImage`, the common governor code (`drivers/cpufreq/cpufreq_governor.c`) must also be compiled as a module or built into a refreshed `zImage`.
- **PWM / fan safety**: Treat EC/Super-I/O PWM controls (such as `nct6683` loaded with `force=1`) as **read-only monitoring**. Do not force automatic PWM mode or write undocumented EC registers.
- **NVMe system disks**: The adapted NVMe storage panel helper is intentionally omitted from this public repository. NVMe system installation is experimental and requires separately licensed support and target-specific testing.

### Example: Intel hardware monitoring

The operator supplied this sensor snapshot from an Intel test machine. It illustrates how CPU, PCH, and fan readings can be checked after boot. Values and alarm thresholds depend on the board and sensor driver; they are not recommended settings for another machine.

![Terminal sensor readings on an Intel test machine with the terminal title redacted](images/intel-sensors-redacted.png)

---

## 7. Post-reboot verification checklist

Run these checks over SSH after any boot or tuning change:

```sh
uptime
cat /proc/cmdline
ip -br link
systemctl --failed
cat /sys/devices/system/cpu/cpuidle/current_driver 2>/dev/null || echo "no cpuidle driver"
grep -H . /sys/devices/system/cpu/cpufreq/policy*/scaling_governor 2>/dev/null || true
grep -H . /sys/devices/system/cpu/cpufreq/policy*/scaling_cur_freq 2>/dev/null || true
sudo dmesg | grep -Ei 'hardware error|mce|watchdog|lockup|thermal|unknown symbol' || true
```
