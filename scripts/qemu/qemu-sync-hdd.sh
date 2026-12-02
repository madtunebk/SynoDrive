#!/bin/sh
# Called by linuxrc.syno.impl right before it hands over to DSM on the HDD.
# Copies the QEMU-specific ramdisk patches into the installed system, so they
# survive DSM updates that restore stock files.
# This ramdisk's BusyBox has no cmp, sed, md5sum or awk.
[ "$#" -eq 1 ] && [ -d "$1/etc.defaults" ] || exit 0
root=$1

for target in "$root/etc.defaults/model.dtb" "$root/etc/model.dtb"; do
    [ -e "$target" ] || continue
    [ -e "$target.stock" ] || cp -a "$target" "$target.stock"
    cp -f /etc.defaults/model.dtb "$target"
done
echo 'QEMU: patched disk map synced to HDD system'

# Generic hardware has no Synology fans, PSUs, sensors, LEDs, buzzer or BMC;
# polling them floods the console. Same list as HARDWARE_OFF in
# patch-rs6426-dtb.py, except support_disk_compatibility: the installed system
# keeps the check on, because syno-drive-db.sh marks every attached drive as
# supported (with the check off, DSM shows drives as "Unverified").
hardware_off='support_fan support_fan_adjust_dual_mode
support_buzzer support_led_behavior_v2 support_leds_atmega1608 support_oob_ctl
supportrcpower supportsystemperature supportsystempwarning
support_power_recovery support_auto_poweron'
for conf in "$root/etc.defaults/synoinfo.conf" "$root/etc/synoinfo.conf"; do
    [ -f "$conf" ] || continue
    changed=no
    db_url_seen=no
    while IFS= read -r line || [ -n "$line" ]; do
        key=${line%%=*}
        case " $(echo $hardware_off) " in
            *" $key "*)
                if [ "$line" != "$key=\"no\"" ]; then
                    line="$key=\"no\""
                    changed=yes
                fi
                ;;
        esac
        if [ "$key" = support_disk_compatibility ] && [ "$line" != "$key=\"yes\"" ]; then
            line="$key=\"yes\""
            changed=yes
        fi
        # Point drive-database updates at localhost so DSM keeps our entries.
        if [ "$key" = drive_db_test_url ]; then
            db_url_seen=yes
            if [ "$line" != 'drive_db_test_url="127.0.0.1"' ]; then
                line='drive_db_test_url="127.0.0.1"'
                changed=yes
            fi
        fi
        printf '%s\n' "$line"
    done < "$conf" > "$conf.qemu-tmp"
    if [ "$db_url_seen" = no ]; then
        echo 'drive_db_test_url="127.0.0.1"' >> "$conf.qemu-tmp"
        changed=yes
    fi
    [ "$changed" = no ] || [ ! -s "$conf.qemu-tmp" ] || cat "$conf.qemu-tmp" > "$conf"
    rm -f "$conf.qemu-tmp"
    [ "$changed" = no ] || echo "QEMU: hardware and drive settings updated in ${conf#$root}"
done

db=var/lib/disk-compatibility/rs6426xs+_host_v7.db
if [ -f "/$db" ] && [ -f "$root/$db" ] && ! grep -q 'DSMTEST-HDD' "$root/$db"; then
    cp -f "/$db" "$root/$db"
    echo "QEMU: virtual drive entry added to /$db"
fi
# DSM drops extra .wants links under /etc/systemd/system, so our units and
# their links live in DSM's own unit directory and are rewritten every boot.
units=usr/lib/systemd/system
install_unit() {  # NAME TARGET [LINK-NAME], unit text on stdin
    mkdir -p "$root/$units/$2.wants"
    cat > "$root/$units/$1"
    ln -sf "../$1" "$root/$units/$2.wants/${3:-$1}"
    rm -f "$root/etc/systemd/system/$1" "$root/etc/systemd/system/$2.wants/${3:-$1}"
}

