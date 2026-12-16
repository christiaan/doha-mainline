#!/system/bin/sh
# doha-adbwifi: adb over Wi-Fi on a suspending phone (doha_android#220).
# Pure toybox sh (grep, sed, printf, sleep) plus iw (/system/bin/iw, in
# the amogus_doha_mainline product) and ip.
#
#   doha-adbwifi.sh        run: arm WoWLAN once wlan0 has an IPv4 address,
#                          re-arm when it changes, hold a wakelock while an
#                          adb TCP session is open
#   doha-adbwifi.sh off    disarm WoWLAN and drop the wakelock (run by init
#                          after "stop", see the .rc below)
#
# Started by init when persist.vendor.doha.adbwifi=1. Needs the kernel patch
# "wifi: ath10k: keep the system awake briefly after a WoW wake"
# (mainline/patches/0077): it holds the system up for 2 s after a pattern
# wake, long enough for this loop (1 s poll) to see the new connection.
# adbd itself must listen on 5555 (adb tcpip 5555 / service.adb.tcp.port).
#
# WoWLAN trigger, in 802.3 frame offsets (iw "offset+pattern", "-" is a
# wildcard byte). ath10k converts them to native-wifi frames itself
# (wow.c: offset >= 14 gets +18 = 802.11 3-address header 24 + LLC/SNAP 8
# - Ethernet header 14; offset < 14 goes through
# ath10k_wow_convert_8023_to_80211, which maps the ethertype at 12 to the
# SNAP type at 30):
#   disconnect      wake on deauth/disassoc, so a missed group rekey
#                   doesn't leave the phone off the network
#   36+15:b3        TCP destination port 5555 in IPv4 without options:
#                   14 (Ethernet) + 20 (IPv4) + 2 (TCP source port) = 36.
#                   Matches SYNs and data alike. IPv6 would be 56+15:b3
#                   (14 + 40 + 2), not armed: adb connect uses IPv4 here.
#   12+08:06:-x6:00:01:-x16:<ip>
#                   ARP request for our IPv4 address: ethertype 0806 at
#                   12-13, htype/ptype/hlen/plen 14-19 (wildcards), opcode
#                   0001 at 20-21, sender MAC+IP and target MAC 22-37
#                   (wildcards), target IP at 38-41. 30 bytes. Mainline
#                   ath10k has no ARP offload: without this a host whose
#                   ARP entry expired can't reach the sleeping phone.
#   12+88:8e        EAPOL (ethertype 888e): the AP's group key handshake
#                   wakes the host, which answers it (no GTK rekey offload).
#
# Wakelock: "adbwifi" in /sys/power/wake_lock while /proc/net/tcp or tcp6
# has a socket with local port 5555 (15B3) in state 01 (ESTABLISHED);
# released 60 s after the last one is gone. The sleeps count
# CLOCK_MONOTONIC (stopped in suspend); the timeout uses /proc/uptime
# (CLOCK_BOOTTIME), as doha_timeout.sh does.
IDLE=${DOHA_ADBWIFI_IDLE:-60}
LOCK=adbwifi
WL=/sys/power/wake_lock
WUL=/sys/power/wake_unlock

log() { echo "doha-adbwifi: $*" > /dev/kmsg 2> /dev/null; }
now() { read up _ < /proc/uptime; echo "${up%.*}"; }
phy() { cat /sys/class/net/wlan0/phy80211/name 2> /dev/null; }

if [ "$1" = off ]; then
	p=$(phy)
	[ -n "$p" ] && iw phy "$p" wowlan disable
	echo $LOCK > $WUL 2> /dev/null
	log "off"
	exit 0
fi

ipv4() { ip -4 addr show wlan0 2> /dev/null | sed -n 's/^ *inet \([0-9.]*\)\/.*/\1/p' | head -n 1; }

arm() { # ipv4 address
	local p ip_hex arp
	p=$(phy)
	[ -n "$p" ] || return 1
	ip_hex=$(echo "$1" | sed 's/\./ /g' | { read a b c d; printf '%02x:%02x:%02x:%02x' $a $b $c $d; })
	arp="12+08:06:-:-:-:-:-:-:00:01:-:-:-:-:-:-:-:-:-:-:-:-:-:-:-:-:$ip_hex"
	iw phy "$p" wowlan disable 2> /dev/null
	if iw phy "$p" wowlan enable disconnect patterns 36+15:b3 "$arp" 12+88:8e; then
		log "armed $p for $1"
	else
		log "arming $p for $1 failed"
		return 1
	fi
}

# 1 if an adb TCP session is open, over IPv4 or IPv6. Line format:
# "  sl: local_addr:PORT rem_addr:PORT st ..." (hex, upper case)
adb_open() {
	grep -qE '^ *[0-9]+: [0-9A-F]+:15B3 [0-9A-F]+:[0-9A-F]{4} 01 ' \
		/proc/net/tcp /proc/net/tcp6 2> /dev/null
}

# A previous instance killed while holding the lock (init restarts the
# service) would leave it held for good: start from released.
echo $LOCK > $WUL 2> /dev/null
held=0
last=$(now)
armed_ip=
next_arm=0
log "start (idle $IDLE s)"
while :; do
	ip=$(ipv4)
	# Retry a failed arm only every 10 s, so a Wi-Fi firmware that isn't
	# up yet doesn't fork iw and flood the kernel log every second.
	if [ -n "$ip" ] && [ "$ip" != "$armed_ip" ] && [ $(now) -ge $next_arm ]; then
		if arm "$ip"; then
			armed_ip=$ip
		else
			next_arm=$(( $(now) + 10 ))
		fi
	fi
	if adb_open; then
		last=$(now)
		if [ $held = 0 ]; then
			echo $LOCK > $WL && held=1 && log "session open, holding"
		fi
	elif [ $held = 1 ] && [ $(( $(now) - last )) -ge $IDLE ]; then
		echo $LOCK > $WUL && held=0 && log "no session for $IDLE s, released"
	fi
	sleep 1
done
