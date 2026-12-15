#!/system/bin/sh
# Key removal / disconnect check for the mainline product (doha_android#206),
# run on the phone as root:
#   adb push wifi-key-check.sh /data/local/tmp/ && adb shell sh /data/local/tmp/wifi-key-check.sh [cycles]
# Needs the WPA2 test AP on the host (wifi-ap/run-ap.sh start wpa2.conf):
# an open network installs no keys, so it can't show the problem.
# Connects to it, then runs <cycles> (default 3) Wi-Fi off/on cycles with
# the time until the link and wlan0 are gone, reconnects (with
# connect-network if the framework doesn't rejoin the no-internet test
# network by itself within 20 s), pings the host, and counts ath10k's key
# timeouts. Prints timings only: no SSID, BSSID or MAC address.
N=${1:-3}
waitconn() { i=0; until cmd wifi status | grep -q "^Wifi is connected"; do i=$((i+1)); [ $i -gt 60 ] && { echo "not connected after 120 s"; return 1; }; sleep 2; done; echo "connected after ~$((i*2)) s"; }
waitip() { i=0; until ip -4 addr show wlan0 | grep -q "192.168.190"; do i=$((i+1)); [ $i -gt 30 ] && break; sleep 1; done; ping -I wlan0 -c 3 -q 192.168.190.1 2>/dev/null | grep transmitted; }
ms() { u=$(cut -d" " -f1 /proc/uptime); echo $(( ${u%.*} * 1000 + 10 * 1${u#*.} - 1000 )); }
svc power stayon true; input keyevent KEYCODE_WAKEUP
cmd wifi set-wifi-enabled enabled
until cmd wifi status | grep -q "^Wifi is enabled"; do sleep 1; done; sleep 10
until cmd wifi list-networks | grep -q doha206test; do cmd wifi connect-network doha206test wpa2 doha206testpass >/dev/null 2>&1; sleep 3; done
waitconn; iw dev wlan0 link | grep -E "freq|rx bitrate" | tr -s '\t ' ' '; waitip
for c in $(seq 1 $N); do
  echo "== cycle $c"; echo "doha206 cycle $c off" > /dev/kmsg
  t0=$(ms); cmd wifi set-wifi-enabled disabled
  until ! iw dev wlan0 link 2>/dev/null | grep -q "^Connected"; do sleep 0.05; done; t1=$(ms)
  until ! ip link show wlan0 2>/dev/null | grep -q "state UP"; do sleep 0.05; done; t2=$(ms)
  echo "link gone after $((t1-t0)) ms, wlan0 down after $((t2-t0)) ms"
  sleep 4; echo "doha206 cycle $c on" > /dev/kmsg
  cmd wifi set-wifi-enabled enabled; t3=$(ms)
  until cmd wifi status | grep -q "^Wifi is enabled"; do sleep 1; done
  i=0; until cmd wifi status | grep -q "^Wifi is connected"; do i=$((i+1)); [ $i -gt 20 ] && break; sleep 1; done
  if [ $i -gt 20 ]; then echo "no auto-join in 20 s, connect-network"; cmd wifi connect-network doha206test wpa2 doha206testpass >/dev/null 2>&1; fi
  waitconn && echo "connected $(( $(ms) - t3 )) ms after enable" && waitip
done
echo "== key timeouts in dmesg: $(dmesg | grep -c 'failed to install key')"
echo "== failed to remove key: $(dmesg | grep -c 'failed to remove key')"