# Mark every attached drive model as supported, on each boot, before DSM's
# own compatibility check runs.
if [ -f /syno-drive-db.sh ]; then
    mkdir -p "$root/usr/local/bin"
    cat /syno-drive-db.sh > "$root/usr/local/bin/syno-drive-db.sh"
    chmod 755 "$root/usr/local/bin/syno-drive-db.sh"
    # Fallback for syno-drive-db.sh when jq is unavailable.
    [ -x /usr/sbin/drivedb ] && cat /usr/sbin/drivedb > "$root/usr/local/bin/drivedb" &&
        chmod 755 "$root/usr/local/bin/drivedb"
    install_unit syno-drive-db.service syno-bootup-done.target <<'EOF'
[Unit]
Description=Mark attached drives as supported
After=syno-space.target syno-bootup-done.service
Before=syno-check-disk-compatibility.service

[Service]
Type=oneshot
ExecStart=/usr/local/bin/syno-drive-db.sh
RemainAfterExit=yes

[Install]
WantedBy=syno-bootup-done.target
EOF
fi

# Generic boards have no Synology dual-PSU module. synobios still reports the
# model's redundant-power capability, so scemd logs "power supply N has
# stopped providing power". Make SYNORedundantPowerSupport() answer "no":
# replace its `sete bpl` (result = capability bits == 0x80) with a 4-byte nop;
# ebp is already zeroed just before. bytepatch only acts if the exact
# instruction sequence is found once, so a changed library is left alone.
lib="$root/usr/lib/libhwcontrol.so.1"
if [ -f "$lib" ] && [ -x /usr/sbin/bytepatch ]; then
    [ -e "$lib.stock" ] || cp -a "$lib" "$lib.stock"
    /usr/sbin/bytepatch "$lib" 0fb644240d31ed83e0c03c80400f94c5 \
        0fb644240d31ed83e0c03c800f1f4000 ||
        echo 'QEMU: libhwcontrol changed; redundant-PSU check left on'
    /usr/sbin/bytepatch "$lib" f30f1efa415741564155415455534881ec08020000 \
        31c0c390909041564155415455534881ec08020000 &&
        echo 'QEMU: SYNOCheckMicropId patched in libhwcontrol (prevents index.cgi poweroff)' ||
        echo 'QEMU: SYNOCheckMicropId bytepatch skipped or already applied'
fi
# scemd tests the same capability bits itself before starting its
# redundant-power poller ("Redundant power 1/2 fail", RedundantPowerStopProvide
# notification): turn that `je` (6 bytes) into a 6-byte nop.
scemd="$root/usr/syno/bin/scemd"
if [ -f "$scemd" ] && [ -x /usr/sbin/bytepatch ]; then
    [ -e "$scemd.stock" ] || cp -a "$scemd" "$scemd.stock"
    /usr/sbin/bytepatch "$scemd" 0fb644240d83e0c03c800f8402040000 \
        0fb644240d83e0c03c80660f1f440000 ||
        echo 'QEMU: scemd changed; redundant-PSU poller left on'
fi

# DSM on NVMe (storage-map.sh found DSM on NVMe or was asked to install
# there): RR nvmesystem patches. libhwcontrol fails to enumerate shared disk
# info for NVMe system disks ("SharedDiskInfoEnum errno=0x900") without them
# (DSM builds >= 69057); SSD cache must stay off and Storage Manager must
# allow pools on NVMe.
if [ -e /.dsm-nvme-system ] && [ -f "$lib" ] && [ -f /nvme-storage-panel ]; then
    /usr/sbin/bytepatch "$lib" 0f95c00fb6c0488b94240810 0f94c00fb6c0488b94240810 &&
        /usr/sbin/bytepatch "$lib" 8944240c8b44240809e84409 8944240c8b44240890904409 ||
        echo 'NVMe system: libhwcontrol changed; NVMe disk patches not applied'
    for conf in "$root/etc.defaults/synoinfo.conf" "$root/etc/synoinfo.conf"; do
        [ -f "$conf" ] || continue
        grep -q '^support_ssd_cache="no"' "$conf" && continue
        while IFS= read -r line || [ -n "$line" ]; do
            case $line in support_ssd_cache=*) ;; *) printf '%s\n' "$line" ;; esac
        done < "$conf" > "$conf.nvme" && echo 'support_ssd_cache="no"' >> "$conf.nvme" &&
            cat "$conf.nvme" > "$conf"
        rm -f "$conf.nvme"
    done
    mkdir -p "$root/usr/local/bin"
    cat /nvme-storage-panel > "$root/usr/local/bin/nvme-storage-panel.sh"
    chmod 755 "$root/usr/local/bin/nvme-storage-panel.sh"
    install_unit nvme-storage-panel.service multi-user.target <<'EOF'
