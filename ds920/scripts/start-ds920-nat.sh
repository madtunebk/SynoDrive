#!/usr/bin/env bash
# DS920+ UEFI installer VM with QEMU user-mode NAT networking.
set -euo pipefail
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
runtime="$PWD/dev/ds920-runtime"
mkdir -p "$runtime"
boot_image="${DSM_BOOT_IMAGE:-$runtime/nat-boot-usb-vga-console.img}"
ovmf_vars="$runtime/nat-ovmf-vars.fd"
if [[ ! -e $boot_image ]]; then
    bash scripts/build-tools.sh
    bash scripts/build-custom-kernel-4.4.sh
    python3 scripts/build-ds920.py \
        --kernel dev/fbcon-build/out/zImage-ds920-vga --usb "$boot_image"
fi
if [[ ! -e $ovmf_vars ]]; then
    cp /usr/share/OVMF/OVMF_VARS_4M.fd "$ovmf_vars"
fi
for disk in 1 2; do
    image="$runtime/nat-hdd$disk.qcow2"
    if [[ ! -e $image ]]; then
        qemu-img create -f qcow2 "$image" 24G
    fi
done

accelerator=(-accel tcg -cpu max)
if [[ -r /dev/kvm && -w /dev/kvm ]]; then
    accelerator=(-enable-kvm -cpu host)
fi
netdev='user,id=net0,hostfwd=tcp:127.0.0.1:15010-:5000,hostfwd=tcp:127.0.0.1:12333-:23'
if [[ ${DSM_NAT_NO_FORWARD:-0} == 1 ]]; then
    netdev='user,id=net0'
fi

printf '%s\n' 'DS920+ UEFI VM using QEMU NAT.' \
    "Boot USB: $boot_image" \
    "Disks: $runtime/nat-hdd1.qcow2 and nat-hdd2.qcow2"
echo 'Choose "Install / Recover DSM" for blank disks; use "Run DSM" after installation.'
if [[ ${DSM_NAT_NO_FORWARD:-0} != 1 ]]; then
    echo 'DSM web: http://127.0.0.1:15010/ (after the guest starts its web installer)'
fi
exec qemu-system-x86_64 \
    -name 'DS920+ NAT UEFI installer' -machine pc \
    "${accelerator[@]}" -m 4096 -smp 2 \
    -drive "if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd" \
    -drive "if=pflash,format=raw,file=$ovmf_vars" \
    -device VGA,addr=0x2 \
    -device qemu-xhci,id=bootxhci,addr=0x5 \
    -drive "file=$boot_image,format=raw,if=none,id=usbstick" \
    -device usb-storage,drive=usbstick,bus=bootxhci.0,serial=DSMUSB,bootindex=0 \
    -device ich9-ahci,id=ahci,addr=0x12 \
    -drive "file=$runtime/nat-hdd1.qcow2,format=qcow2,if=none,id=hdd1" \
    -device ide-hd,drive=hdd1,bus=ahci.0,serial=DS920TEST1,model=DSMTEST-HDD,ver=1.0 \
    -drive "file=$runtime/nat-hdd2.qcow2,format=qcow2,if=none,id=hdd2" \
    -device ide-hd,drive=hdd2,bus=ahci.1,serial=DS920TEST2,model=DSMTEST-HDD,ver=1.0 \
    -netdev "$netdev" \
    -device igb,netdev=net0,mac=52:54:00:92:30:01,addr=0x3 \
    -serial stdio -serial null -serial null -monitor none -display "${DSM_DISPLAY:-sdl}"
