#!/bin/bash
# A Wi-Fi access point on the build host's own Wi-Fi card, for connect
# tests of the mainline product without anyone's credentials
# (doha_android#190, docs/mainline/WIFI.md "Connecting").
#
# Usage: mainline/android/wifi-ap/run-ap.sh start [config] | stop
#   start  build the image if needed, then run hostapd (default config
#          ht20.conf: open network "doha190test", 2437 MHz, HT20) and
#          dnsmasq (DHCP 192.168.190.10-50, host 192.168.190.1) in a
#          --net=host container with NET_ADMIN, so no sudo is needed.
#          wpa2.conf: WPA2-PSK network "doha206test" for key tests
#          (#206, passphrase in the file, a throwaway test value).
#   stop   remove the container and put the card back in managed mode
#          without an address.
# IFACE (default wlp11s0) must be a card that nothing else uses: the
# host's own Wi-Fi connection would be dropped.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
IFACE=${IFACE:-wlp11s0}
IMG=doha-wifi-ap:1
NAME=doha-ap
case ${1:-} in
start)
	cfg=${2:-ht20.conf}
	docker image inspect $IMG > /dev/null 2>&1 || docker build -q -t $IMG "$HERE"
	docker rm -f $NAME > /dev/null 2>&1 || true
	cfgdir=$(mktemp -d)
	sed "s/^interface=.*/interface=$IFACE/" "$HERE/$cfg" > "$cfgdir/$cfg"
	sed "s/wlp11s0/$IFACE/g" "$HERE/start.sh" > "$cfgdir/start.sh"
	chmod +x "$cfgdir/start.sh"
	docker run -d --name $NAME --net=host --cap-add=NET_ADMIN --cap-add=NET_RAW \
		-v "$cfgdir":/cfg:ro $IMG /cfg/start.sh "$cfg" > /dev/null
	for _ in $(seq 1 10); do
		docker logs $NAME 2>&1 | grep -q AP-ENABLED && { echo "AP up on $IFACE ($cfg)"; exit 0; }
		sleep 1
	done
	echo "AP didn't come up; docker logs $NAME" >&2; exit 1 ;;
stop)
	docker rm -f $NAME > /dev/null 2>&1 || true
	docker run --rm --net=host --cap-add=NET_ADMIN $IMG sh -c \
		"ip addr flush dev $IFACE; ip link set $IFACE down; iw dev $IFACE set type managed; ip link set $IFACE up"
	echo "$IFACE back to managed, no address" ;;
*)
	echo "usage: $0 start [config] | stop" >&2; exit 1 ;;
esac
