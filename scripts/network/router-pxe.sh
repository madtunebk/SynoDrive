#!/bin/sh
# PXE server for the DSM netboot tree (build-usb-image.py --netboot), run by
# hand on a compatible router from its USB stick (/opt = USB):
#   /opt/pxe/pxe.sh start | stop | status
# Nothing is written to the router's flash and nothing starts at boot.
#   TFTP: a second dnsmasq, TFTP only (-C /dev/null: no router config,
#         --port=0: no DNS), on the MikroTik-side address.
#   HTTP: Entware nginx on :8080 (GRUB loads font, splash, kernel and ramdisk
#         over HTTP when it answers, TFTP otherwise).
# Set PXE_ADDR to the router address used as the DHCP next-server.
# Review the firewall rules below for your own network topology.
#                boot-file-name=boot/grub/x86_64-efi/core.efi
addr=${PXE_ADDR:?set PXE_ADDR to the PXE server address}
root=/opt/pxe/tftp
pid=/opt/pxe/dnsmasq-tftp.pid
log=/opt/pxe/tftp.log
nginx_conf=/opt/etc/nginx/pxe-test.conf

rule() {	# rule add|del TABLE CHAIN ARGS...
    action=$1 table=$2
    shift 2
    if iptables -t "$table" -C "$@" 2>/dev/null; then
        [ "$action" = del ] && iptables -t "$table" -D "$@"
    else
        [ "$action" = add ] && iptables -t "$table" -I "$@"
    fi
}

rules() {
    for proto_port in udp:69 tcp:8080; do
        proto=${proto_port%:*} port=${proto_port#*:}
        for ifc in eth0 br0; do
            rule "$1" nat PREROUTING -i "$ifc" -d "$addr" -p "$proto" --dport "$port" -j ACCEPT
        done
        rule "$1" filter INPUT -i eth0 -p "$proto" --dport "$port" -j ACCEPT
    done
}

running() { [ -f "$pid" ] && kill -0 "$(cat "$pid")" 2>/dev/null; }

case "$1" in
start)
    rules add
    if running; then
        echo "TFTP already running (pid $(cat "$pid"))"
    else
        /usr/sbin/dnsmasq -C /dev/null --port=0 --enable-tftp --tftp-root="$root" \
            --listen-address="$addr" --bind-interfaces --pid-file="$pid" --log-facility="$log"
    fi
    mkdir -p /opt/var/log/nginx /opt/var/run
    /opt/sbin/nginx -c "$nginx_conf" -s reload 2>/dev/null || /opt/sbin/nginx -c "$nginx_conf"
    "$0" status
    ;;
stop)
    running && kill "$(cat "$pid")"
    rm -f "$pid"
    /opt/sbin/nginx -c "$nginx_conf" -s stop 2>/dev/null
    rules del
    echo "PXE stopped"
    ;;
status)
    running && echo "TFTP: running (pid $(cat "$pid")), log $log" || echo "TFTP: stopped"
    pidof nginx >/dev/null 2>&1 &&
        echo "HTTP: running on :8080, log /opt/var/log/nginx/pxe-access.log" || echo "HTTP: stopped"
    ;;
*)
    echo "usage: $0 start|stop|status"
    exit 2
    ;;
esac
