#!/system/bin/sh
# Call audio by hand on the mainline product (doha_android#268), for the
# first calls and for when the audio HAL's own call audio fails
# (patches/hardware/interfaces/0002-...patch). Runs on the phone as root.
# Nothing here dials or answers: start it around a call.
#
#   mainline/android/callaudio/build.sh           (on the PC: builds voice-hold)
#   adb push call-audio.sh voice-hold /data/local/tmp/
#   adb shell sh /data/local/tmp/call-audio.sh start [SECONDS]
#   adb shell sh /data/local/tmp/call-audio.sh stop
#
# start   sets the speaker gain, microphone and voice routes, then holds
#         both directions of PCM VoiceMMode1 in the background until stop or
#         SECONDS (default 600, at most 3600). Survives the adb shell.
# stop    ends it and puts the mixer back; also cleans up leftovers.
# mute, unmute, vol N    during the call. N: SPK Digital PCM Volume, 8 steps
#         per dB, default 673 (-18 dB), never above 769 (-6 dB), the cap of
#         doha-audio-init: the amp has no protection firmware loaded.
# earpiece [N], speaker    during the call: where it is heard. A call starts
#         on the speaker. N: RCV Digital PCM Volume, default 625 (-24 dB),
#         never above 769, the kernel's limit. Raise it in steps of 24 (3 dB)
#         with the phone away from the ear. Needs kernel patches 0117 and 0118.
# status  PCM state, routes and the kernel's voice errors.
#
# The HAL and this script can't hold the PCM at the same time: start
# refuses when it is taken.
DIR=$(cd "$(dirname "$0")" && pwd)
SELF=$DIR/$(basename "$0")
HOLD=${HOLD:-$DIR/voice-hold}
TINYMIX=${TINYMIX:-/system/bin/tinymix}
ASOUND=${ASOUND:-/proc/asound}
WAKE=${WAKE:-/sys/power}
PIDFILE=$DIR/call-audio.pid
LOG=$DIR/call-audio.log
LOCK=doha-call-audio
VOL=673
CAP=769
EARVOL=625
EARIDLE=577
RX='PRI_MI2S_RX Voice Mixer VoiceMMode1'
TX='VoiceMMode1 Capture Mixer TX_CODEC_DMA_TX_3'

card=$(readlink "$ASOUND/Motoroladoha") || { echo "no sound card Motorola-doha (ADSP down?)" >&2; exit 1; }
card=${card#card}

mix() { # control value
	"$TINYMIX" -D "$card" "$1" "$2" > /dev/null || { echo "failed: $1 = $2"; return 1; }
}
verify() { # control value
	local v
	v=$(echo $("$TINYMIX" -D "$card" -v "$1" 2>/dev/null))
	[ "$v" = "$2" ] || { echo "readback: $1 is '$v', not $2"; return 1; }
}
# Earpiece or speaker (#224), as the HAL's DohaCallAudio: the old one off and
# read back before the new one goes on, never both. A kernel without the
# earpiece has no such switches; then nothing is written.
has_earpiece() {
	[ -n "$("$TINYMIX" -D "$card" -v 'Earpiece Switch' 2>/dev/null)" ] &&
		[ -n "$("$TINYMIX" -D "$card" -v 'Speaker Switch' 2>/dev/null)" ]
}
to_speaker() {
	local off=1
	has_earpiece || return 0
	mix 'Earpiece Switch' 0 && verify 'Earpiece Switch' Off || off=
	# also if it is stuck on: then at least quiet
	mix 'RCV Analog PCM Volume' 1
	mix 'RCV Digital PCM Volume' "$EARIDLE"
	[ -n "$off" ] && mix 'Speaker Switch' 1 && verify 'Speaker Switch' On
}
to_earpiece() { # digital gain
	mix 'Speaker Switch' 0 && verify 'Speaker Switch' Off &&
	mix 'RCV Analog PCM Volume' 1 && verify 'RCV Analog PCM Volume' 1 &&
	mix 'RCV Digital PCM Volume' "$1" && verify 'RCV Digital PCM Volume' "$1" &&
	mix 'Earpiece Switch' 1 && verify 'Earpiece Switch' On && return 0
	echo "earpiece failed, back to the speaker"
	to_speaker
	return 1
}
pcm_state() { head -n 1 "$ASOUND/card$card/pcm3$1/sub0/status"; }

routes_on() {
	# gain first: these routes don't pass doha-audio-init's gate
	mix 'SPK Analog PCM Volume' 10 && verify 'SPK Analog PCM Volume' 10 &&
	mix 'SPK Digital PCM Volume' "$VOL" && verify 'SPK Digital PCM Volume' "$VOL" &&
	to_speaker &&
	# main microphone, as mic-test.sh (#224)
	mix 'TX_DEC0 Volume' 84 &&
	mix 'TX DEC0 MUX' SWR_MIC &&
	mix 'TX SMIC MUX0' SWR_MIC0 &&
	mix 'TX_AIF1_CAP Mixer DEC0' 1 &&
	mix 'ADC1 Switch' 1 &&
	mix 'ADC1_MIXER Switch' 1 &&
	mix 'ADC1 Volume' 8 &&
	mix "$RX" 1 &&
	mix "$TX" 1
}
# Boot values. After the PCMs are closed. The microphone path stays: app
# recordings use it too (doha-audio-init, #224).
routes_off() {
	mix "$RX" 0
	mix "$TX" 0
	mix 'TX_DEC0 Volume' 84
	to_speaker
	mix 'SPK Digital PCM Volume' "$CAP"
	echo "$LOCK" > "$WAKE/wake_unlock" 2>/dev/null
}

# The background part: holder is its child and dies with it.
run() { # seconds
	holder=
	echo $$ > "$PIDFILE"
	cleanup() {
		trap '' TERM INT HUP
		trap - EXIT
		[ -z "$holder" ] || { kill "$holder" 2>/dev/null; wait "$holder"; }
		routes_off
		rm -f "$PIDFILE"
		echo "call audio off"
	}
	trap cleanup EXIT
	trap 'exit 0' TERM INT HUP
	# expires by itself if this shell gets killed
	echo "$LOCK $(($1 + 5))000000000" > "$WAKE/wake_lock" || echo "no wake lock"
	routes_on || exit 1
	"$HOLD" "$card" 3 "$1" &
	holder=$!
	wait "$holder"
	echo "voice-hold ended: $?"
	holder=
}

running() {
	local pid
	pid=$(cat "$PIDFILE" 2>/dev/null) && [ -n "$pid" ] &&
		grep -q call-audio "/proc/$pid/cmdline" 2>/dev/null && echo "$pid"
}
need_running() { running > /dev/null || { echo "not running" >&2; exit 1; }; }

case $1 in
start)
	secs=${2:-600}
	case $secs in ''|*[!0-9]*) echo "bad time: $secs" >&2; exit 2 ;; esac
	[ "$secs" -ge 1 ] && [ "$secs" -le 3600 ] || { echo "time: 1 to 3600 s" >&2; exit 2; }
	[ -f "$HOLD" ] || { echo "no $HOLD: push it too" >&2; exit 1; }
	chmod 755 "$HOLD"
	if running > /dev/null; then echo "already running" >&2; exit 1; fi
	for d in p c; do
		s=$(pcm_state $d)
		[ "$s" = closed ] || { echo "VoiceMMode1 ($d) is in use: $s; the audio HAL's call audio is on?" >&2; exit 1; }
	done
	: > "$LOG"
	setsid sh "$SELF" _run "$secs" < /dev/null > "$LOG" 2>&1 &
	i=0
	while [ $i -lt 100 ]; do
		grep -qx ready "$LOG" && break
		grep -q 'call audio off' "$LOG" && break
		sleep 0.1
		i=$((i + 1))
	done
	if ! grep -qx ready "$LOG" || ! running > /dev/null; then
		cat "$LOG"
		sh "$SELF" stop
		echo "FAILED; kernel: dmesg | grep -iE 'q6|afe|apr|ASoC'" >&2
		exit 1
	fi
	echo "call audio on for at most $secs s (playback $(pcm_state p), capture $(pcm_state c))"
	;;
