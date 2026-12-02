#!/bin/sh
# Runs inside installed DSM (hdd-boot-guard.service: at boot, at shutdown and
# every 15 minutes). DSM rewrites the partition tables when it creates,
# repairs or expands storage pools and drops our boot partition (slot 4);
# put it back on every system disk so the next boot works without the stick.
# The bundle in /usr/local/hddboot is copied from the stick by the boot hook.
dir=/usr/local/hddboot
[ -x "$dir/hddboot" ] && [ -f "$dir/hdd-boot.img" ] || exit 0
for slave in /sys/block/md0/slaves/*; do
    [ -e "$slave" ] || continue
    part=${slave##*/}
    disk=${part%p[0-9]*}
    [ "$disk" != "$part" ] || disk=${part%[0-9]*}
    set -- "/dev/$disk" "$dir/hdd-boot.img" "$dir/boot.img" "$dir/core.img"
    "$dir/hddboot" --check "$@" >/dev/null 2>&1
    case $? in
        0) ;;
        3) "$dir/hddboot" "$@" 2>&1 | logger -t hdd-boot-guard ;;
        *) logger -t hdd-boot-guard "skipping /dev/$disk (not a DSM layout)" ;;
    esac
done
exit 0