[Unit]
Description=Allow storage pools on NVMe system disks
Wants=pkgctl-StorageManager.service
After=pkgctl-StorageManager.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=-/usr/local/bin/nvme-storage-panel.sh

[Install]
WantedBy=multi-user.target
EOF
fi

# Clear installer fallback flags so reboot always enters normal DSM
rm -f "$root/.noroot" "$root/.system_crashed" "$root/.autoinstall_noroot"

# Fix systemd-modules-load failure: acpi-cpufreq fails in QEMU VM (No such device).
mkdir -p "$root/etc/modules-load.d"
cat > "$root/etc/modules-load.d/70-cpufreq-kernel.conf" <<'EOF'
cpufreq_stats
processor
cpufreq_performance
cpufreq_powersave
EOF

# Units for Synology-only hardware that always fail on generic machines.
# mcelog has no machine-check device in a VM and restarts in a loop there,
# slowing boot; on real hardware it stays on. No Synology fan chip or RC power
# board either (SynoDisableFanCheck stays: it turns the fan check off).
masked='syno-oob-check-status.service fandebug.service syno-fan-modules-load.service
RCPower.service mcelog.service synolicensemigrate.service synoindex-checkpackage.service syno-set-noatime.service'
grep -qE '^(flags.* hypervisor|vendor_id.* AuthenticAMD)' /proc/cpuinfo 2>/dev/null && masked="$masked mcelog.service"
for unit in $masked; do
    if [ ! -L "$root/etc/systemd/system/$unit" ]; then
        mkdir -p "$root/etc/systemd/system"
        ln -sf /dev/null "$root/etc/systemd/system/$unit"
        echo "QEMU: masked $unit"
    fi
done

# synobios and scemd poll Synology-only hardware (PSU PMBus, i2c sensors, fan
# chip, the front-panel UART, NVMe slots missing from the DTB) every few
# seconds and log each failure. Drop those lines from /var/log/messages,
# kern.log and scemd.log; real errors still get through.
ng=$root/usr/local/etc/syslog-ng/patterndb.d
mkdir -p "$ng/include/not2msg" "$ng/include/not2kern"
cat > "$ng/generic-hw-quiet.conf" <<'NOISE'
filter f_generic_hw_noise {
  message("Cannot get i2c adapter|icelaked_common\.c:[0-9]+ return error|synobios write .+ to /dev/ttyS[0-9]+ failed|Failed to get PMBus Adapter|write to uart2 error|polling_[a-z_]+\.c:[0-9]+ ioctl device failed|nvme_(model_spec_get|slot_info_get|dev_port_check|dev_is_u2_slot)\.c:[0-9]+|redundant_power_check\.c:[0-9]+ Failed to get original serial number")
};
# scemd.log has no exclusion include; DSM regenerates its scemd.conf at boot,
# but allow-config-dups is on and this directory loads last, so this wins.
filter f_scemd_sev { level(info..emerg) and not filter(f_generic_hw_noise) };
NOISE
echo 'and not filter(f_generic_hw_noise)' > "$ng/include/not2msg/generic-hw-quiet"
echo 'and not filter(f_generic_hw_noise)' > "$ng/include/not2kern/generic-hw-quiet"

# DSM keeps the CPU at full clock (cpufreq governor "performance"): fine for
# Synology's low-power CPUs, but a desktop/mini-PC CPU then runs hot and its
# fans loud while idle. schedutil scales the clock with load.
install_unit cpu-governor.service syno-bootup-done.target <<'EOF'
[Unit]
Description=CPU frequency scaling with load (schedutil)
After=syno-space.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c 'for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do [ -e "$$g" ] && echo schedutil > "$$g"; done; exit 0'
EOF

# DSM only ships serial-getty@.service; add a login prompt on the screen.
if [ -x "$root/usr/sbin/agetty" ]; then
    install_unit vga-getty@.service getty.target vga-getty@tty1.service <<'EOF'
