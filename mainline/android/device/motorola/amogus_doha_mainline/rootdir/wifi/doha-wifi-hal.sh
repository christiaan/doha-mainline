#!/vendor/bin/sh
# doha on a mainline kernel (doha_android#186): init starts the Wi-Fi HAL
# when this is done (doha-wifi.rc), i.e. only once wlan0 exists. The HAL's legacy part (goldfish's nl80211 one,
# BOARD_WLAN_DEVICE := emulator) lists the interfaces that exist when
# Wi-Fi is started and never looks again, and wlan0 only appears once the
# modem's WLAN firmware is up (~55 s after boot on the test unit; the
# framework started Wi-Fi ~20 s later). On a phone whose modem comes up
# later, the boot-time enable would fail until Wi-Fi is toggled. While
# this waits, the framework waits for the IWifi service. After 90 s
# without wlan0 (no modem, no WLAN firmware) the HAL starts anyway, and
# Wi-Fi fails to enable as it would without the wait.
i=0
while [ ! -e /sys/class/net/wlan0 ] && [ "$i" -lt 180 ]; do
	sleep 0.5
	i=$((i + 1))
done
if [ -e /sys/class/net/wlan0 ]; then
	echo "doha-wifi-hal: wlan0 present (waited $((i / 2)) s), the Wi-Fi HAL can start"
	# Soft AP next to the station (#255). goldfish's legacy HAL can't create
	# interfaces and only accepts netdevs that exist, so make the AP's now.
	# Best effort: whatever fails here, Wi-Fi as a station is unaffected
	# (no set -e, the HAL starts either way). Needs ath10k to allow a
	# second vdev (it does: STA+AP on one channel, 4 vdevs).
	if [ ! -e /sys/class/net/wlan1 ]; then
		phy=
		for w in $(/vendor/bin/iw dev wlan0 info 2>/dev/null | while read -r k v; do
			[ "$k" = wiphy ] && echo "$v"
		done); do phy="phy$w"; done
		if /vendor/bin/iw phy "${phy:-phy0}" interface add wlan1 type __ap; then
			echo "doha-wifi-hal: created wlan1 (AP) on ${phy:-phy0}"
		else
			echo "doha-wifi-hal: could not create wlan1, hotspot alongside Wi-Fi unavailable"
		fi
	fi
else
	echo "doha-wifi-hal: no wlan0 after 90 s, the Wi-Fi HAL starts anyway"
fi
# Not an exec of the HAL: SELinux lets only init start one (#231).
exit 0
