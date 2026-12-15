#!/bin/bash
# Unattended test boot of the mainline Android product on the test unit
# (M1 #170, docs/mainline/ANDROID-USERSPACE.md section 13).
#
# Usage: mainline/android/test-boot.sh run <imagedir> <runname> [super]
#        mainline/android/test-boot.sh watch <runname> [minutes]
#        mainline/android/test-boot.sh input <runname>
#        mainline/android/test-boot.sh gpu <runname>
#        mainline/android/test-boot.sh bt <runname>
#        mainline/android/test-boot.sh modem <runname>
#        mainline/android/test-boot.sh wifi <runname> [cycles]
#        mainline/android/test-boot.sh audio <runname>
#        mainline/android/test-boot.sh audioinit <runname>
#        mainline/android/test-boot.sh restart <imagedir>
#        mainline/android/test-boot.sh back
#
# run:  from LineageOS (adb) or fastboot: erase userdata, with "super"
#       flash super_system.img/super_vendor.img to system_b/vendor_b,
#       then `fastboot boot` <imagedir>/boot.img (its command line must
#       carry androidboot.slot_suffix=_b; the active slot stays A, so a
#       plain reset lands in LineageOS. Since #176 the kernel honours
#       reboot modes: a reboot with reason "bootloader" ends in fastboot
#       (ramoops cleared) and "recovery" in LineageOS recovery; init's own
#       fatal reboots are kept plain by the product's command line).
#       Waits for adb: if the mainline product
#       answers, saves uname/getprop/dmesg/logcat to
#       ~/doha/mainline/logs/<runname>/ and leaves it running (the
#       bring-up timer reboots it later); otherwise it collects pstore
#       from whatever came up (LineageOS) into the same folder.
# watch: on the running mainline product (after run), try `adb root`,
#       sample the pids of system_server, zygote64 and surfaceflinger
#       every 30 s for <minutes> (default 6) into pids.txt, then save
#       getprop, ps, dmesg, logcat (all buffers) and the crash buffer to
#       ~/doha/mainline/logs/<runname>/ (M2 #172: "system_server keeps its
#       pid for 5+ minutes").
# input: on the running mainline product (M4 #176), save the input state
#       to ~/doha/mainline/logs/<runname>/input.txt: /proc/bus/input/devices,
#       `getevent -p`, the touch/pwrkey kernel lines, `dumpsys input`
#       devices; then blank and unblank the panel twice (KEYCODE_SLEEP /
#       KEYCODE_WAKEUP, i.e. panel unprepare/prepare, touch stop/start)
#       and save the kernel lines again. Proves the firmware loads and the
#       controller restarts; only a finger proves events (owner check in
#       docs/mainline/ANDROID-USERSPACE.md section 15).
# gpu:  on the running mainline product (M5 #180), save the GPU state to
#       ~/doha/mainline/logs/<runname>/gpu.txt: SurfaceFlinger's GLES
#       line, the EGL/Vulkan properties, the GPU firmware in /vendor, the
#       GPU devfreq state, then some UI work (Settings, a few swipes, the
#       notification shade) and HWUI's pipeline and frame stats for
#       Settings and SystemUI, turnip's `cmd gpu vkjson` summary, and the
#       kernel's GPU lines (faults, hangs, recoveries show there) and
#       Mesa's log lines.
# bt:   on the running mainline product (M7a #182), save the Bluetooth
#       state to ~/doha/mainline/logs/<runname>/bt.txt: doha_btaddr's and
#       the HAL's log lines, kernel Bluetooth lines, crashes of
#       com.android.bluetooth; then, with an HCI snoop log on, turn
#       Bluetooth off and on (cmd bluetooth_manager), check the adapter
#       address against ro.boot.btmacaddr (prints only whether it matches),
#       open Settings' "pair new device" page for 40 s (it runs discovery)
#       and count the devices in the snoop log (btsnoop-count.py: counts
#       only; the log is deleted, it holds other people's addresses), then
#       another off/on cycle.
# modem: on the running mainline product (M7b #184), save the modem state
#       to ~/doha/mainline/logs/<runname>/modem.txt: the services
#       (tqftpserv, doha-rmtfs-prep, rmtfs) and rmtfs' arguments, the
#       kernel's read-only flag of each EFS partition, the remoteprocs,
#       what rmtfs and tqftpserv served (logcat: opens and allocations in
#       full, I/O lines counted), the QRTR services (qrtr-lookup), wlan0
#       and ath10k's kernel lines, the network interfaces with an
#       address (no mobile data, CLAUDE.md), and whether the EFS
#       partitions' contents changed over a minute (hashes compared on
#       the phone, not printed: they're the phone's IMEI and calibration).
#       Run it right after `run`: logcat's 256 KiB main buffer drops the
#       boot's rmtfs and tqftpserv lines after 2-3 minutes (`run` saves
#       the whole logcat at adb time, logcat.txt, as a fallback).
# wifi: on the running mainline product (M7c #186), run wifi-check.sh on
#       the phone and save its output to ~/doha/mainline/logs/<runname>/wifi.txt:
#       the Wi-Fi services, features, regulatory domain, then (off first if
#       LineageOS's default turned Wi-Fi on at boot) `cmd wifi
#       set-wifi-enabled enabled` with its timing, selected `dumpsys wifi`
#       lines, MAC verdicts (factory/current vs the phone's addresses,
#       compared on the phone), a scan through the framework reduced to
#       counts per band, a check that no scanned BSSID or SSID shows up in
#       logcat or dmesg, <cycles> (default 2) off/on cycles with a scan
#       each, and crash/restart counts. Never prints an SSID, a BSSID or
#       the phone's MAC; configures no network.
# audio: on the running mainline product (M8a #189), run audio-check.sh
#       on the phone (output in ~/doha/mainline/logs/<runname>/audio.txt):
#       sound card and mixer state, a quiet tone through the framework
#       (doha_audiotest, AAudio) with AudioFlinger's threads, the PCM's
#       hw_params, DAPM and the speaker amp's registers while it plays,
#       the amp's IMON/VMON loopback of that tone (tinycap on
#       MultiMedia1), a framework recording with the loopback on the
#       capture route and one from the built-in mic route, and
#       audioserver/HAL restarts. Pulls the WAV files and analyses them
#       with audio-level.py (audio-levels.txt). Sets the music volume to
#       its maximum; the speaker gain stays capped by doha-audio-init.
# audioinit: on the running mainline product (#194), run
#       audio-init-check.sh on the phone (output in
#       ~/doha/mainline/logs/<runname>/audio-init.txt): doha-audio-init's
#       order (gain cap set and verified before the speaker route), a
#       forced cap-write failure leaving the route off, and the mixer
#       set again after an ADSP stop/start. Opens no PCM, plays nothing.
# back: reboot to fastboot, erase userdata (LineageOS can't use the
#       mainline product's /data) and boot LineageOS on slot A. Then
#       follow CLAUDE.md's mobile-data steps after a wipe.
#
# Only for the test unit <test-unit>: erasing userdata needs no
# confirmation there (CLAUDE.md). /metadata can't be erased from fastboot
# on this bootloader and is left as it is.
set -u
S=<test-unit>
HERE=$(cd "$(dirname "$0")" && pwd)
LOGS=${LOGS:-$HOME/doha/mainline/logs}

