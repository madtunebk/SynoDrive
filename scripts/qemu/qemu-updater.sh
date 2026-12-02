#!/bin/sh
# Called after native PAT extraction/checksum validation in this QEMU ramdisk.
set -eu
[ "$#" -eq 2 ] && [ -x "$1/updater" ] || exit 1
[ -f "$1/checksum.syno" ] || exit 1
# The updater backs up every extracted file and requires a checksum entry,
# including this QEMU-only marker. POSIX cksum of an empty file is 4294967295.
: > "$1/noflashupdate"
if ! grep -q ' noflashupdate ' "$1/checksum.syno"; then
    printf '4294967295 0 noflashupdate 0 0\n' >> "$1/checksum.syno"
fi
echo 'QEMU installer: skipping boot/BIOS flash using native noflashupdate marker.' > /dev/console
set +e
"$1/updater" -v "$2"
status=$?
# The install repartitions the disks, which removes their boot partitions;
# make them bootable again right away, so the restart after the install can
# already run from the disks. Never changes the updater's result.
if [ "$status" -eq 0 ]; then
    /bin/sh /hdd-boot-setup > /dev/console 2>&1
fi
exit "$status"
