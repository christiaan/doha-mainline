#!/vendor/bin/sh
# doha on a mainline kernel (doha_android#186): start the Wi-Fi HAL only
# once wlan0 exists. The HAL's legacy part (goldfish's nl80211 one,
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
	echo "doha-wifi-hal: wlan0 present (waited $((i / 2)) s), starting the Wi-Fi HAL"
else
	echo "doha-wifi-hal: no wlan0 after 90 s, starting the Wi-Fi HAL anyway"
fi
exec /vendor/bin/hw/android.hardware.wifi-service