die() { echo "test-boot.sh: $*" >&2; exit 1; }
state() { adb devices | awk -v s=$S '$1==s{print $2}'; }
is_mainline() { [ "$(adb -s $S shell getprop ro.product.device 2>/dev/null | tr -d '\r')" = amogus_doha_mainline ]; }

to_fastboot() {
	# Since #176 (m4-176a and later) the mainline kernel has qcom-pon built
	# in and "reboot bootloader" from it reaches fastboot. Older images
	# have no reboot modes and end in LineageOS, which doesn't finish
	# booting on the mainline product's /data and may still report its
	# vendor value ("doha") for ro.product.device, but its adbd answers:
	# then any device that isn't the mainline product will do for a
	# second "reboot bootloader".
	if is_mainline; then
		adb -s $S reboot bootloader
		timeout 300 bash -c "until fastboot devices | grep -q $S || { d=\$(adb -s $S shell getprop ro.product.device 2>/dev/null | tr -d '\r'); [ -n \"\$d\" ] && [ \"\$d\" != amogus_doha_mainline ]; }; do sleep 2; done" ||
			die "neither fastboot nor LineageOS came up after leaving the mainline product"
	fi
	fastboot devices | grep -q $S || { [ -n "$(state)" ] && adb -s $S reboot bootloader; }
	timeout 90 bash -c "until fastboot devices | grep -q $S; do sleep 1; done" ||
		die "phone not in fastboot"
	[ "$(fastboot -s $S getvar current-slot 2>&1 | awk '/current-slot/{print $2}')" = a ] ||
		die "active slot is not A: LineageOS must stay the active slot"
}

# The whole logcat, minus lines that name other people's Wi-Fi networks,
# and with every MAC address masked (BSSIDs, Bluetooth neighbours).
# Since M7c (#186) Wi-Fi scans at boot (LineageOS turns it on by default),
# and the platform's PasspointManager logs "ANQP entry not found for:
# <BSSID>:<...>" for neighbours' access points at debug level (the only
# such lines wifi-check.sh's privacy check found in m7c-186b).
save_logcat() { # file
	adb -s $S logcat -d -b all 2>&1 | grep -v 'PasspointManager: ANQP' |
		sed -E 's/([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}/<mac>/g' > "$1"
}

wait_adb() { # seconds
	timeout "$1" bash -c "until adb devices | grep -q \"^$S\"[[:space:]]device; do sleep 2; done"
}

