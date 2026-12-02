#!/bin/sh
# Save snapshots on the dedicated FAT USB, optionally also uploading over HTTP.
host=
for arg in $(cat /proc/cmdline); do
    case "$arg" in sharefs_host=*) host=${arg#sharefs_host=} ;; esac
done
log_mount=/mnt/installer-logs
mounted=no
mkdir -p "$log_mount"
while :; do
    # Restore aliases after native startup remounts /dev.
    /bin/sh /synoboot-alias
    if [ "$mounted" != yes ]; then
        while read -r major minor blocks device_name; do
            case "$major" in ''|*[!0-9]*) continue ;; esac
            device="/dev/$device_name"
            is_logs=no
            if [ -x /usr/sbin/blkid ] &&
                /usr/sbin/blkid "$device" 2>/dev/null | grep -q 'LABEL="DSMLOGS"'; then
                is_logs=yes
            else
                label=$(dd if="$device" bs=1 skip=71 count=11 2>/dev/null)
                case $label in DSMLOGS*) is_logs=yes ;; esac
            fi
            if [ "$is_logs" = yes ]; then
                if mount -t vfat -o rw "$device" "$log_mount"; then
                    mounted=yes
                    mkdir -p "$log_mount/logs"
                    echo "Installer log USB mounted: $device" > /dev/console
                fi
                break
            fi
        done < /proc/partitions
    fi
    dmesg > /tmp/installer-dmesg.txt
    cat /proc/partitions > /tmp/installer-partitions.txt
    cat /proc/cmdline > /tmp/installer-cmdline.txt
    cat /proc/mounts > /tmp/installer-mounts.txt
    archive_ready=no
    if tar -cf /tmp/installer-logs.tar /var/log /tmp/installer-dmesg.txt \
        /tmp/installer-partitions.txt /tmp/installer-cmdline.txt \
        /tmp/installer-mounts.txt /tmp/installer-log-collector.log; then
        [ -s /tmp/installer-logs.tar ] && archive_ready=yes
    fi
    if [ "$mounted" = yes ]; then
        cp /tmp/installer-log-collector.log "$log_mount/logs/collector.log"
        if [ "$archive_ready" = yes ]; then
            if cp /tmp/installer-logs.tar "$log_mount/logs/snapshot.tmp"; then
                mv "$log_mount/logs/snapshot.tmp" "$log_mount/logs/installer-logs.tar"
            fi
        fi
        sync
    fi
    if [ -n "$host" ] && [ "$archive_ready" = yes ]; then
        /usr/bin/curl --silent --max-time 10 --fail \
            --data-binary @/tmp/installer-logs.tar \
            "http://$host:8765/logs" >/dev/null 2>&1
    fi
    sleep 15
done