_run)
	run "$2" ;;
stop)
	pid=$(running)
	if [ -n "$pid" ]; then
		kill "$pid"
		i=0
		while [ -d "/proc/$pid" ] && [ $i -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
		[ ! -d "/proc/$pid" ] || kill -9 "$pid"
	elif [ "$(pcm_state p)" != closed ]; then
		echo "VoiceMMode1 is held by something else (the audio HAL?); left alone" >&2
		exit 1
	fi
	# again here, in case the background shell was killed
	routes_off
	rm -f "$PIDFILE"
	echo "stopped (playback $(pcm_state p), capture $(pcm_state c))"
	;;
mute) need_running; mix 'TX_DEC0 Volume' 0 && verify 'TX_DEC0 Volume' 0 && echo muted ;;
unmute) need_running; mix 'TX_DEC0 Volume' 84 && echo unmuted ;;
vol)
	need_running
	case $2 in ''|*[!0-9]*) echo "vol N, 0 to $CAP" >&2; exit 2 ;; esac
	[ "$2" -le "$CAP" ] || { echo "above the cap $CAP" >&2; exit 2; }
	mix 'SPK Digital PCM Volume' "$2" && echo "volume $2" ;;
speaker)
	need_running
	has_earpiece || { echo "on the speaker; this kernel has no earpiece"; exit 0; }
	to_speaker && echo "on the speaker" ;;
earpiece)
	need_running
	n=${2:-$EARVOL}
	case $n in *[!0-9]*) echo "earpiece N, 0 to $CAP" >&2; exit 2 ;; esac
	[ "$n" -le "$CAP" ] || { echo "above the limit $CAP" >&2; exit 2; }
	has_earpiece || { echo "this kernel has no earpiece; still on the speaker" >&2; exit 1; }
	to_earpiece "$n" && echo "on the earpiece, volume $n" ;;
status)
	if running > /dev/null; then echo "running"; else echo "not running"; fi
	for d in p c; do echo "pcm3$d: $(cat "$ASOUND/card$card/pcm3$d/sub0/status" | tr '\n' ' ')"; done
	for c in "$RX" "$TX" 'SPK Analog PCM Volume' 'SPK Digital PCM Volume' 'TX_DEC0 Volume' \
		'Speaker Switch' 'Earpiece Switch' 'RCV Analog PCM Volume' 'RCV Digital PCM Volume'; do
		echo "$c = $("$TINYMIX" -D "$card" -v "$c" 2>&1)"
	done
	dmesg | grep -iE 'q6(voice|mvm|cvp|cvs|afe)' | tail -n 20 ;;
*) sed -n '2,/^DIR=/{/^#/p;}' "$SELF"; exit 2 ;;
esac