do_run() {
	local dir=$1 run=$2 super=${3:-}
	local L=$LOGS/$run
	[ -f "$dir/boot.img" ] || die "no boot.img in $dir"
	head -c 2048 "$dir/boot.img" | grep -aq 'androidboot.slot_suffix=_b' ||
		die "$dir/boot.img has no androidboot.slot_suffix=_b in its command line"
	mkdir -p "$L"
	to_fastboot
	fastboot -s $S erase userdata > "$L/fastboot.txt" 2>&1 || die "erase userdata failed"
	if [ "$super" = super ]; then
		fastboot -s $S flash system_b "$dir/super_system.img" >> "$L/fastboot.txt" 2>&1 &&
		fastboot -s $S flash vendor_b "$dir/super_vendor.img" >> "$L/fastboot.txt" 2>&1 ||
			die "flash failed ($L/fastboot.txt)"
	fi
	fastboot -s $S boot "$dir/boot.img" >> "$L/fastboot.txt" 2>&1 || die "fastboot boot failed"
	local t0; t0=$(date +%s)
	# The bootloader can stay listed by `fastboot devices` for a moment
	# after `fastboot boot` returns; without this wait the check below
	# took that for "the boot ended in fastboot" (run m5-180a-run1, #180).
	timeout 60 bash -c "while fastboot devices | grep -q $S; do sleep 1; done"
	# adb "device" (mainline or LineageOS), adb "recovery" (a reboot with
	# reason recovery) or fastboot (reason bootloader).
	timeout 900 bash -c "until adb devices | grep -Eq \"^$S[[:space:]]+(device|recovery)\" || fastboot devices | grep -q $S; do sleep 2; done" ||
		die "no adb or fastboot after 900 s"
	if fastboot devices | grep -q $S; then
		die "the boot ended in fastboot (a reboot with reason bootloader?); ramoops is cleared there, no log"
	fi
	if [ "$(state)" = recovery ]; then
		echo "the boot ended in LineageOS recovery (a reboot with reason recovery?); rebooting to LineageOS for pstore"
		adb -s $S reboot
		sleep 10
		wait_adb 300 || die "LineageOS didn't come up from recovery"
	fi
	sleep 5
	local dev; dev=$(adb -s $S shell getprop ro.product.device | tr -d '\r')
	echo "adb after $(( $(date +%s) - t0 )) s: $dev"
	if [ "$dev" = amogus_doha_mainline ]; then
		adb -s $S shell 'uname -a; cat /proc/uptime' > "$L/uname.txt"
		adb -s $S shell getprop > "$L/getprop.txt"
		adb -s $S shell dmesg > "$L/dmesg.txt" 2>&1
		save_logcat "$L/logcat.txt"
		echo "mainline Android is up; logs in $L"
		return 0
	fi
	# Back in LineageOS: the 4.14 shell can read pstore without root
	for f in console-ramoops-0 pmsg-ramoops-0 dmesg-ramoops-0; do
		adb -s $S shell cat /sys/fs/pstore/$f > "$L/$f.txt" 2>/dev/null || rm -f "$L/$f.txt"
	done
	echo "mainline boot ended; pstore in $L: $(cd "$L" && ls ./*ramoops* 2>/dev/null | tr '\n' ' ')"
	grep -a 'Restarting system\|Reboot start' "$L/console-ramoops-0.txt" 2>/dev/null | tail -2
}

do_watch() {
	local run=$1 min=${2:-6}
	local L=$LOGS/$run
	case $min in ''|*[!0-9]*) die "minutes must be a number: $min" ;; esac
	mkdir -p "$L"
	is_mainline || die "the mainline product isn't running"
	adb -s $S root > /dev/null 2>&1 && sleep 3 && wait_adb 60
	[ "$(adb -s $S shell id -u | tr -d '\r')" = 0 ] ||
		echo "warning: adb root refused, dmesg and some logcat buffers will be incomplete"
	# CLAUDE.md, after every wipe: no mobile data for provisioning.
	adb -s $S shell 'settings put global device_provisioning_mobile_data 0; svc data disable' > /dev/null 2>&1
	local i n=$(( min * 2 ))
	for i in $(seq 0 "$n"); do
		echo "$(date +%T) up=$(adb -s $S shell "cut -d' ' -f1 /proc/uptime" | tr -d '\r')" \
			"system_server=$(adb -s $S shell pidof system_server | tr -d '\r')" \
			"zygote64=$(adb -s $S shell pidof zygote64 | tr -d '\r')" \
			"surfaceflinger=$(adb -s $S shell pidof surfaceflinger | tr -d '\r')" \
			"boot_completed=$(adb -s $S shell getprop sys.boot_completed | tr -d '\r')" | tee -a "$L/pids.txt"
		[ "$i" -lt "$n" ] && sleep 30
	done
	is_mainline || die "the mainline product is gone (rebooted?); pids in $L/pids.txt, no logs saved"
	adb -s $S shell getprop > "$L/getprop.txt"
	adb -s $S shell ps -A -o PID,PPID,USER,STIME,NAME > "$L/ps.txt"
	adb -s $S shell dmesg > "$L/dmesg.txt" 2>&1
	save_logcat "$L/logcat.txt"
	adb -s $S logcat -d -b crash > "$L/logcat-crash.txt" 2>&1
	echo "logs in $L"
}

