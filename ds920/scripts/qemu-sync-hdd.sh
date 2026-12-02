#!/bin/sh
# Carry DS920+ drive mapping and boot support into the installed DSM root.
# Runs from the installer ramdisk just before the root filesystem handover.
[ "$#" -eq 1 ] && [ -d "$1/etc.defaults" ] || exit 0
root=$1

for target in "$root/etc.defaults/model.dtb" "$root/etc/model.dtb"; do
    [ -e "$target" ] || continue
    [ -e "$target.stock" ] || cp -a "$target" "$target.stock"
    cp -f /etc.defaults/model.dtb "$target"
done
echo 'DS920+: detected SATA slot map copied to installed DSM'

# Clear installer fallback flags so reboot always enters normal DSM
rm -f "$root/.noroot" "$root/.system_crashed" "$root/.autoinstall_noroot"

# The VM has no Synology fan, buzzer, or front-panel LED controller. Keep the
# disk compatibility check enabled so Storage Manager uses our drive database.
for conf in "$root/etc.defaults/synoinfo.conf" "$root/etc/synoinfo.conf"; do
    [ -f "$conf" ] || continue
    seen_compat=no
    while IFS= read -r line || [ -n "$line" ]; do
        key=${line%%=*}
        case $key in
            support_fan|support_fan_adjust_dual_mode|support_buzzer|\
            support_led_behavior_v2|support_leds_atmega1608|\
            support_led_brightness_adjustment|support_power_recovery|\
            support_auto_poweron) line="$key=\"no\"" ;;
            support_disk_compatibility) line="$key=\"yes\""; seen_compat=yes ;;
            maxdisks) line='maxdisks="16"' ;;
            internalportcfg) line='internalportcfg="0xffff"' ;;
            esataportcfg) line='esataportcfg="0x0000"' ;;
            drive_db_test_url) line='drive_db_test_url="127.0.0.1"' ;;
        esac
        printf '%s\n' "$line"
    done < "$conf" > "$conf.qemu-tmp"
    [ "$seen_compat" = yes ] || echo 'support_disk_compatibility="yes"' >> "$conf.qemu-tmp"
    cat "$conf.qemu-tmp" > "$conf"
    rm -f "$conf.qemu-tmp"
done

# Patch libhwcontrol.so.1:
# 1) Generic boards have no Synology dual-PSU module.
# 2) Generic QEMU boards have no Synology microcontroller on /dev/ttyS1.
#    SYNOCheckMicropId() fails to open /dev/synobios and calls synopoweroff from index.cgi.
#    Patch SYNOCheckMicropId to return 0 immediately on entry.
lib="$root/usr/lib/libhwcontrol.so.1"
if [ -f "$lib" ] && [ -x /usr/sbin/bytepatch ]; then
    [ -e "$lib.stock" ] || cp -a "$lib" "$lib.stock"
    /usr/sbin/bytepatch "$lib" 0fb644240d31ed83e0c03c80400f94c5 \
        0fb644240d31ed83e0c03c800f1f4000 ||
        echo 'QEMU: redundant-PSU check patch skipped'
    /usr/sbin/bytepatch "$lib" f30f1efa415741564155415455534881ec08020000 \
        31c0c390909041564155415455534881ec08020000 &&
        echo 'QEMU: SYNOCheckMicropId patched in libhwcontrol (prevents index.cgi poweroff)' ||
        echo 'QEMU: SYNOCheckMicropId bytepatch skipped or already applied'
fi

# scemd redundant-power check
scemd="$root/usr/syno/bin/scemd"
if [ -f "$scemd" ] && [ -x /usr/sbin/bytepatch ]; then
    [ -e "$scemd.stock" ] || cp -a "$scemd" "$scemd.stock"
    /usr/sbin/bytepatch "$scemd" 0fb644240d83e0c03c800f8402040000 \
        0fb644240d83e0c03c80660f1f440000 ||
        echo 'QEMU: scemd redundant-PSU patch skipped'
fi

# Synobios patch for generic hardware (eliminates MicroP / I2C error messages)
if [ -f /usr/lib/modules/synobios.ko ] && [ -d "$root/usr/lib/modules" ]; then
    cp -f /usr/lib/modules/synobios.ko "$root/usr/lib/modules/synobios.ko"
    echo 'QEMU: synobios.ko updated from ramdisk'
fi

# Fix systemd-modules-load failure: acpi-cpufreq fails in QEMU VM (No such device).
# Overriding 70-cpufreq-kernel.conf in /etc/modules-load.d without acpi-cpufreq fixes it.
mkdir -p "$root/etc/modules-load.d"
cat > "$root/etc/modules-load.d/70-cpufreq-kernel.conf" <<'EOF'
cpufreq_stats
processor
cpufreq_performance
cpufreq_powersave
EOF

# Mask units that fail or cause orderly shutdown/delays on generic VMs
masked='syno-oob-check-status.service fandebug.service syno-fan-modules-load.service
RCPower.service mcelog.service synolicensemigrate.service synoindex-checkpackage.service syno-set-noatime.service'
for unit in $masked; do
    if [ ! -L "$root/etc/systemd/system/$unit" ]; then
        mkdir -p "$root/etc/systemd/system"
        ln -sf /dev/null "$root/etc/systemd/system/$unit"
        echo "QEMU: masked $unit"
    fi
