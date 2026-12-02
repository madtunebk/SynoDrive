#!/usr/bin/env python3
"""Build a patched ramdisk for DS920+ (kernel 4.4, platform geminilake)."""
import json
import lzma
import os
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parent.parent.parent
MODEL_DIR = Path(__file__).resolve().parent.parent
REFERENCE = Path(os.environ.get('DSM_REFERENCE', MODEL_DIR / 'reference/ds920'))
RUNTIME = Path(os.environ.get('DSM_RUNTIME', MODEL_DIR / 'dev/ds920-runtime'))
EXTRA_MODULES = REFERENCE / 'extra-modules'

HARDWARE_OFF = [key.encode() for key in (
    'support_disk_compatibility', 'support_fan', 'support_fan_adjust_dual_mode',
    'support_buzzer', 'support_led_behavior_v2', 'support_leds_atmega1608',
    'support_led_brightness_adjustment', 'support_power_recovery',
    'support_auto_poweron',
)]

MODULE_NAMES = [
    'font', 'bitblit', 'softcursor', 'fb_sys_fops',
    'igb', 'igbvf', 'e1000e', 'e1000', 'virtio', 'virtio_net', 'virtio_pci', 'virtio_ring',
    'fb', 'fbdev', 'fbcon', 'cfbfillrect', 'cfbcopyarea', 'cfbimgblt',
    'atkbd', 'i8042', 'r8125'
]
FB_MODULE_NAMES = {
    'font', 'bitblit', 'softcursor', 'fb_sys_fops', 'fb', 'fbdev', 'fbcon',
    'cfbfillrect', 'cfbcopyarea', 'cfbimgblt',
}


def append_entry(output, header, name_bytes, data):
    header = bytearray(header)
    header[54:62] = f'{len(data):08x}'.encode()
    header[94:102] = f'{len(name_bytes):08x}'.encode()
    output.extend(header + name_bytes)
    output.extend(b'\0' * (-len(output) % 4))
    output.extend(data)
    output.extend(b'\0' * (-len(output) % 4))


def strip_dtb_gpio(data):
    header = list(struct.unpack_from('>10I', data))
    assert header[0] == 0xD00DFEED, 'Invalid DTB magic'
    start, strings = header[2:4]
    end = start + header[9]
    pos = start
    nodes = []
    out = bytearray()
    while pos < end:
        token_start = pos
        token = struct.unpack_from('>I', data, pos)[0]
        pos += 4
        if token == 1:
            name_end = data.index(0, pos)
            nodes.append(data[pos:name_end].decode())
            pos = (name_end + 4) & ~3
            out.extend(data[token_start:pos])
        elif token == 2:
            nodes.pop()
            out.extend(data[token_start:pos])
        elif token == 3:
            size, name_off = struct.unpack_from('>II', data, pos)
            pos += 8
            pos = (pos + size + 3) & ~3
            pname = data[strings + name_off:data.index(0, strings + name_off)].decode()
            if len(nodes) >= 2 and nodes[1].startswith('internal_slot@') and pname in ('detect_pin_gpio', 'power_pin_gpio'):
                continue
            out.extend(data[token_start:pos])
        elif token in (4, 9):
            out.extend(data[token_start:pos])
            if token == 9:
                break
    delta = len(out) - header[9]
    header[1] += delta
    header[9] = len(out)
    for field in (3, 4):
        if header[field] >= end:
            header[field] += delta
    result = bytearray(data[:start] + out + data[end:])
    struct.pack_into('>10I', result, 0, *header)
    return bytes(result)


