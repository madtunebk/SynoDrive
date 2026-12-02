# Bare-metal deployment, PXE netboot, and recovery

Always test a new build in QEMU first ([Getting started](getting-started.md)) before booting physical hardware. Keep a backup of any existing data on the target machine: **DSM installation erases every SATA/SAS disk detected as an install target.**

---

## 1. BIOS / UEFI checklist on the target machine

Before booting from USB or PXE:

- **Boot mode**: Enable **UEFI** boot.
- **Secure Boot**: Set **Secure Boot = Disabled** (the custom kernel and standalone GRUB EFI binary are unsigned).
- **Storage mode**: Set SATA controllers to **AHCI** (not Intel RST / RAID / IDE legacy mode).
- **Network boot (if using PXE)**: Enable UEFI Network Stack / IPv4 PXE boot.
- **CPU idle states**: Keep BIOS defaults initially. On AMD Zen systems running Linux 4.4, review the C-state notes in [boot and hardware tuning](boot-tuning.md) before changing power settings.

---

## 2. Option A: Boot from a UEFI USB flash drive

1. Build the USB image with the target machine's unique 12-hex-digit NIC MAC (no colons):

   ```bash
   DSM_BOOT_MAC=525400000001 python3 ds923/scripts/build-ds923.py \
       --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
       --usb ds923/dev/ds923-runtime/dsm-usb.img
   ```

   *(Replace `ds923` with `ds920` and `zImage-ds923-vga` with `zImage-ds920-vga` for DS920+.)*

2. Identify your USB flash drive carefully with `lsblk` (never target a host OS or data disk):

   ```bash
   lsblk -o NAME,SIZE,MODEL,TRAN,MOUNTPOINTS
   ```

3. Unmount any mounted partitions on the USB stick, then write the image (replace `/dev/sdX` with your actual USB stick device):

   ```bash
   sudo dd if=ds923/dev/ds923-runtime/dsm-usb.img of=/dev/sdX bs=4M status=progress conv=fsync
   sync
   ```

4. Insert the USB stick into the target machine and boot from it via the UEFI boot menu.

---

## 3. Option B: Diskless UEFI PXE netboot

PXE lets you install or recover multiple machines without maintaining physical USB sticks. GRUB downloads `core.efi` over TFTP, then fetches `grub.cfg`, `zImage`, and `rd.gz` over HTTP port 8080 (falling back to TFTP if HTTP does not answer).

### 3.1 Build the netboot tree

For a single-model PXE root (DS923+ at `boot/grub`):

```bash
DSM_BOOT_MAC=525400000001 python3 ds923/scripts/build-ds923.py \
    --kernel ds923/dev/fbcon-build/out/zImage-ds923-vga \
    --netboot ds923/dev/ds923-netboot
```

To serve **both** DS923+ and DS920+ from one PXE root, give DS920+ its own `NETBOOT_SUBDIR` so the prefix baked into its `core.efi` matches its path on the TFTP/HTTP server:

```bash
DSM_BOOT_MAC=525400000002 NETBOOT_SUBDIR=ds920/boot/grub \
    python3 ds920/scripts/build-ds920.py \
    --kernel ds920/dev/fbcon-build/out/zImage-ds920-vga \
    --netboot ds920/dev/ds920-netboot
```

### 3.2 Configure TFTP, HTTP, and DHCP on your PXE server

Examples below use the RFC 5737 documentation address `192.0.2.10` — replace it with your own PXE server's LAN IP.

**DHCP server (Option 66 / 67)**:
- Next-server (`next-server`): `192.0.2.10`
- UEFI boot file (`boot-file-name`):
  - DS923+: `boot/grub/x86_64-efi/core.efi`
  - DS920+ (with `NETBOOT_SUBDIR=ds920/boot/grub`): `ds920/boot/grub/x86_64-efi/core.efi`

**Example `dnsmasq` TFTP configuration** (TFTP-only; assumes another DHCP server sets Options 66/67):

```ini
port=0
enable-tftp
tftp-root=/opt/pxe/tftp
listen-address=192.0.2.10
bind-interfaces
```

**Example `nginx` HTTP `:8080` server block** (serves the same `/opt/pxe/tftp` root for fast kernel/ramdisk downloads):

```nginx
server {
    listen 192.0.2.10:8080;
    root /opt/pxe/tftp;
    autoindex off;
    location / {
        try_files $uri =404;
    }
}
```

### 3.3 Upload the netboot tree

`scripts/network/push-pxe.sh` uploads the generated tree over SSH (`cat` / `tar`, so no SFTP server is required on embedded routers) and checks the HTTP endpoints with `curl`:

```bash
PXE_HOST=your-pxe-host PXE_HTTP=http://192.0.2.10:8080 \
    bash scripts/network/push-pxe.sh ds923 --full
```