done

db=var/lib/disk-compatibility/ds920+_host_v7.db
if [ -f "/$db" ]; then
    mkdir -p "$root/var/lib/disk-compatibility"
    if [ ! -f "$root/$db" ] || ! grep -q 'DSMTEST-HDD' "$root/$db"; then
        cp -f "/$db" "$root/$db"
    fi
fi

units="$root/usr/lib/systemd/system"
mkdir -p "$units/syno-bootup-done.target.wants" "$root/usr/local/bin"
if [ -f /syno-drive-db.sh ]; then
    cp -f /syno-drive-db.sh "$root/usr/local/bin/syno-drive-db.sh"
    chmod 755 "$root/usr/local/bin/syno-drive-db.sh"
    if [ -x /usr/sbin/drivedb ]; then
        cp -f /usr/sbin/drivedb "$root/usr/local/bin/drivedb"
        chmod 755 "$root/usr/local/bin/drivedb"
    fi
    cat > "$units/syno-drive-db.service" <<'EOF'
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
    ln -sf ../syno-drive-db.service \
        "$units/syno-bootup-done.target.wants/syno-drive-db.service"
fi

# Storage Manager may rewrite the disk partition table when creating a pool.
# Keep the small HDD boot partition and its UEFI loader available afterwards.
guard="$root/usr/local/hddboot"
mkdir -p "$guard"
if [ -x /usr/sbin/hddboot ] && [ -f /hdd-boot-guard ]; then
    cp -f /usr/sbin/hddboot "$guard/hddboot"
    cp -f /hdd-boot-guard "$guard/hdd-boot-guard.sh"
    chmod 755 "$guard/hddboot" "$guard/hdd-boot-guard.sh"
    stick=
    if [ -x /usr/sbin/blkid ]; then
        stick=$(/usr/sbin/blkid -o device -t LABEL=DSMLOGS 2>/dev/null | head -n 1)
    fi
    if [ -z "$stick" ]; then
        for part in /dev/usb*p3 /dev/sd?3 /dev/sd??3; do
            [ -b "$part" ] || continue
            label=$(dd if="$part" bs=1 skip=71 count=11 2>/dev/null)
            case $label in DSMLOGS*) stick=$part; break ;; esac
        done
    fi
    if [ -n "$stick" ]; then
        source=$(grep "^$stick " /proc/mounts 2>/dev/null | cut -d' ' -f2 | head -n 1)
        mounted_here=no
        if [ -z "$source" ]; then
            source=/tmp/ds920-hddboot-bundle
            mkdir -p "$source"
            mount -t vfat -o ro "$stick" "$source" && mounted_here=yes
        fi
        if [ "$mounted_here" = yes ] || [ -f "$source/hddboot/hdd-boot.img" ]; then
            for file in hdd-boot.img boot.img core.img; do
                [ ! -f "$source/hddboot/$file" ] || cp -f "$source/hddboot/$file" "$guard/$file"
            done
            [ "$mounted_here" = no ] || umount "$source"
        fi
    fi
    cat > "$units/hdd-boot-guard.service" <<'EOF'
[Unit]
Description=Keep DSM disks bootable without the USB stick
After=syno-space.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/hddboot/hdd-boot-guard.sh
ExecStop=/usr/local/hddboot/hdd-boot-guard.sh

[Install]
WantedBy=syno-bootup-done.target
EOF
    ln -sf ../hdd-boot-guard.service \
        "$units/syno-bootup-done.target.wants/hdd-boot-guard.service"
fi
if [ -x /usr/sbin/setconsole ]; then
    cp -f /usr/sbin/setconsole "$root/usr/sbin/setconsole"
    chmod 755 "$root/usr/sbin/setconsole"
    cat > "$units/console-redirect.service" <<'EOF'
[Unit]
Description=Redirect console to VGA screen
DefaultDependencies=no
Before=sysinit.target basic.target

[Service]
Type=oneshot
ExecStart=/usr/sbin/setconsole /dev/tty1
RemainAfterExit=yes

[Install]
WantedBy=sysinit.target
EOF
    mkdir -p "$units/sysinit.target.wants" "$units/getty.target.wants"
    ln -sf ../console-redirect.service "$units/sysinit.target.wants/console-redirect.service"
    ln -sf /usr/lib/systemd/system/serial-getty@.service "$units/getty.target.wants/serial-getty@tty1.service"
    mkdir -p "$root/etc/systemd/system/serial-getty@tty1.service.d"
    cat > "$root/etc/systemd/system/serial-getty@tty1.service.d/noclear.conf" <<'EOF'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --noclear --keep-baud 115200,38400,9600 %I linux
TTYReset=no
TTYVTDisallocate=no
EOF
    if [ -f "$root/etc/systemd/system.conf" ]; then
        grep -q "ShowStatus=" "$root/etc/systemd/system.conf" || echo "ShowStatus=yes" >> "$root/etc/systemd/system.conf"
    fi
fi
echo "=== RAID-1 Array Mounted: Handing over to DSM Systemd ===" > /dev/console 2>/dev/null || true
sync
exit 0
