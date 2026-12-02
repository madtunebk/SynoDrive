#!/usr/bin/env bash
# Build a model's netboot tree and push it to a configured PXE server.
#
#   scripts/network/push-pxe.sh ds920 [--build] [--full]
#   scripts/network/push-pxe.sh ds923 [--build] [--full]
#
#   --build  rebuild the netboot tree first (otherwise push what is there)
#   --full   replace the whole tree on the router, not just zImage + rd.gz
#            (needed when grub.cfg, the GRUB modules or the splash change)
#
# The router has no sftp-server, so scp does not work: files go over ssh with
# "cat > dest". DS920+ lives in its own subdirectory so both models can be
# served at once; the prefix baked into its core.efi must match, which is what
# NETBOOT_SUBDIR does at build time.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
host=${PXE_HOST:?set PXE_HOST to your PXE server SSH hostname}
tftp=${PXE_ROOT:-/opt/pxe/tftp}
http=${PXE_HTTP:?set PXE_HTTP to your PXE server base URL}

model=${1:-}
shift || true
build=no full=no
for arg in "$@"; do
    case $arg in
        --build) build=yes ;;
        --full)  full=yes ;;
        *) echo "unknown option: $arg" >&2; exit 2 ;;
    esac
done

case $model in
ds920)
    # Intel PCH SATA directly on bus 00. Stock patched
    # kernel: a custom VGA kernel loses the Synology symbols that synobios
    # and usbcore need (they sit behind MY_DEF_HERE).
    subdir=ds920/boot/grub
    remote=$tftp/ds920
    local_tree=$root/ds920/dev/ds920-netboot/ds920
    build_cmd=("$root/ds920/scripts/build-ds920.py" --netboot "$root/ds920/dev/ds920-netboot")
    ;;
ds923)
    # AMD R1000 (matches the stock DS923+ DTB).
    subdir=boot/grub
    remote=$tftp
    local_tree=$root/ds923/dev/ds923-netboot
    build_cmd=("$root/ds923/scripts/build-ds923.py"
               --kernel "$root/ds923/dev/fbcon-build/out/zImage-ds923-vga"
               --netboot "$root/ds923/dev/ds923-netboot")
    ;;
*)
    echo "usage: $0 ds920|ds923 [--build] [--full]" >&2
    exit 2
    ;;
esac

if [[ $build == yes ]]; then
    echo "==> building $model netboot tree"
    NETBOOT_SUBDIR=$subdir python3 "${build_cmd[@]}"
fi

[[ -f $local_tree/boot/zImage ]] || { echo "missing $local_tree/boot/zImage (run with --build)" >&2; exit 1; }

if [[ $full == yes ]]; then
    echo "==> replacing whole tree at $host:$remote"
    ssh "$host" "rm -rf $remote"
    if [[ $model == ds920 ]]; then
        (cd "$(dirname "$local_tree")" && tar cf - ds920 hddboot) | ssh "$host" "cd $tftp && tar xf -"
        ssh "$host" "cp -r $tftp/hddboot $remote/ 2>/dev/null || true"
    else
        (cd "$local_tree" && tar cf - boot) | ssh "$host" "cd $tftp && tar xf -"
    fi
else
    echo "==> pushing kernel and ramdisk to $host:$remote/boot"
    ssh "$host" "cat > $remote/boot/zImage" < "$local_tree/boot/zImage"
    ssh "$host" "cat > $remote/boot/rd.gz"  < "$local_tree/boot/rd.gz"
fi

echo "==> on the router"
ssh "$host" "ls -la $remote/boot/"

echo "==> served over HTTP"
prefix=""
[[ $model == ds920 ]] && prefix="/ds920"
for f in boot/zImage boot/rd.gz boot/grub/grub.cfg; do
    printf '  %-22s ' "$f"
    curl -s -o /dev/null -w '%{http_code}  %{size_download} bytes\n' "$http$prefix/$f" || echo unreachable
done

echo "==> local build sizes (must match the two above)"
ls -la "$local_tree/boot/zImage" "$local_tree/boot/rd.gz" | awk '{print "  " $5, $9}'
