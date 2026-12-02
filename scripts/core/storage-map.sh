#!/bin/sh
# Runs first in the ramdisk (linuxrc.syno), before synobios reads the DTB:
# map this machine's drive controllers into the model's DTB (dtbmap).
#
# NVMe-system mode (DSM installed on NVMe; jim3ma / RR "nvmesystem" method) is
# disabled: on one test machine DSM installed on NVMe never booted afterwards. It runs only
# if dsm_nvme=1 is typed on the kernel command line by hand. Otherwise NVMe
# drives stay invisible to DSM and are never touched.

nvme=
grep -q 'dsm_nvme=1' /proc/cmdline && nvme=--nvme
for dtb in /etc.defaults/model*.dtb /var/run/model*.dtb; do
    [ -f "$dtb" ] || continue
    /usr/sbin/dtbmap $nvme "$dtb"
done
[ -n "$nvme" ] || exit 0

# Marker for the boot hook and hw-check.
: > /.dsm-nvme-system
# DSM treats NVMe as SSD cache only unless SSD cache support is off.
conf=/etc.defaults/synoinfo.conf
if grep -q '^support_ssd_cache=' "$conf"; then
    while IFS= read -r line || [ -n "$line" ]; do
        case $line in
            support_ssd_cache=*) echo 'support_ssd_cache="no"' ;;
            *) printf '%s\n' "$line" ;;
        esac
    done < "$conf" > /tmp/synoinfo.nvme && cat /tmp/synoinfo.nvme > "$conf"
    rm -f /tmp/synoinfo.nvme
else
    echo 'support_ssd_cache="no"' >> "$conf"
fi
# Installer: creating the system RAID on NVMe fails ("Raidtool initsys")
# without this jz -> jnz in scemd (RR nvmesystem, DSM builds >= 69057).
/usr/sbin/bytepatch /usr/syno/bin/scemd 4584ed74b7488b4c24083b01 4584ed75b7488b4c24083b01 ||
    echo 'NVMe system mode: scemd changed; installing on NVMe may fail'
echo 'NVMe system mode: NVMe drives are DSM install targets'
exit 0
