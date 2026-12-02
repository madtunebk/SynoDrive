#!/bin/sh
# Hardware check for the DSM installer: what DSM can use on this machine and
# what an install would erase. Runs automatically when the installer starts
# (report in /var/log/hw-report.txt, warnings shown at console logins) and by
# hand: hw-check. Read-only. Written for the installer's BusyBox (no awk/sed).
# Lines starting with "!!" are warnings. BusyBox here lacks readlink and tr.
warn() { echo "!! $*"; }
pci_driver() {
    [ -e "$1/driver" ] || return 0
    d=$(ls -l "$1/driver" 2>/dev/null)
    echo "${d##*/}"
}
pci_id() { echo "$(cat "$1/vendor" 2>/dev/null | cut -c3-):$(cat "$1/device" 2>/dev/null | cut -c3-)"; }
gb() { echo $(( $(cat "$1/size" 2>/dev/null || echo 0) * 512 / 1000000000 )); }

echo "== DSM $(grep -h '^productversion' /etc.defaults/VERSION | cut -d'"' -f2)-$(grep -h '^buildnumber' /etc.defaults/VERSION | cut -d'"' -f2) installer hardware check"

echo "== Storage controllers"
storage=0
for dev in /sys/bus/pci/devices/*; do
    class=$(cat "$dev/class")
    case $class in
        0x0106*) kind="SATA (AHCI)" ;;
        0x0108*) kind="NVMe" ;;
        0x0104*) kind="RAID mode" ;;
        0x0107*) kind="SAS" ;;
        0x0101*)
            # Plain PATA controllers (e.g. QEMU's PIIX) are not SATA in IDE mode.
            case $(pci_id "$dev") in 8086:7010|8086:7111|8086:7113) continue ;; esac
            kind="IDE/legacy" ;;
        *) continue ;;
    esac
    storage=$((storage + 1))
    drv=$(pci_driver "$dev")
    echo "   ${dev##*/} $kind [$(pci_id "$dev")] driver: ${drv:-none}"
    case $class in
        0x0104*) warn "${dev##*/} is in RAID mode: set SATA to AHCI in the BIOS, DSM needs AHCI" ;;
        0x0101*) warn "${dev##*/} is in IDE/legacy mode: set SATA to AHCI in the BIOS" ;;
    esac
    [ -n "$drv" ] || warn "${dev##*/} ($kind) has no driver: its disks are invisible to DSM"
done
[ "$storage" -gt 0 ] || warn "no storage controller found"

echo "== Disks (DSM installs on and erases every SATA/SAS disk it lists here)"
installable=0
for blk in /sys/block/sata* /sys/block/sas* /sys/block/nvme* /sys/block/sd*; do
    [ -e "$blk" ] || continue
    name=${blk##*/}
    model=$(cat "$blk/device/model" 2>/dev/null)
    model=$(echo $model)
    size=$(gb "$blk")
    [ "$size" -gt 0 ] || continue
    case $name in
        nvme*)
            if [ -e /.dsm-nvme-system ]; then
                role="DSM install target (NVMe mode)"; installable=$((installable + 1))
            else
                role="NVMe: NOT used by the installer (left untouched)"
            fi ;;
        sd*) role="not mapped to a DSM drive slot (not used)" ;;
        *) role="DSM install target"; installable=$((installable + 1)) ;;
    esac
    echo "   /dev/$name  ${size} GB  ${model:-?}  -> $role"
    # Existing contents: partition table, filesystems, labels.
    found=""
    for part in "$blk"/"$name"*; do
        [ -e "$part/partition" ] || continue
        info=$(/usr/sbin/blkid "/dev/${part##*/}" 2>/dev/null)
        type=$(echo "$info" | grep -o ' TYPE="[^"]*"' | cut -d'"' -f2)
        label=$(echo "$info" | grep -o ' LABEL="[^"]*"' | cut -d'"' -f2)
        echo "      ${part##*/}  $(gb "$part") GB  ${type:-unknown}${label:+  label=$label}"
        found="$found ${type:-?}"
    done
    if [ -z "$found" ]; then
        own=$(/usr/sbin/blkid "/dev/$name" 2>/dev/null | grep -o ' TYPE="[^"]*"' | cut -d'"' -f2)
        [ -n "$own" ] && echo "      whole disk: $own" && found=$own
    fi
    case "$role" in
        "DSM install target"*)
            case "$found" in
                "") echo "      empty" ;;
                *linux_raid_member*) echo "      has a DSM/Linux RAID layout (existing DSM can be kept or reinstalled)" ;;
                *) warn "/dev/$name has data ($found ): installing DSM will ERASE it" ;;
            esac ;;
        NVMe*)
            [ -n "$found" ] && echo "      has data ($found ): kept, the installer does not touch NVMe" ;;
    esac
done
[ "$installable" -gt 0 ] || warn "no disk DSM can install on: connect a SATA disk"

echo "== Network"
nics=0
for dev in /sys/bus/pci/devices/*; do
    case $(cat "$dev/class") in 0x0200*) ;; 0x0280*) echo "   ${dev##*/} Wi-Fi [$(pci_id "$dev")]: not supported by DSM"; continue ;; *) continue ;; esac
    nics=$((nics + 1))
    drv=$(pci_driver "$dev")
    ifs=$(echo $(ls "$dev/net" 2>/dev/null))
    echo "   ${dev##*/} Ethernet [$(pci_id "$dev")] driver: ${drv:-none} ${ifs:+interface: $ifs}"
    [ -n "$drv" ] || warn "${dev##*/} Ethernet [$(pci_id "$dev")] has no driver in this DSM: no network on it"
done
[ "$nics" -gt 0 ] || warn "no wired network card: the web installer will not be reachable"
for ifc in /sys/class/net/eth*; do
    [ -e "$ifc" ] || continue
    addr=$(ip -4 addr show "${ifc##*/}" 2>/dev/null | grep -o 'inet [0-9.]*' | cut -d' ' -f2)
    echo "   ${ifc##*/}: link $(cat "$ifc/operstate") ${addr:+IP $addr  ->  http://$addr:5000 (installer), telnet $addr}"
done

echo "== Console"
if [ -e /sys/class/graphics/fb0 ]; then
    size=$(cat /sys/class/graphics/fb0/virtual_size 2>/dev/null)
    echo "   screen: $(cat /sys/class/graphics/fb0/name 2>/dev/null) ${size%,*}x${size#*,}"
else
    echo "   screen: none (console on serial port ttyS0)"
fi
kbd=$(grep -il 'keyboard' /sys/class/input/input*/name 2>/dev/null | wc -l)
echo "   keyboards: $kbd"
exit 0