do_input() {
	local run=$1
	local L=$LOGS/$run O
	O=$L/input.txt
	mkdir -p "$L"
	is_mainline || die "the mainline product isn't running"
	adb -s $S root > /dev/null 2>&1 && sleep 3
	wait_adb 60 || die "adb didn't come back after adb root"
	# Without root dmesg is restricted and the kernel-line sections would
	# be empty, which reads like "no touch errors".
	[ "$(adb -s $S shell id -u | tr -d '\r')" = 0 ] || die "adb root refused; no reliable kernel log"
	local tl='ft8719|hx83112a|focaltech|himax|pm8941|gpio-keys|doha-variant'
	# One line of counters: SPI controller and touch INT interrupts,
	# summed over all CPUs (a firmware download is hundreds of SPI
	# interrupts; the controller pulses INT when its firmware starts; the
	# touch IRQ is named after its SPI device, spiN.0), the LCDB bias
	# regulators (off while the panel is off, #154) and Android's display
	# state.
	irqsum() { # /proc/interrupts on stdin, regex for the IRQ name
		tr -d '\r' | awk -v re="$1" '$NF ~ re { for (i = 2; i <= NF && $i ~ /^[0-9]+$/; i++) s += $i } END { print s + 0 }'
	}
	snap() {
		local irqs; irqs=$(adb -s $S shell cat /proc/interrupts)
		echo "spi_irq=$(irqsum '^4a88000[.]spi$' <<< "$irqs") touch_int=$(irqsum '^spi[0-9]+[.]0$' <<< "$irqs") $(adb -s $S shell "$rest" | tr -d '\r')"
	}
	local rest='echo "up=$(cut -d" " -f1 /proc/uptime) lcdb=$(for r in /sys/class/regulator/*; do case $(cat $r/name) in lcdb*) echo -n "$(cat $r/name):$(cat $r/state) ";; esac; done)$(dumpsys display 2>/dev/null | grep -m1 -o "mScreenState=[A-Z_]*") $(dumpsys power 2>/dev/null | grep -m1 -o "mWakefulness=[A-Za-z]*")"'
	{
		echo "== uptime $(adb -s $S shell cat /proc/uptime | tr -d '\r')"
		echo "== /proc/bus/input/devices"; adb -s $S shell cat /proc/bus/input/devices
		echo "== getevent -p"; adb -s $S shell getevent -p
		echo "== touch firmware in /vendor"; adb -s $S shell ls -l /vendor/firmware/qcom/sm6125/motorola/doha/
		echo "== kernel lines (input, touch; any touch error shows here)"; adb -s $S shell dmesg | grep -Ei "$tl" | grep -v 'avc:'
		echo "== dumpsys input (devices)"; adb -s $S shell dumpsys input | sed -n '/Input Reader State/,/Configuration:/p' | grep -E 'Device [0-9]+:|Sources|KeyLayoutFile|ConfigurationFile|DeviceType|AssociatedDisplay'
		echo "== blank/unblank: KEYCODE_SLEEP, 10 s (Dozing first, then Asleep: panel off), KEYCODE_WAKEUP"
		echo "before:    $(snap)"
		for i in 1 2; do
			adb -s $S shell input keyevent KEYCODE_SLEEP; sleep 10
			echo "asleep $i:  $(snap)"
			adb -s $S shell input keyevent KEYCODE_WAKEUP; sleep 5
			echo "awake $i:   $(snap)"
		done
		echo "== kernel lines after the cycles"; adb -s $S shell dmesg | grep -Ei "$tl" | grep -v 'avc:' | tail -20
		echo "== interrupts"; adb -s $S shell cat /proc/interrupts | grep -Ei 'spi|pwrkey|resin|volume'
	} > "$O" 2>&1
	echo "input state in $O"
}

do_gpu() {
	local run=$1
	local L=$LOGS/$run O
	O=$L/gpu.txt
	mkdir -p "$L"
	is_mainline || die "the mainline product isn't running"
	adb -s $S root > /dev/null 2>&1 && sleep 3
	wait_adb 60 || die "adb didn't come back after adb root"
	[ "$(adb -s $S shell id -u | tr -d '\r')" = 0 ] || die "adb root refused; no reliable kernel log"
	# Kernel lines of the GPU (adreno, msm_gpu, a6xx), and any fault,
	# hang or recovery of it: msm logs those at error level.
	local kl='adreno|a6xx|msm_gpu|[^a-z]gpu|zap|sqe|hangcheck|recover|[^a-z]fault|smmu|iommu'
	local dev='/sys/class/devfreq/5900000.gpu'
	{
		echo "== uptime $(adb -s $S shell cat /proc/uptime | tr -d '\r') boot_completed=$(adb -s $S shell getprop sys.boot_completed | tr -d '\r')"
		echo "== properties"; adb -s $S shell getprop | grep -E 'ro.hardware.(egl|vulkan|gralloc)|persist.graphics.egl|renderengine|hwui.(renderer|use_vulkan)|ro.gfx'
		echo "== SurfaceFlinger"; adb -s $S shell dumpsys SurfaceFlinger | grep -E -A1 '^GLES:|RenderEngine|Skia' | head -8
		echo "== GPU firmware in /vendor"; adb -s $S shell ls -l /vendor/firmware/qcom/a630_sqe.fw /vendor/firmware/qcom/sm6125/motorola/doha/
		echo "== processes with the render node open"; adb -s $S shell 'for p in /proc/[0-9]*; do ls -l $p/fd 2>/dev/null | grep -q renderD128 && echo "$(cat $p/comm)"; done | sort | uniq -c'
		echo "== GPU devfreq before"; adb -s $S shell "cat $dev/cur_freq $dev/available_frequencies $dev/governor 2>&1"
		echo "== UI work: Settings, 6 swipes, notification shade"
		adb -s $S shell am start -W -a android.settings.SETTINGS | grep -E 'Status|TotalTime'
		for i in 1 2 3; do
			adb -s $S shell input swipe 540 1800 540 500 300; sleep 1
			adb -s $S shell input swipe 540 500 540 1800 300; sleep 1
		done
		adb -s $S shell cmd statusbar expand-notifications; sleep 2
		adb -s $S shell cmd statusbar collapse; sleep 2
		echo "== GPU devfreq after"; adb -s $S shell "cat $dev/cur_freq; cat $dev/trans_stat 2>&1 | tail -12"
		for p in com.android.settings com.android.systemui; do
			echo "== gfxinfo $p"
			adb -s $S shell dumpsys gfxinfo $p | grep -E 'Pipeline|Total frames|Janky|percentile|GPU' | head -12
		done
		echo "== turnip: cmd gpu vkjson (summary)"
		adb -s $S shell cmd gpu vkjson 2>&1 | tr ',' '\n' | grep -E '"(apiVersion|driverVersion|deviceName|driverName|driverInfo)"' | head -8
		echo "== kernel GPU lines (all since boot)"; adb -s $S shell dmesg | grep -Ei "$kl" | grep -v 'avc:' | tail -60
		echo "== logcat: Mesa, EGL, RenderEngine, gralloc"; adb -s $S logcat -d -b all | grep -Ei 'mesa|freedreno|libEGL|EGL_|RenderEngine|gralloc|swiftshader' | grep -v 'avc:' | tail -60
	} > "$O" 2>&1
	echo "GPU state in $O"
}

