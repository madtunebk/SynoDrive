#!/bin/sh
# Bring up local screen, keyboard, and early network drivers.
if [ ! -e /sys/class/graphics/fb0 ]; then
    for module in fbdev fb font softcursor bitblit fb_sys_fops \
                  cfbfillrect cfbcopyarea cfbimgblt fbcon efifbdrv efifb_ds923 efifb_ds920 vesafb; do
        if [ -e "/lib/modules/$module.ko" ]; then
            insmod "/lib/modules/$module.ko" 2>/dev/null || true
        fi
    done
fi

for module in usb-common usbcore xhci-hcd xhci-pci ehci-hcd ehci-pci uhci-hcd usb-storage hid usbhid hid-generic i8042 atkbd \
              virtio_ring virtio virtio_pci virtio_net dca igb igbvf e1000e e1000 r8125 r8168; do
    if [ -e "/lib/modules/$module.ko" ]; then
        insmod "/lib/modules/$module.ko" 2>/dev/null || true
    fi
done

if [ -e /sys/class/graphics/fb0 ]; then
    /usr/sbin/setconsole /dev/tty1 2>/dev/null || true
fi
exit 0
