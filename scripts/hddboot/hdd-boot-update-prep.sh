#!/bin/sh
# Runs inside installed DSM when a DSM update is unpacked into /upd@te
# (hdd-boot-update.path). On a stick-less, HDD-booted system there is no
# synoboot for the updater's "flash" stage, and its BIOS update cannot work
# on generic hardware, so:
#   - drop the updater's native noflashupdate marker (with the checksum entry
#     the updater's backup step requires, as in the installer: qemu-updater.sh),
#   - keep the new kernel and ramdisk, which hdd-boot-repatch.sh patches and
#     installs on the disks' boot partitions at the restart after the update.
dir=/upd@te
pending=/usr/local/hddboot/pending
log() { logger -t hdd-boot-update "$*"; }

# Wait (up to 2 minutes) until the archive is fully unpacked.
for _ in $(seq 120); do
    [ -x "$dir/updater" ] && [ -s "$dir/checksum.syno" ] && [ -s "$dir/zImage" ] &&
        [ -s "$dir/rd.gz" ] && [ -s "$dir/VERSION" ] && break
    sleep 1
done
if ! [ -s "$dir/zImage" ] || ! [ -s "$dir/rd.gz" ]; then
    log "no kernel/ramdisk in $dir; not a system update, nothing to do"
    exit 0
fi

: > "$dir/noflashupdate"
grep -q ' noflashupdate ' "$dir/checksum.syno" ||
    printf '4294967295 0 noflashupdate 0 0\n' >> "$dir/checksum.syno"

rm -rf "$pending.tmp"
mkdir -p "$pending.tmp"
cp -f "$dir/zImage" "$dir/rd.gz" "$dir/VERSION" "$pending.tmp/" || exit 1
rm -rf "$pending" && mv "$pending.tmp" "$pending"
log "update $(grep -h buildnumber "$pending/VERSION") prepared: boot flash skipped, kernel/ramdisk kept for re-patching"
exit 0