do_bt() {
	local run=$1
	local L=$LOGS/$run O snoop
	O=$L/bt.txt
	mkdir -p "$L"
	is_mainline || die "the mainline product isn't running"
	adb -s $S root > /dev/null 2>&1 && sleep 3
	wait_adb 60 || die "adb didn't come back after adb root"
	[ "$(adb -s $S shell id -u | tr -d '\r')" = 0 ] || die "adb root refused"
	local A="adb -s $S shell"
	# The phone's own address: compared on the phone, never printed whole
	# Android masks the address in dumpsys (XX:XX:XX:XX:ab:cd); the stack
	# stores the controller's address in settings (bluetooth_address) once
	# it is on. Compared on the phone; only the verdict is printed.
	local addr_check='a=$(getprop ro.boot.btmacaddr | tr a-f A-F); b=$(settings get secure bluetooth_address | tr a-f A-F); c=$(dumpsys bluetooth_manager | sed -n "s/^ *Address: *//p" | head -1 | tr a-f A-F); echo "adapter address (settings) matches ro.boot.btmacaddr: $([ -n "$a" ] && [ "$a" = "$b" ] && echo yes || echo NO); dumpsys address ends like it: $([ -n "$a" ] && [ "${c#XX:XX:XX:XX:}" = "${a#??:??:??:??:}" ] && echo yes || echo NO)"'
	local state='dumpsys bluetooth_manager 2>/dev/null | grep -m3 -E "^ *(State|Address|Name):" | sed -E "s/(Address: *)[0-9A-Fa-fX:]+/\\1(masked)/"'
	cycle() { # on|off
		local want; [ "$1" = on ] && want=STATE_ON || want=STATE_OFF
		local t0; t0=$(date +%s%N)
		$A cmd bluetooth_manager "$([ "$1" = on ] && echo enable || echo disable)"
		if $A cmd bluetooth_manager wait-for-state:$want; then
			echo "-> $want after $(( ($(date +%s%N) - t0) / 1000000 )) ms"
		else
			echo "-> $want NOT reached (wait-for-state failed after $(( ($(date +%s%N) - t0) / 1000000 )) ms)"
		fi
	}
	# The snoop log holds other people's addresses: whatever happens, turn
	# it off and delete it (and give the screen back its timeout)
	snoop_off() {
		$A 'setprop persist.bluetooth.btsnooplogmode disabled; rm -f /data/misc/bluetooth/logs/btsnoop_hci.log /data/misc/bluetooth/logs/btsnoop_hci.log.last; svc power stayon false' > /dev/null 2>&1
	}
	trap snoop_off EXIT INT TERM
	{
		echo "== uptime $($A cat /proc/uptime | tr -d '\r') boot_completed=$($A getprop sys.boot_completed | tr -d '\r')"
		echo "== services"; $A getprop | grep -E 'init.svc.(doha_btaddr|vendor.bluetooth-default)|bluetooth'
		echo "== ro.boot.btmacaddr present: $($A 'getprop ro.boot.btmacaddr | grep -cE "^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$"')"
		echo "== /dev/rfkill, rfkill state, hci"; $A 'ls -l /dev/rfkill; for r in /sys/class/rfkill/rfkill*; do echo "$r $(cat $r/type $r/name $r/soft $r/hard)"; done; ls /sys/class/bluetooth'
		echo "== logcat: doha_btaddr, the HAL"; $A logcat -d -b all | grep -E 'doha_btaddr|bluetooth.service.default|BluetoothHci' | grep -v 'avc:' | tail -40
		echo "== kernel Bluetooth lines"; $A dmesg | grep -Ei 'bluetooth|hci0|qca|rfkill' | grep -v 'avc:' | tail -40
		echo "== com.android.bluetooth: pid $($A pidof com.android.bluetooth | tr -d '\r'), crashes in the crash buffer: $($A logcat -d -b crash | grep -c 'Process: com.android.bluetooth')"
		echo "== state before"; $A "$state"
		echo "== HCI snoop log on, Bluetooth off"
		$A setprop persist.bluetooth.btsnooplogmode full
		cycle off
		$A rm -f /data/misc/bluetooth/logs/btsnoop_hci.log
		echo "== Bluetooth on"; cycle on
		$A "$state"; $A "$addr_check"
		echo "== discovery: Settings, pair new device, 40 s"
		$A 'svc power stayon true; input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard' > /dev/null 2>&1
		$A am start -W -a android.settings.BLUETOOTH_PAIRING_SETTINGS | grep -E 'Status|Activity'
		sleep 40
		$A input keyevent KEYCODE_HOME
		snoop=$(mktemp)
		adb -s $S pull /data/misc/bluetooth/logs/btsnoop_hci.log "$snoop" > /dev/null 2>&1 &&
			python3 -I "$HERE/btsnoop-count.py" "$snoop"
		rm -f "$snoop"
		echo "== off/on cycle (snoop log off)"; cycle off; snoop_off; cycle on; $A "$state"; $A "$addr_check"
		echo "== com.android.bluetooth: pid $($A pidof com.android.bluetooth | tr -d '\r'), crashes in the crash buffer: $($A logcat -d -b crash | grep -c 'Process: com.android.bluetooth')"
		echo "== kernel lines since the first enable"; $A dmesg | grep -Ei 'bluetooth|hci0|qca' | grep -v 'avc:' | tail -25
		echo "== logcat: the HAL and the stack's errors"; $A logcat -d -b all | grep -E 'bluetooth.service.default|BluetoothHci|bt_stack|bluetooth.*(FATAL|Abort|abort)' | grep -viE '([0-9A-F]{2}:){5}[0-9A-F]{2}' | grep -v 'avc:' | tail -40
	} > "$O" 2>&1
	snoop_off
	trap - EXIT INT TERM
	echo "Bluetooth state in $O"
}

