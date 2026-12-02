#!/bin/sh
# Runs inside installed DSM at shutdown/restart (hdd-boot-guard.service,
# before the boot-partition check). After a DSM update, hdd-boot-update-prep.sh
# left the new stock kernel and ramdisk in pending/. Apply the loader's patches
# to them with the same scripts the stick is built with (kit/, copied from the
# stick's ramdisk by the boot hook), then install the result on every disk's
# boot partition and in the bundle the boot guard restores from.
# If anything fails, the old (working) boot files stay in place.
base=/usr/local/hddboot
pending=$base/pending
kit=$base/kit
work=$base/work
log() { logger -t hdd-boot-repatch "$*"; echo "hdd-boot-repatch: $*"; }

[ -s "$pending/zImage" ] && [ -s "$pending/rd.gz" ] || exit 0
build=$(sed -n 's/^buildnumber="\(.*\)"/\1/p' "$pending/VERSION")
if ! [ -f "$kit/scripts/patch-rs6426-kernel.py" ]; then
    log "patch kit missing; DSM $build left unpatched, boot the stick to repair"
    exit 0
fi

rm -rf "$work" && mkdir -p "$work"
if ! DSM_REFERENCE="$pending" DSM_RUNTIME="$work" python3 "$kit/scripts/patch-rs6426-kernel.py" ||
   ! DSM_REFERENCE="$pending" DSM_RUNTIME="$work" python3 "$kit/scripts/patch-rs6426-dtb.py" ||
   ! [ -s "$work/zImage-qemu" ] || ! [ -s "$work/rd-dtb.gz" ]; then
    log "patching DSM $build failed; keeping the previous boot files"
    exit 0
fi

# Write zImage/rd.gz into a FAT boot partition given as DEVICE [OFFSET].
install_into() {
    mnt=$work/mnt
    mkdir -p "$mnt"
    loop=$(losetup -f --show ${2:+-o "$2"} "$1") || return 1
    if mount -t vfat "$loop" "$mnt"; then
        cp -f "$work/zImage-qemu" "$mnt/boot/zImage.new" &&
            cp -f "$work/rd-dtb.gz" "$mnt/boot/rd.gz.new" &&
            mv -f "$mnt/boot/zImage.new" "$mnt/boot/zImage" &&
            mv -f "$mnt/boot/rd.gz.new" "$mnt/boot/rd.gz"
        status=$?
        umount "$mnt"
    else
        status=1
    fi
    losetup -d "$loop"
    return $status
}

ok=0
for slave in /sys/block/md0/slaves/*; do
    [ -e "$slave" ] || continue
    part=${slave##*/}
    disk=${part%p[0-9]*}
    [ "$disk" != "$part" ] || disk=${part%[0-9]*}
    # p4 may not be visible to the kernel until reboot; read its MBR entry
    # (entry 4 at offset 494: type byte at +4, start LBA at +8).
    start=$(od -An -tu4 -j 502 -N 4 "/dev/$disk" | tr -d ' ')
    type=$(od -An -tx1 -j 498 -N 1 "/dev/$disk" | tr -d ' ')
    if [ "$type" = ef ] && [ "${start:-0}" -gt 0 ] &&
        install_into "/dev/$disk" "$((start * 512))"; then
        ok=$((ok + 1))
        log "/dev/$disk: boot partition updated to DSM $build"
    else
        log "/dev/$disk: boot partition not updated"
    fi
done
if [ -f "$base/hdd-boot.img" ] && install_into "$base/hdd-boot.img"; then
    log "bundle updated to DSM $build"
fi
if [ "$ok" -gt 0 ]; then
    rm -rf "$base/applied" && mv "$pending" "$base/applied"
fi
exit 0
