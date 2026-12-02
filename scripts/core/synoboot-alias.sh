#!/bin/sh
# Point /dev/synoboot{,1,2} at the disk whose second partition is labelled
# SYNOBOOT2: the UEFI USB stick on real machines, the QEMU boot disk, or on a
# network boot (dsm_boot=net) a RAM disk made here.
# Native startup remounts /dev, so this is called again after that.
find_boot_partition() {
    if [ -x /usr/sbin/blkid ]; then
        for part in $(/usr/sbin/blkid -o device -t LABEL=SYNOBOOT2 2>/dev/null); do
            case ${part##*/} in synoboot*) continue ;; esac
            echo "$part"
            return
        done
    fi
    # The older DS923+ ramdisk has no blkid. The ext2 volume label is 120
    # bytes into its 1024-byte superblock, relative to the partition start.
    for part in /dev/usb*p2 /dev/sd?2 /dev/sd??2 /dev/nvme*n*p2 /dev/ram*p2; do
        [ -b "$part" ] || continue
        case ${part##*/} in synoboot*) continue ;; esac
        # BusyBox ash discards the trailing NUL bytes in command substitution.
        label=$(dd if="$part" bs=1 skip=1144 count=16 2>/dev/null)
        [ "$label" = SYNOBOOT2 ] || continue
        echo "$part"
        return
    done
}

part=$(find_boot_partition)
if [ -z "$part" ] && [ "${1:-}" = --load-usb ]; then
    # USB storage is a module here; load it early so the stick can be found,
    # with every USB host controller driver: the older DS923+ kernel ships
    # xHCI as modules, while the RS6426xs+ kernel has it built in.
    for module in xhci-hcd xhci-pci ehci-hcd ehci-pci \
                  uhci-hcd ohci-hcd ohci-pci usb-storage uas; do
        [ -e "/lib/modules/$module.ko" ] && insmod "/lib/modules/$module.ko" 2>/dev/null
    done
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        part=$(find_boot_partition)
        [ -n "$part" ] && break
        sleep 1
    done
fi
if [ -z "$part" ] && grep -qE 'dsm_boot=(net|hdd)' /proc/cmdline; then
    # Network boot or boot from the disks' own boot partition: no stick. The
    # installer ("Install / Recover DSM") still needs a writable synoboot
    # with partition 2, so build one in a kernel RAM disk (brd is built in;
    # GRUB passes brd.max_part so it can hold partitions). RAM is only used
    # as the partitions are written.
    ram=/dev/ram0
    if [ -b "$ram" ] && [ ! -b "${ram}p2" ]; then
        # Synology's own sfdisk (MBR; sizes and offsets in sectors), like the
        # stick: p1 and p2 of 128 MiB each.
        /usr/sbin/sfdisk -M1 "$ram" >/dev/null 2>&1
        /usr/sbin/sfdisk -N1 -z262144 -o2048 -t83 "$ram" >/dev/null 2>&1
        /usr/sbin/sfdisk -N2 -z262144 -j0 -t83 "$ram" >/dev/null 2>&1
        for _ in 1 2 3 4 5; do
            [ -b "${ram}p2" ] && break
            sleep 1
        done
        if [ -b "${ram}p2" ] && /usr/sbin/mke2fs -q -t ext2 -L SYNOBOOT2 "${ram}p2" >/dev/null 2>&1; then
            mkdir -p /tmp/synoboot2-seed
            if mount -t ext2 "${ram}p2" /tmp/synoboot2-seed; then
                cp /etc.defaults/VERSION /tmp/synoboot2-seed/VERSION
                umount /tmp/synoboot2-seed
            fi
        fi
    fi
    part=$(find_boot_partition)
fi
[ -n "$part" ] || exit 1
name=${part##*/}
disk=${name%2}
disk=${disk%p}
[ -b "/dev/$disk" ] || exit 1
ln -sf "$disk" /dev/synoboot
if [ -b "/dev/${disk}p1" ]; then
    ln -sf "${disk}p1" /dev/synoboot1
else
    ln -sf "${disk}1" /dev/synoboot1
fi
ln -sf "$name" /dev/synoboot2
exit 0
