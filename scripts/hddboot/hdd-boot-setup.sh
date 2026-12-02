#!/bin/sh
# Make the DSM disks bootable without the stick. Runs:
#   - at the end of a successful install (qemu-updater.sh),
#   - right after DSM's root (md0) mounts on a boot from the stick
#     (linuxrc.syno.impl), before any path that can reboot or stop early,
#   - by hand from the installer console: hdd-boot-setup
#   - with --save when the installer starts (etc/rc), see below.
# Make every DSM system disk bootable without the stick (Windows-style: the
# stick is then only for reinstall and recovery). Only when booted from the
# stick or the network, so each such boot also repairs/refreshes the disks;
# boots from the disks leave them alone. hddboot refuses disks without DSM's
# layout.
#
# The boot bundle (hdd-boot.img, boot.img, core.img) comes from the stick's
# DSMLOGS partition, or on a network boot from the netboot server (GRUB passes
# dsm_net=tftp://SERVER/PATH; the network is up only in the installer), or
# when the installer was started from the disks' own boot menu (dsm_boot=hdd)
# from a copy of their boot partition that --save takes before the install
# repartitions them.
[ -x /usr/sbin/hddboot ] || exit 0
saved=/tmp/hddboot-hdd
if [ "${1:-}" = --save ]; then
    grep -q 'dsm_boot=hdd' /proc/cmdline || exit 0
    mkdir -p "$saved/hddboot"
    for block in /sys/block/*; do
        disk=${block##*/}
        case $disk in md*|ram*|loop*|zram*|synoboot*) continue ;; esac
        /usr/sbin/hddboot --extract "/dev/$disk" "$saved/hddboot" >/dev/null 2>&1 && exit 0
    done
    rm -rf "$saved"
    echo 'HDD boot: no disk boot partition found to keep'
    exit 0
fi
bundle=
mounted_here=no
store=no
if grep -q 'dsm_boot=usb' /proc/cmdline; then
    for module in fat vfat; do
        [ -e "/lib/modules/$module.ko" ] && insmod "/lib/modules/$module.ko" 2>/dev/null
    done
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
    # In the installer the log collector already has the partition mounted.
    bundle=$(grep "^$stick " /proc/mounts 2>/dev/null | cut -d' ' -f2 | head -n 1)
    if [ -z "$bundle" ] && [ -n "$stick" ]; then
        bundle=/tmp/hddboot-src
        mkdir -p "$bundle"
        mount -t vfat -o ro "$stick" "$bundle" && mounted_here=yes
    fi
    [ -n "$stick" ] || bundle=
elif grep -q 'dsm_boot=net' /proc/cmdline; then
    url=
    for arg in $(cat /proc/cmdline); do
        case "$arg" in dsm_net=*) url=${arg#dsm_net=} ;; esac
    done
    # Early in boot (DSM root just mounted) there is no network yet; the
    # installer runs this again once the install is done.
    ip -4 route 2>/dev/null | grep -q '^default' || exit 0
    bundle=/tmp/hddboot-net
    mkdir -p "$bundle/hddboot"
    for file in hdd-boot.img boot.img core.img; do
        [ -s "$bundle/hddboot/$file" ] && continue
        curl -sf --max-time 60 -o "$bundle/hddboot/$file" "$url/hddboot/$file" ||
            { rm -f "$bundle/hddboot/$file"; echo "HDD boot: could not download $url/hddboot/$file"; }
    done
    store=yes
elif grep -q 'dsm_boot=hdd' /proc/cmdline && [ -d "$saved/hddboot" ]; then
    bundle=$saved
    store=yes
else
    exit 0
fi
if [ -n "$bundle" ] && [ -f "$bundle/hddboot/hdd-boot.img" ] &&
   [ -f "$bundle/hddboot/boot.img" ] && [ -f "$bundle/hddboot/core.img" ]; then
    for slave in /sys/block/md0/slaves/*; do
        [ -e "$slave" ] || continue
        part=${slave##*/}
        disk=${part%p[0-9]*}
        [ "$disk" != "$part" ] || disk=${part%[0-9]*}
        /usr/sbin/hddboot "/dev/$disk" "$bundle/hddboot/hdd-boot.img" \
            "$bundle/hddboot/boot.img" "$bundle/hddboot/core.img" ||
            echo "HDD boot: /dev/$disk left without a boot partition"
    done
    # A system installed from the network or the disks never sees the stick,
    # so give its guard (hdd-boot-guard.sh, set up by qemu-sync-hdd.sh) the
    # bundle now.
    if [ "$store" = yes ] && [ -b /dev/md0 ]; then
        mkdir -p /tmp/hddboot-root
        if mount /dev/md0 /tmp/hddboot-root 2>/dev/null; then
            mkdir -p /tmp/hddboot-root/usr/local/hddboot
            for file in hdd-boot.img boot.img core.img; do
                cat "$bundle/hddboot/$file" > "/tmp/hddboot-root/usr/local/hddboot/$file"
            done
            umount /tmp/hddboot-root
        fi
    fi
else
    echo 'HDD boot: boot bundle not found; disks not made bootable'
fi
[ "$mounted_here" = no ] || umount "$bundle"
exit 0