do_modem() {
	local run=$1
	local L=$LOGS/$run O
	O=$L/modem.txt
	mkdir -p "$L"
	is_mainline || die "the mainline product isn't running"
	adb -s $S root > /dev/null 2>&1 && sleep 3
	wait_adb 60 || die "adb didn't come back after adb root"
	[ "$(adb -s $S shell id -u | tr -d '\r')" = 0 ] || die "adb root refused"
	local A="adb -s $S shell"
	local efs='/dev/block/by-name/modemst1 /dev/block/by-name/modemst2 /dev/block/by-name/fsc /dev/block/by-name/fsg_a /dev/block/by-name/fsg_b'
	# CLAUDE.md: no mobile data. There is no RIL yet, but say so anyway.
	$A 'settings put global device_provisioning_mobile_data 0; svc data disable' > /dev/null 2>&1
	# The EFS hashes stay on the phone only for the test minute
	trap "$A rm -f /data/local/tmp/efs-before.sha > /dev/null 2>&1" EXIT INT TERM
	{
		echo "== uptime $($A cat /proc/uptime | tr -d '\r') boot_completed=$($A getprop sys.boot_completed | tr -d '\r')"
		echo "== services and properties"
		$A getprop | grep -E 'init.svc.vendor.(tqftpserv|rmtfs|doha_rmtfs_prep)|vendor.doha.efs_ro|init.svc_debug_pid.vendor.(tqftpserv|rmtfs)'
		echo "== rmtfs command line: $($A 'tr "\0" " " < /proc/$(pidof rmtfs)/cmdline')"
		echo "== EFS partitions: kernel read-only flag"
		$A "for p in $efs; do echo \"\$p ro=\$(blockdev --getro \$p)\"; done"
		$A "sha256sum $efs > /data/local/tmp/efs-before.sha"
		echo "== remoteprocs"
		$A 'for r in /sys/class/remoteproc/remoteproc*; do echo "$r: $(cat $r/name) $(cat $r/state) $(cat $r/firmware)"; done'
		echo "== logcat: doha-rmtfs-prep"; $A logcat -d -b all -s doha-rmtfs-prep | grep -v '^-' |
			grep . || echo "(not in logcat any more: it has wrapped, see the run's logcat.txt)"
		echo "== logcat: rmtfs (I/O lines counted below)"
		$A logcat -d -b all -s rmtfs | grep -v '^-' | grep -v 'avc:' | grep -vE '\[RMTFS\] +(read|write) |iovec|packet; from|del_client' | head -40
		echo "rmtfs I/O lines: $($A logcat -d -b all -s rmtfs | grep -cE '\[RMTFS\] +(read|write) ') (read $($A logcat -d -b all -s rmtfs | grep -cE '\[RMTFS\] +read ') write $($A logcat -d -b all -s rmtfs | grep -cE '\[RMTFS\] +write ')), iovec requests $($A logcat -d -b all -s rmtfs | grep -c 'iovec')"
		echo "== logcat: tqftpserv (served files, then the rest counted)"
		$A logcat -d -b all -s tqftpserv | grep -v '^-' | grep -E 'opened for reading' | sed -E 's/.*tqftpserv: //; s/ from [0-9]+:[0-9]+//' | sort | uniq -c
		echo "files the modem didn't get:"
		$A logcat -d -b all -s tqftpserv | grep -E 'unable to open' | sed -E 's/.*unable to open //; s/ \([0-9]+\), reject//' | sort | uniq -c
		echo "== QRTR services (qrtr-lookup)"
		$A qrtr-lookup > "$L/qrtr-lookup.txt" 2>&1
		echo "services on node 0 (modem): $(awk '$1 ~ /^[0-9]+$/ && $4 == 0' "$L/qrtr-lookup.txt" | wc -l), all: $(grep -cE '^ *[0-9]+ ' "$L/qrtr-lookup.txt")"
		grep -E 'WLAN|NAS|DMS|UIM|IPA|Remote|File|EFS|Test' "$L/qrtr-lookup.txt" | head -20
		# logcat's kernel buffer: the ring buffer loses the boot to avc lines
		echo "== kernel: remoteproc, modem, QRTR, rmtfs"
		$A logcat -d -b kernel | grep -Ei 'remoteproc|q6v5|mpss|qrtr|qcom_pd|pdr' | grep -v 'avc:' | tail -30
		echo "== wlan0 and ath10k"
		$A 'ls -d /sys/class/net/wlan0 && cat /sys/class/net/wlan0/operstate; readlink /sys/class/net/wlan0/device'
		$A logcat -d -b kernel | grep -Ei 'ath10k|wlan0|cfg80211|wlfw' | grep -v 'avc:' | tail -25
		echo "== interfaces with an address (no rmnet/mobile data expected)"
		$A ip -o addr | awk '{print $2, $3, $4}' | grep -v '^lo '
		$A dumpsys connectivity | grep -c 'MOBILE.*CONNECTED' | sed 's/^/mobile networks connected: /'
		echo "== 60 s later"
		sleep 60
		$A 'for r in /sys/class/remoteproc/remoteproc*; do echo "$r: $(cat $r/name) $(cat $r/state)"; done'
		echo "modem or WLAN firmware crashes in the kernel log: $($A logcat -d -b kernel | grep -v 'avc:' | grep -ciE 'remoteproc.*(crash|recover)|q6v5.*(fatal|watchdog)|fatal error received|ath10k.*crash|PDM:')"
		echo "rmtfs pid $($A pidof rmtfs | tr -d '\r'), tqftpserv pid $($A pidof tqftpserv | tr -d '\r')"
		echo "EFS contents unchanged over the minute: $($A "sha256sum -c /data/local/tmp/efs-before.sha > /dev/null 2>&1 && echo yes || echo NO; rm -f /data/local/tmp/efs-before.sha")"
	} > "$O" 2>&1
	$A rm -f /data/local/tmp/efs-before.sha > /dev/null 2>&1
	trap - EXIT INT TERM
	echo "modem state in $O"
}