- Add `--build` to rebuild before uploading.
- Omit `--full` on subsequent updates if only `zImage` and `rd.gz` changed.
- Set `PXE_ROOT` if your remote TFTP root is not `/opt/pxe/tftp`.
- Do **not** commit or publish the generated netboot tree: it contains firmware-derived kernel and ramdisk files.

If you run TFTP and Entware `nginx` on a compatible router USB stick (`/opt`), review and adapt `scripts/network/router-pxe.sh` (set `PXE_ADDR` and verify the `iptables` interface names for your topology).

---

## 4. First-time DSM installation on bare metal

> [!WARNING]
> Keep the machine on an isolated LAN while in installer mode. The installer opens an unauthenticated root shell on the local console and telnet port 23.

1. Boot from the USB stick or UEFI PXE and select **`Install / Recover DSM`** in GRUB.
2. On the local monitor (or over serial / telnet), wait for the `installer-root# ` prompt and run:

   ```sh
   hw-check
   ```

   Verify before proceeding:
   - Every storage controller you expect is in **AHCI** mode with a bound driver.
   - Only the disks you intend to wipe are listed as `DSM install target` (check `!!` warnings carefully).
   - At least one wired Ethernet interface shows link `up` and an IPv4 address.
3. From another machine on the isolated LAN, open `http://<installer-ip>:5000` in a browser.
4. Upload your legally obtained matching `.pat` file and complete the DSM setup wizard.
5. During installation, `qemu-updater` invokes `hdd-boot-setup` automatically, which:
   - Installs a 64 MiB FAT32 boot partition (`DSMHDD`, MBR slot 4) and UEFI/BIOS GRUB loaders onto each DSM system disk in `/dev/md0`.
   - Copies the boot bundle (`hdd-boot.img`, `boot.img`, `core.img`), `hddboot`, and `hdd-boot-guard.sh` into `/usr/local/hddboot/` inside the installed DSM root.
   - Enables `hdd-boot-guard.service` so Storage Manager partition rewrites do not leave the disks unbootable.

---

## 5. Verifying stickless HDD boot

1. After DSM finishes installing and reboots, unplug the USB stick (or switch UEFI boot order back to the internal SATA disk instead of PXE).
2. The machine should boot straight into GRUB from its own DSM system disk (`dsm_boot=hdd`) and start DSM normally.
3. Once DSM is reachable, verify over SSH:

   ```sh
   cat /proc/cmdline
   systemctl status hdd-boot-guard.service syno-drive-db.service
   systemctl --failed
   ```

Confirm `dsm_boot=hdd`, your expected MAC parameter (`mac1=` on DS920+, `macs=` on DS923+), and zero unexpected failed units.

If you ever need to re-install the HDD boot partition manually from the installer console (booted from USB or PXE), run:

```sh
hdd-boot-setup
```

---

## 6. Troubleshooting and recovery

| Symptom | Likely cause | What to check / fix |
| --- | --- | --- |
| Black screen immediately after GRUB | Stock kernel used instead of VGA kernel, or framebuffer options disabled | Rebuild with `build-custom-kernel-4.4.sh` and pass `--kernel .../zImage-<model>-vga` to `build-<model>.py` |
| No Ethernet interface (`hw-check` shows `driver: none`) | NIC chipset driver not built into the custom kernel or stock ramdisk | Check the PCI vendor:device ID from `hw-check`. The custom VGA kernels build in `igb`, `e1000e`, and `e1000`, and stock `rd.gz` includes `r8168.ko`. Other NIC chipsets need their kernel driver enabled in `build-custom-kernel-4.4.sh` |
| No SATA drives detected by installer | Controller set to RAID/IDE in BIOS, or missing AHCI driver | Switch SATA mode to **AHCI** in BIOS and re-check `hw-check` |
| DS920+ `usbcore.ko` or `synobios.ko` fails with `Unknown symbol` | Custom kernel built without the `MY_DEF_HERE` patches in `sysctl.c` / `coretemp.c`, or mismatched kernel/ramdisk | Rebuild from clean `geminilake` source using `ds920/scripts/build-custom-kernel-4.4.sh` and match `ds920/reference/ds920/` |
| Direct edits to `/dev/sata1p4` `grub.cfg` disappear after reboot | `hdd-boot-guard.service` restores the canonical image from `/usr/local/hddboot/hdd-boot.img` | Follow the persistent editing procedure in [boot and hardware tuning](boot-tuning.md#keep-hdd-boot-changes-persistent) |
| Machine refuses to boot from HDD after a DSM update or pool rebuild | Boot partition overwritten or new DSM update changed boot files | Boot from the USB stick or PXE, select **`Install / Recover DSM`** (or **`Run DSM`** from USB), and refresh `/usr/local/hddboot` / run `hdd-boot-setup` |
| Installer logs needed for debugging | Booted from USB or QEMU | On USB boots, logs are saved to the `DSMLOGS` partition (`installer-save-logs.sh`). In QEMU, you can collect logs via `scripts/qemu/sharefs-logs.py` |