def patch_synobios(data: bytes) -> bytes:
    """Stub out synobios functions that drive Synology-only hardware.

    The offsets differ per model (DS923+ and DS920+ ship different binaries),
    so resolve each function through the module's own ELF symbol table and
    patch its prologue: a PC has no front-panel MCU, Seiko RTC or I2C bus, and
    leaving these live makes synobios fail to load and the installer reboot.
    "return 0" for void/int helpers, "return -1" for the status getters.
    """
    import struct as _s

    RET0 = bytes.fromhex('31c0c390')          # xor eax,eax ; ret ; nop
    RETERR = bytes.fromhex('b8ffffffffc3')    # mov eax,-1 ; ret
    targets = {
        'synobios_lock_ttyS_write': RET0,
        'synobios_lock_ttyS_current': RETERR,
        'synobios_rtc_init': RET0,
        'rtc_seiko_time_correction_get': RET0,
        'rtc_seiko_auto_poweron_init': RET0,
        'linuxI2CCharWrite': RET0,
        'linuxI2CCharRead': RET0,
        'linuxI2CSmbusRegRead': RET0,
        'HWMONGetCurrentStatusByMicroP': RETERR,
        'SYNOIOGetCurrentStatusByMicroP': RETERR,
        'SetupDiskLedMap': RET0,
    }

    buf = bytearray(data)
    if buf[:4] != b'\x7fELF':
        return bytes(buf)
    is64 = buf[4] == 2
    if not is64:
        return bytes(buf)
    e_shoff = _s.unpack_from('<Q', buf, 0x28)[0]
    e_shentsize = _s.unpack_from('<H', buf, 0x3a)[0]
    e_shnum = _s.unpack_from('<H', buf, 0x3c)[0]
    e_shstrndx = _s.unpack_from('<H', buf, 0x3e)[0]

    def sh(i):
        o = e_shoff + i * e_shentsize
        name, typ = _s.unpack_from('<II', buf, o)
        addr, off, size = _s.unpack_from('<QQQ', buf, o + 0x10)
        link, info = _s.unpack_from('<II', buf, o + 0x28)
        entsize = _s.unpack_from('<Q', buf, o + 0x38)[0]
        return dict(name=name, type=typ, addr=addr, off=off, size=size,
                    link=link, entsize=entsize)

    shstr = sh(e_shstrndx)

    def secname(s_):
        e = buf.index(b'\0', shstr['off'] + s_['name'])
        return buf[shstr['off'] + s_['name']:e].decode()

    secs = [sh(i) for i in range(e_shnum)]
    text = next((s_ for s_ in secs if secname(s_) == '.text'), None)
    symtab = next((s_ for s_ in secs if s_['type'] == 2), None)   # SHT_SYMTAB
    if text is None or symtab is None:
        return bytes(buf)
    strtab = secs[symtab['link']]
    delta = text['off'] - text['addr']

    count = symtab['size'] // symtab['entsize']
    for i in range(count):
        o = symtab['off'] + i * symtab['entsize']
        st_name, st_info = _s.unpack_from('<IB', buf, o)
        st_value = _s.unpack_from('<Q', buf, o + 8)[0]
        if (st_info & 0xf) != 2:      # STT_FUNC
            continue
        e = buf.index(b'\0', strtab['off'] + st_name)
        nm = buf[strtab['off'] + st_name:e].decode(errors='replace')
        repl = targets.get(nm)
        if repl is None:
            continue
        fo = st_value + delta
        if buf[fo:fo + 3] != bytes.fromhex('554889'):   # push rbp; mov rbp,rsp
            continue
        buf[fo:fo + len(repl)] = repl
    return bytes(buf)


