#!/bin/sh
# Installer-only root console (no password): local screen/serial, and telnet
# on port 23 (started from /etc/rc). Never installed into DSM on the disks.
export HOME=/root USER=root LOGNAME=root SHELL=/bin/sh
export PS1='installer-root# '
cd / || exit 1

# Recovery tools from the stick's DSMTOOLS partition (SynoCli packages, see
# scripts/build-usb-image.py) or fetched over network if netbooting.
# Their binaries load libraries from /var/packages/<package>/target/lib,
# so link that to the unpacked package.
if [ ! -d /tools ] || [ -z "$(ls -A /tools 2>/dev/null)" ]; then
    part=$(/usr/sbin/blkid -o device -t LABEL=DSMTOOLS 2>/dev/null | head -n 1)
    if [ -z "$part" ]; then
        for candidate in /dev/usb*p4 /dev/sd?4 /dev/sd??4 /dev/usb*p5 /dev/sd?5 /dev/sd??5 /dev/nvme*p5; do
            [ -b "$candidate" ] || continue
            label=$(dd if="$candidate" bs=1 skip=1144 count=16 2>/dev/null)
            case $label in DSMTOOLS*) part=$candidate; break ;; esac
        done
    fi
    if [ -n "$part" ]; then
        mkdir -p /tools && mount -t ext4 -o ro "$part" /tools
    elif grep -q 'dsm_boot=net' /proc/cmdline; then
        host=
        for arg in $(cat /proc/cmdline); do
            case "$arg" in dsm_net=tftp://*) host=${arg#dsm_net=tftp://} ;; esac
        done
        if [ -n "$host" ]; then
            echo "Fetching installer recovery tools (SynoCli) from $host..."
            mkdir -p /tools
            curl -sf --max-time 60 "http://$host:8080/tools.tar.gz" | tar -xz -C /tools 2>/dev/null ||
                curl -sf --max-time 180 "tftp://$host/tools.tar.gz" | tar -xz -C /tools 2>/dev/null || true
        fi
    fi
fi
if [ -d /tools ] && [ -n "$(ls -A /tools 2>/dev/null)" ]; then
    for dir in /tools/*/; do
        package=$(basename "$dir")
        [ "$package" = locale ] && continue
        mkdir -p "/var/packages/$package"
        [ -e "/var/packages/$package/target" ] || ln -s "/tools/$package" "/var/packages/$package/target"
        for sub in bin sbin; do
            [ -d "$dir$sub" ] && PATH="$PATH:$dir$sub"
        done
        [ -d "${dir}share/terminfo" ] && TERMINFO_DIRS="${TERMINFO_DIRS:+$TERMINFO_DIRS:}${dir}share/terminfo"
        # Some tools need libraries from another package (mc: libe2p from
        # synocli-disk); DSM would provide those. Link only libraries the
        # ramdisk lacks, so its own libraries are never replaced.
        for lib in "${dir}"lib/*.so*; do
            [ -e "$lib" ] && [ ! -e "/usr/lib/${lib##*/}" ] && ln -s "$lib" "/usr/lib/${lib##*/}"
        done
    done
    # Synology's glibc ships no UTF-8 locale and tmux refuses to start without
    # one; give tmux (only) the C.UTF-8 locale from the tools partition.
    tmux=$(ls /tools/*/bin/tmux 2>/dev/null | head -n 1)
    if [ -n "$tmux" ] && [ -d /tools/locale/C.UTF-8 ]; then
        mkdir -p /usr/local/tools-bin
        printf '#!/bin/sh\nLOCPATH=/tools/locale LC_ALL=C.UTF-8 exec %s "$@"\n' "$tmux" \
            > /usr/local/tools-bin/tmux
        chmod 755 /usr/local/tools-bin/tmux
        PATH="/usr/local/tools-bin:$PATH"
    fi
    export PATH TERMINFO_DIRS
    [ -n "$TERM" ] && [ "$TERM" != dumb ] || export TERM=linux
    tools_note=' Recovery tools: testdisk, ncdu, e2fsck, htop, mc, nano, lsblk... (see /tools)'
fi
echo "DSM installer root console (no password).${tools_note:-}"
echo 'Make the disks bootable without the stick: hdd-boot-setup'
# Hardware check from installer start-up (full report: hw-check).
if [ -s /var/log/hw-report.txt ]; then
    grep -E '^!!|DSM install target' /var/log/hw-report.txt
    echo 'Full hardware report: hw-check'
fi
# The installer does not announce itself on the network (no ssdpd/avahi), so
# show where to reach it. hw-check runs before DHCP, so look up the address now.
for ifc in /sys/class/net/eth*; do
    [ -e "$ifc" ] || continue
    addr=$(ip -4 addr show "${ifc##*/}" 2>/dev/null | grep -o 'inet [0-9.]*' | cut -d' ' -f2)
    [ -n "$addr" ] && echo "Web installer: http://$addr:5000   (telnet $addr)"
done
exec /bin/sh -i
