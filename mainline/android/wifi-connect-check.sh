#!/system/bin/sh
# Connect checks for the mainline product (doha_android#190), run on the
# phone as root: adb push wifi-connect-check.sh /data/local/tmp/ &&
# adb shell sh /data/local/tmp/wifi-connect-check.sh
# Needs a saved network (entered on the phone by its owner) and, for the
# test-AP part, wifi-ap/run-ap.sh running on the host. Prints counts,
# timings and link rates only: no SSID, BSSID or MAC address.
mask() { sed -E 's/([0-9a-f]{2}:){5}[0-9a-f]{2}/<mac>/g; s/"[^"]*"/<ssid>/g'; }
waitconn() { i=0; until cmd wifi status | grep -q "^Wifi is connected"; do i=$((i+1)); [ $i -gt 60 ] && { echo "not connected after 120 s"; return 1; }; sleep 2; done; echo "connected after ~$((i*2)) s"; }
linkinfo() { iw dev wlan0 link | grep -E "freq|rx bitrate|tx bitrate" | tr -s '\t ' ' '; }
svc power stayon true; input keyevent KEYCODE_WAKEUP
echo "== own network after boot"; waitconn && linkinfo
dumpsys connectivity | grep -E "NetworkAgentInfo.*WIFI" | grep -o -E "VALIDATED" | head -1
for c in 1 2 3; do
  echo "== off/on cycle $c"; cmd wifi set-wifi-enabled disabled; sleep 3; cmd wifi set-wifi-enabled enabled; waitconn && linkinfo
done
echo "== desktop test AP (open, 2437 MHz HT20)"
cmd wifi connect-network doha190test open >/dev/null 2>&1; i=0
until ip -4 addr show wlan0 | grep -q "192.168.190"; do i=$((i+1)); [ $i -gt 30 ] && break; sleep 2; done
linkinfo; ping -I wlan0 -c 5 -q 192.168.190.1 | tail -2 | head -1
id=$(cmd wifi list-networks | grep doha190test | awk '{print $1}'); [ -n "$id" ] && cmd wifi forget-network $id
echo "== back to own network"; waitconn && linkinfo
echo "== softAP"; cmd wifi set-wifi-enabled disabled; sleep 3
cmd wifi start-softap doha190s open -b 2 2>&1 | grep -c "enabled successfully"; sleep 8
iw dev | grep -E "type AP" | tr -s '\t ' ' '; cmd wifi stop-softap | tail -1
cmd wifi set-wifi-enabled enabled; waitconn
echo "== kernel log"
dmesg | grep -c "vdev-start-response reports status error"
dmesg | grep -E "ath10k" | grep -i -E "warn|fail|crash|error" | grep -v "chan info" | mask | cut -c1-140 | tail -5
dmesg | grep -c "WARNING:"
