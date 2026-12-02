#!/bin/sh
# Runs inside installed DSM before syno-check-disk-compatibility.service.
# Adds every attached SATA/SAS/NVMe drive model to the host drive database as
# fully supported, so generic drives are not reported as "Unverified".
set -u
dbdir=/var/lib/disk-compatibility
# Probe jq directly: the installer's BusyBox sh has no `command` builtin.
if ! jq --version >/dev/null 2>&1; then
    # No jq (e.g. run from the installer ramdisk): use the C equivalent the
    # boot hook copies next to this script; it appends the same entries.
    drivedb=$(dirname "$0")/drivedb
    [ -x "$drivedb" ] || drivedb=/usr/sbin/drivedb
    if [ -x "$drivedb" ]; then
        exec "$drivedb" "$dbdir"/*_host_v7.db
    fi
    echo 'syno-drive-db: neither jq nor drivedb available' >&2
    exit 0
fi

trim() { printf '%s' "$1" | tr -s ' ' | sed 's/^ //; s/ $//'; }

for db in "$dbdir"/*_host_v7.db; do
    [ -f "$db" ] || continue
    tmp="$db.drive-db-tmp"
    cp -f "$db" "$tmp"
    for dev in /sys/block/sata* /sys/block/sd* /sys/block/nvme*n*; do
        [ -r "$dev/device/model" ] || continue
        model=$(trim "$(cat "$dev/device/model")")
        firmware=$(trim "$(cat "$dev/device/rev" "$dev/device/firmware_rev" 2>/dev/null | head -n1)")
        size_gb=$(( $(cat "$dev/size") * 512 / 1000000000 ))
        # Skip empty slots and media-less devices (e.g. card readers).
        [ -n "$model" ] && [ "$size_gb" -gt 0 ] || continue
        jq --arg model "$model" --arg fw "$firmware" --argjson size "$size_gb" '
            {compatibility: "support", not_yet_rolling_status: "support",
             fw_dsm_update_status_notify: false, barebone_installable: true,
             barebone_installable_v2: "auto", smart_test_ignore: false,
             smart_attr_ignore: false} as $ok
            | .disk_compatbility_info[$model].default =
                {size_gb: $size, compatibility_interval: [$ok]}
            | if $fw == "" then . else
                .disk_compatbility_info[$model][$fw] = {compatibility_interval: [$ok]}
              end' "$tmp" > "$tmp.new" && mv -f "$tmp.new" "$tmp" &&
            echo "syno-drive-db: $model ${firmware:-?} ${size_gb}GB -> supported"
    done
    if jq -e .disk_compatbility_info "$tmp" >/dev/null 2>&1; then
        cat "$tmp" > "$db"
    fi
    rm -f "$tmp" "$tmp.new"
done
exit 0
