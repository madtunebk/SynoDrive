#!/usr/bin/env bash
# Start DS920+ boot test in QEMU/KVM
set -euo pipefail

boot_mode=installer
case ${1:-} in
    ''|--installer) ;;
    --run) boot_mode=run ;;
    --usb) boot_mode=usb ;;
    *) echo 'Usage: bash scripts/start-ds920.sh [--installer | --run | --usb]' >&2; exit 2 ;;
esac

cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
runtime="$PWD/dev/ds920-runtime"
mkdir -p "$runtime"

# Ensure sparse test disks exist
for i in 1 2; do
    if [[ ! -f "$runtime/hdd$i.img" ]]; then
        echo "Creating sparse 20GB test disk hdd$i.img..."
        truncate -s 20G "$runtime/hdd$i.img"
    fi
done

if [[ ! -e "$runtime/installer-logs.img" ]]; then
    truncate -s 256M "$runtime/installer-logs.img"
    mkfs.vfat -n DSMLOGS "$runtime/installer-logs.img"
fi

accelerator=(-accel tcg -cpu max)
if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    accelerator=(-enable-kvm -cpu host)
fi

# Network: igb Gigabit network card with port forward
net_args=(-netdev 'user,id=net0,hostfwd=tcp:127.0.0.1:5000-:5000,hostfwd=tcp:127.0.0.1:2222-:22,hostfwd=tcp:127.0.0.1:2323-:23'
          -device 'igb,netdev=net0,mac=52:54:00:92:30:01,addr=0x3')

if [[ -n "${DSM_TAP:-}" ]] && [[ -d "/sys/class/net/$DSM_TAP" ]]; then
    net_args=(-netdev "tap,id=net0,ifname=$DSM_TAP,script=no,downscript=no"
              -device 'igb,netdev=net0,mac=52:54:00:92:30:01,addr=0x3')
fi

display_opt="${DSM_DISPLAY:-none}"
if [[ "$display_opt" == "none" && -n "${DISPLAY:-}" ]]; then
    display_opt="gtk"
fi

if [[ "$boot_mode" == "usb" ]]; then
    # Full UEFI boot using OVMF (Secure Boot OFF) and the DS920+ USB image
    if [[ ! -f "$runtime/dsm-usb.img" ]]; then
        echo "Building DS920+ UEFI USB image..."
        python3 scripts/build-ds920.py
    fi
    [[ -f "$runtime/ovmf-vars.fd" ]] || cp /usr/share/OVMF/OVMF_VARS_4M.fd "$runtime/ovmf-vars.fd"
    boot=(
        -drive "if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd"
        -drive "if=pflash,format=raw,file=$runtime/ovmf-vars.fd"
        -device qemu-xhci,id=xhci,addr=0x5
        -drive "file=$runtime/dsm-usb.img,format=raw,if=none,id=usbstick"
        -device usb-storage,drive=usbstick,bus=xhci.0,serial=DSMUSB,bootindex=0
    )
    echo "Starting DS920+ in QEMU via UEFI firmware (Secure Boot: OFF, USB Stick)..."
else
    python3 scripts/patch-ds920-kernel.py
    python3 scripts/patch-ds920-rd.py
    python3 scripts/create-ds920-boot-media.py
    args='root=/dev/md0 syno_hw_version=DS920+ vender_format_version=2 netif_num=1 mac1=525400923001 syno_ttyS0=serial,0x3f8 syno_ttyS1=serial,0x2f8 syno_ttyS2=serial,0x3e8 console=ttyS0,115200n8 console=tty0 loglevel=0 panic=10 idle=nomwait processor.max_cstate=1 brd.max_part=4 ramdisk_size=327680'
    [[ $boot_mode != installer ]] || args+=' force_junior'
    boot=(
        -kernel "$runtime/zImage-ds920" -initrd "$runtime/rd-ds920.gz" -append "$args"
        -device usb-ehci,id=logusb,addr=0x6
        -drive "file=$runtime/synoboot.img,format=raw,if=none,id=synoboot"
        -device usb-storage,drive=synoboot,bus=logusb.0,serial=SYNOBOOT
        -drive "file=$runtime/installer-logs.img,format=raw,if=none,id=logdrive"
        -device usb-storage,drive=logdrive,bus=logusb.0,serial=DSMLOGS
    )
    echo "Starting DS920+ in QEMU (Direct Kernel, ${accelerator[*]})..."
fi

echo "Boot mode: $boot_mode"
echo "Network controller: igb (Intel Gigabit Ethernet)"
echo "Web UI will be available at: http://localhost:5000"
echo "Root telnet console: telnet localhost 2323"
echo "Press Ctrl+C to stop."

exec qemu-system-x86_64 \
    -name 'DS920+ QEMU boot test' -machine pc \
    "${accelerator[@]}" -m 4096 -smp 4 \
    "${boot[@]}" \
    -device VGA,addr=0x2 \
    -device ich9-ahci,id=ahci,addr=0x12 \
    -drive "file=$runtime/hdd1.img,format=raw,if=none,id=hdd1" \
    -device ide-hd,drive=hdd1,bus=ahci.0,serial=DS920TEST1,model=DSMTEST-HDD,ver=1.0 \
    -drive "file=$runtime/hdd2.img,format=raw,if=none,id=hdd2" \
    -device ide-hd,drive=hdd2,bus=ahci.1,serial=DS920TEST2,model=DSMTEST-HDD,ver=1.0 \
    "${net_args[@]}" \
    -serial stdio -serial null -serial null -monitor none \
    -display "$display_opt"
