#!/system/bin/sh
# Runs ON the phone, as root (doha_android#199): are the Bluetooth profile
# services of the mainline Android product running, is the Bluetooth audio
# provider registered and the audio policy's bluetooth module loaded, and
# does it all survive Bluetooth off/on without a crash. Unattended and
# silent: it pairs nothing, connects nothing and plays nothing. Prints
# counts, names and verdicts; MAC addresses are masked.
# Usage: sh bt-profile-check.sh [cycles]   (off/on cycles, default 2)
CYCLES=${1:-2}
fail=0
bad() { echo "FAIL: $*"; fail=1; }
mask() { sed -E 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<mac>/g'; }

# Profile services device.mk turns on (#199): the class names that
# ProfileService.dump() prints as "Profile: <name>", and the names of
# "Enabled Profile Services" (BluetoothProfile.getProfileName).
SERVICES="A2dpService AvrcpTargetService HeadsetService HidHostService BluetoothOppService PanService BatteryService"
ENABLED="A2DP AVRCP HEADSET HID_HOST OPP PAN BATTERY GATT"
FACTORY=android.hardware.bluetooth.audio.IBluetoothAudioProviderFactory/default
HAL=android.hardware.audio.service-aidl.example

# wait-for-state gives up after 4 s on hardware (STATE_TIMEOUT): retry,
# an enable that starts all the profile services may take longer.
state_on() {
	local i
	for i in 1 2 3 4; do
		cmd bluetooth_manager wait-for-state:STATE_ON > /dev/null 2>&1 && return 0
	done
	return 1
}
# The running services register one by one after STATE_ON: give them 20 s.
check_profiles() { # label
	local d i=0 missing
	while :; do
		d=$(dumpsys bluetooth_manager 2>/dev/null)
		missing=
		for s in $SERVICES; do
			echo "$d" | grep -qE "^ *Profile: $s$" || missing="$missing $s"
		done
		[ -z "$missing" ] && break
		i=$((i + 1)); [ $i -ge 20 ] && break
		sleep 1
	done
	echo "$1: running profile services: $(echo "$d" | sed -n 's/^ *Profile: //p' | sort | tr '\n' ' ')"
	[ -z "$missing" ] || bad "$1: not running:$missing"
}
pids() { echo "com.android.bluetooth $(pidof com.android.bluetooth), audioserver $(pidof audioserver), audio HAL $(pidof $HAL)"; }

echo "== properties"
getprop | grep -E '^\[(bluetooth\.(profile|hfp|device)\.|ro\.bluetooth\.|persist\.bluetooth\.a2dp)'
[ "$(getprop ro.bluetooth.a2dp_offload.supported)" = true ] && bad "ro.bluetooth.a2dp_offload.supported is true (no offload path on doha)"
# Inert without SCO managed by audio, but would offer super-wideband (#199)
[ "$(getprop bluetooth.hfp.software_datapath.enabled)" = true ] && bad "bluetooth.hfp.software_datapath.enabled is true"

echo "== device nodes (HID host uses /dev/uhid; /dev/uinput needs CONFIG_INPUT_UINPUT)"
for n in /dev/uhid /dev/uinput; do
	if [ -c $n ]; then echo "$n: $(stat -c '%a %U %G' $n)"; else echo "$n: missing"; fi
done
[ "$(stat -c '%a %U %G' /dev/uhid 2>/dev/null)" = "660 uhid uhid" ] || bad "/dev/uhid is not 0660 uhid uhid"
# BLUETOOTH_STACK gives the stack the uhid group (platform.xml, AID_UHID 3011)
grep -qE '^Groups:.*[[:space:]]3011([[:space:]]|$)' /proc/$(pidof com.android.bluetooth)/status 2>/dev/null &&
	echo "com.android.bluetooth is in group uhid" || bad "com.android.bluetooth is not in group uhid (3011)"

echo "== adapter"
state_on || bad "Bluetooth is not on (wait-for-state:STATE_ON failed)"
echo "pids at start: $(pids)"
P0_AS=$(pidof audioserver); P0_HAL=$(pidof $HAL)
[ -n "$P0_AS" ] || bad "audioserver is not running"
[ -n "$P0_HAL" ] || bad "the audio HAL ($HAL) is not running"
d=$(dumpsys bluetooth_manager 2>/dev/null | sed -n '/^ *Enabled Profile Services:/,/^ *$/p')
echo "$d"
for p in $ENABLED; do echo "$d" | grep -qE "^ *$p$" || bad "$p not in Enabled Profile Services"; done
check_profiles "at start"

echo "== Bluetooth audio provider (in the audio HAL process)"
if service list 2>/dev/null | grep -q "$FACTORY"; then echo "$FACTORY: registered"; else bad "$FACTORY not in service list"; fi
lshal 2>/dev/null | grep -i 'bluetooth.audio' | head -3

echo "== audio policy: bluetooth module"
ap=$(dumpsys media.audio_policy 2>/dev/null)
# Android 17 numbers the modules: '  3. Handle: 26; "bluetooth"'
echo "$ap" | grep -E '^ *([0-9]+\. )?Handle: [0-9]+; "' | sed 's/^ *//'
h=$(echo "$ap" | sed -nE 's/^ *([0-9]+\. )?Handle: ([0-9]+); "bluetooth".*/\2/p' | head -1)
[ -n "$h" ] && [ "$h" != 0 ] || bad "audio policy: bluetooth module missing or not loaded (handle '${h}')"
echo "$ap" | grep -q 'a2dp output' || bad "audio policy: no 'a2dp output' mix port"

for c in $(seq 1 "$CYCLES"); do
	echo "== off/on cycle $c"
	cmd bluetooth_manager disable > /dev/null 2>&1
	cmd bluetooth_manager wait-for-state:STATE_OFF > /dev/null 2>&1 ||
		cmd bluetooth_manager wait-for-state:STATE_OFF > /dev/null 2>&1 || bad "cycle $c: STATE_OFF not reached"
	cmd bluetooth_manager enable > /dev/null 2>&1
	state_on || bad "cycle $c: STATE_ON not reached"
	check_profiles "cycle $c"
done

echo "== stack log"
echo "Bluetooth audio errors (E/F lines about the audio HAL interface):"
logcat -d -b main,system '*:E' 2>/dev/null |
	grep -iE 'BTAudio|bt_audio|audio_hal_interface|client_interface|ProviderFactory|ModuleBluetooth|BluetoothAudio|a2dp' | mask | tail -15
echo "== stability"
echo "pids at end: $(pids)"
[ "$(pidof audioserver)" = "$P0_AS" ] || bad "audioserver restarted"
[ "$(pidof $HAL)" = "$P0_HAL" ] || bad "the audio HAL restarted"
# com.android.bluetooth gets a new pid at every disable (Android 17 by
# design), so a stack restart shows only through the crash buffer.
n=$(logcat -d -b crash 2>/dev/null | grep -cE 'Process: com.android.bluetooth|>>> .*(bluetooth|audioserver|audio.service)')
echo "crashes of the Bluetooth stack, audioserver or the audio HAL in the crash buffer: $n"
[ "$n" = 0 ] || bad "$n crash(es) in the crash buffer"

[ $fail = 0 ] && echo "verdict: PASS" || echo "verdict: FAIL"