def main():
    builtin_fb = os.environ.get('DSM_BUILTIN_FB') == '1'
    source = lzma.LZMADecompressor(format=lzma.FORMAT_ALONE).decompress(
        (REFERENCE / 'rd.gz').read_bytes())
    output = bytearray()
    position = 0
    extras_added = False
    compatibility_patched = False
    database_patched = False
    console_patched = False
    bios_flash_disabled = False
    rc_scripts_removed = 0
    updater_wrapped = False
    hdd_sync_hooked = False
    dtb_patched = False

    while source[position:position + 6] == b'070701':
        header = bytearray(source[position:position + 110])
        fields = [int(header[6 + i * 8:14 + i * 8], 16) for i in range(13)]
        name_size, size = fields[11], fields[6]
        name_bytes = source[position + 110:position + 110 + name_size]
        name = name_bytes[:-1].decode()
        start = (position + 110 + name_size + 3) & ~3
        data = source[start:start + size]
        position = (start + size + 3) & ~3

        if name == 'usr/lib/modules/phy_alloc.ko':
            bios_flash_disabled = True
            continue

        if name.startswith('usr/syno/etc/rc.d/J') and name != 'usr/syno/etc/rc.d/J01httpd.sh':
            rc_scripts_removed += 1
            continue

        if name == 'usr/syno/bin/scemd':
            command = b'%s/updater -v %s > /dev/null 2>&1'
            replacement = b'/qemu-updater %s %s'
            assert data.count(command + b'\0') == 1, 'Review native updater command'
            data = data.replace(command + b'\0', replacement.ljust(len(command), b' ') + b'\0')
            updater_wrapped = True


        if name == 'usr/sbin/getty':
            header[14:22] = b'000081ed'  # Executable regular file, mode 0755
            data = (b'#!/bin/sh\n'
                    b'login="/bin/busybox getty -n -l /installer-console.sh"\n'
                    b'case "$*" in\n'
                    b'    *console*)\n'
                    b'        exec $login 115200 ttyS0 ;;\n'
                    b'    *ttyS0*) exec $login "$@" ;;\n'
                    b'    *ttyS[1-9]*)\n'
                    b'        port=${*##* }\n'
                    b'        [ "$(cat /sys/class/tty/$port/type 2>/dev/null)" = 0 ] && exec sleep 2147483647\n'
                    b'        exec /bin/busybox getty "$@" ;;\n'
                    b'    *) exec /bin/busybox getty "$@" ;;\n'
                    b'esac\n')
            console_patched = True

        if name == 'usr/syno/sbin/check_root_junior_match.sh':
            header[14:22] = b'000081ed'  # Mode 0755
            data = b'#!/bin/sh\nexit 0\n'

        if name == 'etc/rc':
            marker = b'export HOME PATH\n'
            assert data.count(marker) == 1
            data = data.replace(marker, marker
                                + b'/bin/sh /installer-save-logs.sh >/tmp/installer-log-collector.log 2>&1 &\n'
                                + b'/bin/busybox inetd /etc/inetd-installer.conf\n')
            scemd = b'RCMsg "Starting scemd"\n'
            assert data.count(scemd) == 1, 'Review installer rc (scemd start)'
            data = data.replace(scemd, b'/usr/sbin/drivedb /var/lib/disk-compatibility/*_host_v7.db\n'
                                + b'/usr/sbin/hw-check > /var/log/hw-report.txt 2>&1\n'
                                + b'/bin/sh /hdd-boot-setup --save\n' + scemd)
            # The USB list loads usbhid/hid-generic but not usbcore (that is
            # done earlier only on branches this platform never takes), so
            # every USB symbol fails to resolve and the console fills with
            # "Unknown symbol usb_*". Load usb-common and usbcore first.
            usb_list = b'KERNEL_MODULES="phy-stih407-usb'
            assert data.count(usb_list) == 1, 'Review installer rc (USB module list)'
            data = data.replace(usb_list, b'KERNEL_MODULES="usb-common usbcore phy-stih407-usb')

        if name == 'linuxrc.syno.impl':
            start = data.index(b'# insert Etron USB3.0 drivers\n')
            end = data.index(b'# insert SD Card drivers\n', start)
            block = data[start:end]
            assert block.count(b'insmod ${ETRONDriver}') == 3
            data = (data[:start] + b'if [ -f "$ETRONDriver" ]; then\n'
                    + block + b'fi\n\n' + data[end:])
            mounted = b'\tcat "$FsckLog" >> "${Mnt}/.log.junior/fsck/root.log"\n'
            assert data.count(mounted) == 1, 'Review DSM root mount point'
            data = data.replace(mounted, mounted + b'\t/bin/sh /hdd-boot-setup\n')
            handover = b'# DSM#150070 - /.SynoUpgrade.tar* occupied space\n'
            assert data.count(handover) == 1, 'Review DSM hand-over point'
            data = data.replace(handover, b'/bin/sh /qemu-sync-hdd "$Mnt"\n\n' + handover)
            hdd_sync_hooked = True

        if name == 'usr/lib/modules/synobios.ko':
            data = patch_synobios(data)

        if name == 'linuxrc.syno':
            anchor = b'Main() {\n'
            assert data.count(anchor) == 1
            aliases = (b'/bin/sh /storage-map\n'
                       b'/bin/sh /load-console\n'
                       b'echo "=== Synology DS920+ UEFI Boot: Initializing Storage & RAID ===" > /dev/console 2>/dev/null || true\n'
                       b'/bin/sh /synoboot-alias --load-usb\n')
            data = data.replace(anchor, anchor + aliases)

        if name in ('etc/model.dtb', 'etc/model_r1.dtb', 'etc/model_r2.dtb'):
            data = strip_dtb_gpio(data)
            dtb_patched = True

        if name == 'etc/synoinfo.conf':
            data = data.replace(b'maxdisks="4"', b'maxdisks="16"')
            if b'internalportcfg=' in data:
                import re
                data = re.sub(rb'internalportcfg="[^"]*"', rb'internalportcfg="0xffff"', data)
            else:
                data += b'\ninternalportcfg="0xffff"\n'
            if b'esataportcfg=' in data:
                import re
                data = re.sub(rb'esataportcfg="[^"]*"', rb'esataportcfg="0x0000"', data)
            else:
                data += b'\nesataportcfg="0x0000"\n'

            for key in HARDWARE_OFF:
                setting = key + b'="yes"'
                if setting in data:
                    data = data.replace(setting, key + b'="no"')
                else:
                    data += b'\n' + key + b'="no"\n'
            compatibility_patched = True

        if name == 'var/lib/disk-compatibility/ds920+_host_v7.db':
            database = json.loads(data)
            interval = {
                'compatibility': 'support',
                'not_yet_rolling_status': 'support',
                'fw_dsm_update_status_notify': False,
                'barebone_installable': True,
                'barebone_installable_v2': 'auto',
                'smart_test_ignore': True,
                'smart_attr_ignore': True,
            }
            entry = {'size_gb': 129, 'compatibility_interval': [interval]}
            database['disk_compatbility_info']['DSMTEST-HDD'] = {
                'default': entry, '1.0': entry,
            }
            data = json.dumps(database).encode()
            database_patched = True

        if name == 'TRAILER!!!':
            entry_header = bytearray(header)
            entry_header[6:14] = b'fffffffe'
            entry_header[14:22] = b'000081a4'  # Regular file, mode 0644
            entry_header[38:46] = b'00000001'
            append_entry(output, entry_header, b'etc/inetd-installer.conf\0',
                         b'23 stream tcp nowait root /usr/sbin/telnetd telnetd -i -l /installer-console.sh\n')
            append_entry(output, entry_header, b'installer-save-logs.sh\0',
                         (ROOT / 'scripts/core/installer-save-logs.sh').read_bytes())
            entry_header[14:22] = b'000081ed'
            append_entry(output, entry_header, b'installer-console.sh\0',
                         (ROOT / 'scripts/core/installer-console.sh').read_bytes())
            append_entry(output, entry_header, b'qemu-updater\0',
                         (ROOT / 'scripts/qemu/qemu-updater.sh').read_bytes())
            append_entry(output, entry_header, b'qemu-sync-hdd\0',
                         (MODEL_DIR / 'scripts/qemu-sync-hdd.sh').read_bytes())
            append_entry(output, entry_header, b'syno-drive-db.sh\0',
                         (ROOT / 'scripts/core/syno-drive-db.sh').read_bytes())
            append_entry(output, entry_header, b'synoboot-alias\0',
                         (ROOT / 'scripts/core/synoboot-alias.sh').read_bytes())
            nvme_panel = ROOT / 'scripts/core/nvme-storage-panel.sh'
            if nvme_panel.is_file():
                append_entry(output, entry_header, b'nvme-storage-panel\0',
                             nvme_panel.read_bytes())
            append_entry(output, entry_header, b'storage-map\0',
                         (ROOT / 'scripts/core/storage-map.sh').read_bytes())
            append_entry(output, entry_header, b'usr/sbin/hw-check\0',
                         (ROOT / 'scripts/core/hw-check.sh').read_bytes())
            append_entry(output, entry_header, b'hdd-boot-update-prep\0',
                         (ROOT / 'scripts/hddboot/hdd-boot-update-prep.sh').read_bytes())
            append_entry(output, entry_header, b'hdd-boot-repatch\0',
                         (ROOT / 'scripts/hddboot/hdd-boot-repatch.sh').read_bytes())
            append_entry(output, entry_header, b'hdd-boot-guard\0',
                         (ROOT / 'scripts/hddboot/hdd-boot-guard.sh').read_bytes())
            append_entry(output, entry_header, b'hdd-boot-setup\0',
                         (ROOT / 'scripts/hddboot/hdd-boot-setup.sh').read_bytes())
            append_entry(output, entry_header, b'usr/sbin/hdd-boot-setup\0',
                         (ROOT / 'scripts/hddboot/hdd-boot-setup.sh').read_bytes())
            append_entry(output, entry_header, b'load-console\0',
                         (ROOT / 'scripts/core/load-console.sh').read_bytes())

            fbcon = MODEL_DIR / 'dev/fbcon-build/out'
            append_entry(output, entry_header, b'usr/sbin/setconsole\0',
                         (fbcon / 'setconsole').read_bytes())
            append_entry(output, entry_header, b'usr/sbin/bytepatch\0',
                         (fbcon / 'bytepatch').read_bytes())
            append_entry(output, entry_header, b'usr/sbin/dtbmap\0',
                         (fbcon / 'dtbmap').read_bytes())
            append_entry(output, entry_header, b'usr/sbin/drivedb\0',
                         (fbcon / 'drivedb').read_bytes())
            append_entry(output, entry_header, b'usr/sbin/hddboot\0',
                         (fbcon / 'hddboot').read_bytes())

            entry_header[14:22] = b'000081a4'
            if not builtin_fb:
                append_entry(output, entry_header, b'usr/lib/modules/efifb_ds920.ko\0',
                             (fbcon / 'efifb_ds920.ko').read_bytes())

            # Add extra kernel 4.4.302+ modules
            for mod_name in MODULE_NAMES:
                if builtin_fb and mod_name in FB_MODULE_NAMES:
                    continue
                mod_file = EXTRA_MODULES / f'{mod_name}.ko'
                if mod_file.is_file():
                    append_entry(output, entry_header, f'usr/lib/modules/{mod_name}.ko\0'.encode(),
                                 mod_file.read_bytes())

            extras_added = True

        append_entry(output, header, name_bytes, data)
        if name == 'TRAILER!!!':
            break
    else:
        raise ValueError('Unsupported or incomplete CPIO archive')

    assert extras_added, 'Loader files were not added'
    assert compatibility_patched, 'Disk compatibility setting was not patched'
    assert database_patched, 'Virtual drive database entry was not added'
    assert console_patched, 'Local root console was not patched'
    assert bios_flash_disabled, 'Vendor BIOS flash exclusion was not applied'
    assert rc_scripts_removed == 6, f'Review installer rc.d scripts ({rc_scripts_removed} removed)'
    assert updater_wrapped, 'Updater invocation was not wrapped'
    assert hdd_sync_hooked, 'HDD sync hook was not added'
    assert dtb_patched, 'model.dtb GPIO pins were not patched'

    output.extend(b'\0' * (-len(output) % 512))
    target = RUNTIME / 'rd-ds920.gz'
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(lzma.compress(bytes(output), format=lzma.FORMAT_ALONE))
    print(f'Patched ramdisk: {target} ({len(output)} -> {len(target.read_bytes())} bytes)')


if __name__ == '__main__':
    main()