do_wifi() {
	local run=$1 cycles=${2:-2}
	local L=$LOGS/$run O
	O=$L/wifi.txt
	case $cycles in ''|*[!0-9]*) die "cycles must be a number: $cycles" ;; esac
	mkdir -p "$L"
	is_mainline || die "the mainline product isn't running"
	adb -s $S root > /dev/null 2>&1 && sleep 3
	wait_adb 60 || die "adb didn't come back after adb root"
	[ "$(adb -s $S shell id -u | tr -d '\r')" = 0 ] || die "adb root refused"
	# CLAUDE.md: no mobile data (there is no RIL yet; say so anyway)
	adb -s $S shell 'settings put global device_provisioning_mobile_data 0; svc data disable' > /dev/null 2>&1
	adb -s $S push "$HERE/wifi-check.sh" /data/local/tmp/wifi-check.sh > /dev/null || die "push failed"
	adb -s $S shell sh /data/local/tmp/wifi-check.sh "$cycles" > "$O" 2>&1
	adb -s $S shell rm -rf /data/local/tmp/wifi-check.sh /data/local/tmp/doha-wifi > /dev/null 2>&1
	echo "Wi-Fi state in $O"
}

do_audio() {
	local run=$1
	local L=$LOGS/$run f
	mkdir -p "$L"
	is_mainline || die "the mainline product isn't running"
	adb -s $S root > /dev/null 2>&1 && sleep 3
	wait_adb 60 || die "adb didn't come back after adb root"
	[ "$(adb -s $S shell id -u | tr -d '\r')" = 0 ] || die "adb root refused"
	adb -s $S push "$HERE/audio-check.sh" /data/local/tmp/audio-check.sh > /dev/null || die "push failed"
	adb -s $S shell sh /data/local/tmp/audio-check.sh > "$L/audio.txt" 2>&1
	rm -rf "$L/audio"; mkdir -p "$L/audio"
	adb -s $S pull /data/local/tmp/doha-audio/. "$L/audio" > /dev/null || die "pull failed"
	adb -s $S shell rm -rf /data/local/tmp/audio-check.sh /data/local/tmp/doha-audio > /dev/null 2>&1
	: > "$L/audio-levels.txt"
	for f in "$L"/audio/*.wav; do
		python3 -I "$HERE/audio-level.py" "$f" >> "$L/audio-levels.txt"
	done
	echo "audio state in $L/audio.txt, levels in $L/audio-levels.txt"
}

do_audioinit() {
	local run=$1
	local L=$LOGS/$run
	mkdir -p "$L"
	is_mainline || die "the mainline product isn't running"
	adb -s $S root > /dev/null 2>&1 && sleep 3
	wait_adb 60 || die "adb didn't come back after adb root"
	[ "$(adb -s $S shell id -u | tr -d '\r')" = 0 ] || die "adb root refused"
	adb -s $S push "$HERE/audio-init-check.sh" /data/local/tmp/audio-init-check.sh > /dev/null || die "push failed"
	adb -s $S shell sh /data/local/tmp/audio-init-check.sh > "$L/audio-init.txt" 2>&1
	adb -s $S shell rm -f /data/local/tmp/audio-init-check.sh > /dev/null 2>&1
	echo "audio init checks in $L/audio-init.txt: $(tail -1 "$L/audio-init.txt" | tr -d '\r')"
}

# Restart the running mainline image, keeping /data (#252). `adb reboot`
# lands on slot A (LineageOS), which hangs on the mainline /data. So: adb
# `reboot bootloader`, `fastboot set_active b`, `fastboot reboot`. Slot B
# sometimes doesn't boot after that (stays in fastboot for 60 s, seen
# 2026-12-14; cause unexplained, maybe the bootloader's retry/unbootable
# state for B: to investigate), so then fall back to a RAM boot of
# <imagedir>/boot.img. Never erases userdata.
do_restart() {
	local dir=$1
	[ -f "$dir/boot.img" ] || die "no boot.img in $dir"
	is_mainline || die "the mainline image isn't running"
	adb -s $S reboot bootloader
	timeout 90 bash -c "until fastboot devices | grep -q $S; do sleep 1; done" ||
		die "no fastboot after reboot bootloader"
	fastboot -s $S set_active b > /dev/null 2>&1 || die "set_active b failed"
	fastboot -s $S reboot > /dev/null 2>&1
	# A normal mainline boot takes 70-90 s to adb; only fall back when the
	# phone is still sitting in fastboot (seen 2026-12-14), else keep waiting.
	if ! wait_adb 120; then
		if fastboot devices | grep -q $S; then
			echo "slot B didn't boot in 120 s, falling back to fastboot boot"
			fastboot -s $S boot "$dir/boot.img" > /dev/null 2>&1 || die "fastboot boot failed"
			wait_adb 300 || die "mainline didn't come up after fastboot boot"
		else
			wait_adb 120 || die "phone is neither in adb nor in fastboot"
		fi
	fi
	is_mainline || die "adb is up but it isn't the mainline product"
	echo "mainline restarted"
}

do_back() {
	to_fastboot
	fastboot -s $S erase userdata > /dev/null 2>&1 || die "erase userdata failed"
	fastboot -s $S reboot > /dev/null 2>&1
	wait_adb 300 || die "LineageOS didn't come up"
	echo "LineageOS: $(adb -s $S shell getprop ro.lineage.version | tr -d '\r'); now do the CLAUDE.md mobile-data steps"
}

case ${1:-} in
run) [ $# -ge 3 ] || die "usage: $0 run <imagedir> <runname> [super]"; do_run "$2" "$3" "${4:-}" ;;
watch) [ $# -ge 2 ] || die "usage: $0 watch <runname> [minutes]"; do_watch "$2" "${3:-}" ;;
input) [ $# -ge 2 ] || die "usage: $0 input <runname>"; do_input "$2" ;;
gpu) [ $# -ge 2 ] || die "usage: $0 gpu <runname>"; do_gpu "$2" ;;
bt) [ $# -ge 2 ] || die "usage: $0 bt <runname>"; do_bt "$2" ;;
modem) [ $# -ge 2 ] || die "usage: $0 modem <runname>"; do_modem "$2" ;;
wifi) [ $# -ge 2 ] || die "usage: $0 wifi <runname> [cycles]"; do_wifi "$2" "${3:-}" ;;
audio) [ $# -ge 2 ] || die "usage: $0 audio <runname>"; do_audio "$2" ;;
audioinit) [ $# -ge 2 ] || die "usage: $0 audioinit <runname>"; do_audioinit "$2" ;;
restart) [ $# -ge 2 ] || die "usage: $0 restart <imagedir>"; do_restart "$2" ;;
back) do_back ;;
*) echo "usage: $0 run <imagedir> <runname> [super] | watch <runname> [minutes] | input <runname> | gpu <runname> | bt <runname> | modem <runname> | wifi <runname> [cycles] | audio <runname> | audioinit <runname> | restart <imagedir> | back"; exit 2 ;;
esac