[Unit]
Description=VGA login on %I
After=systemd-user-sessions.service

[Service]
ExecStart=-/usr/sbin/agetty --noclear %I linux
Type=idle
Restart=always
RestartSec=1
UtmpIdentifier=%I
TTYPath=/dev/%I
TTYReset=yes
TTYVHangup=yes

[Install]
WantedBy=getty.target
EOF
fi
# Boot guard: keep the disks bootable when DSM rewrites partition tables
# (storage pool create/repair/expand). Needs the HDD boot bundle in DSM's
# system; refresh it from the stick whenever we boot from the stick.
guard=usr/local/hddboot
mkdir -p "$root/$guard"
[ -x /usr/sbin/hddboot ] && cat /usr/sbin/hddboot > "$root/$guard/hddboot" &&
    chmod 755 "$root/$guard/hddboot"
for script in hdd-boot-guard hdd-boot-update-prep hdd-boot-repatch; do
    cat "/$script" > "$root/$guard/$script.sh" && chmod 755 "$root/$guard/$script.sh"
done
# Re-patching kit for DSM updates (see hdd-boot-repatch.sh).
if [ -d /hddkit ]; then
    rm -rf "$root/$guard/kit.new" && cp -a /hddkit "$root/$guard/kit.new" &&
        rm -rf "$root/$guard/kit" && mv "$root/$guard/kit.new" "$root/$guard/kit"
fi
if grep -q 'dsm_boot=usb' /proc/cmdline; then
    stick=$(/usr/sbin/blkid -o device -t LABEL=DSMLOGS 2>/dev/null | head -n 1)
    src=$(grep "^$stick " /proc/mounts 2>/dev/null | cut -d' ' -f2 | head -n 1)
    here=no
    if [ -z "$src" ] && [ -n "$stick" ]; then
        src=/tmp/hddboot-guard-src
        mkdir -p "$src"
        mount -t vfat -o ro "$stick" "$src" && here=yes
    fi
    if [ -n "$src" ] && [ -f "$src/hddboot/hdd-boot.img" ]; then
        for file in hdd-boot.img boot.img core.img; do
            cat "$src/hddboot/$file" > "$root/$guard/$file"
        done
    fi
    [ "$here" = no ] || umount "$src"
fi
install_unit hdd-boot-guard.service syno-bootup-done.target <<'EOF'
[Unit]
Description=Keep DSM disks bootable without the USB stick
After=syno-space.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/hddboot/hdd-boot-guard.sh
# At shutdown: first install a pending DSM update's re-patched kernel and
# ramdisk on the boot partitions, then make sure every disk still has one.
ExecStop=/usr/local/hddboot/hdd-boot-repatch.sh
ExecStop=/usr/local/hddboot/hdd-boot-guard.sh
TimeoutStopSec=900

[Install]
WantedBy=syno-bootup-done.target
EOF
# DSM update on an HDD-booted system: prepare /upd@te as soon as it appears.
cat > "$root/$units/hdd-boot-update-prep.service" <<'EOF'
[Unit]
Description=Prepare a DSM update for booting from the disks

[Service]
Type=oneshot
ExecStart=/usr/local/hddboot/hdd-boot-update-prep.sh
EOF
install_unit hdd-boot-update.path syno-bootup-done.target <<'EOF'
[Unit]
Description=Watch for DSM updates being unpacked

[Path]
PathExists=/upd@te/updater
Unit=hdd-boot-update-prep.service

[Install]
WantedBy=syno-bootup-done.target
EOF

# Started only by the timer below.
cat > "$root/$units/hdd-boot-guard-check.service" <<'EOF'
[Unit]
Description=Check that DSM disks are still bootable without the USB stick

[Service]
Type=oneshot
ExecStart=/usr/local/hddboot/hdd-boot-guard.sh
EOF
install_unit hdd-boot-guard-check.timer timers.target <<'EOF'
[Unit]
Description=Periodic boot-partition check (DSM may rewrite partition tables)

[Timer]
OnBootSec=10min
OnUnitActiveSec=15min

[Install]
WantedBy=timers.target
EOF
sync
exit 0
