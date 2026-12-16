#!/system/bin/sh
# Silent checks of doha-audio-init on the mainline Android product
# (doha_android#194), run as root on the phone by `test-boot.sh
# audioinit`. Opens no PCM and plays nothing: only mixer writes, the
# service and the ADSP's remoteproc.
#  1. boot: the kernel log shows the speaker gain cap set and verified
#     before the speaker route went on; mixer state ok; mixer values;
#     USB audio kept off card 0 on the command line;
#  2. forced cap-write failure (vendor.doha.audio.test_cap_fail=1, then
#     a service restart): state capfail, speaker route off; then a
#     normal restart: route on again;
#  3. ADSP restart (stop/start on its remoteproc): the card goes away
#     and comes back, the running service sets the mixer again, values
#     as at boot.
# Each check prints PASS or FAIL; the last line counts them.
pass=0 fail=0
ok() { echo "PASS: $*"; pass=$((pass + 1)); }
bad() { echo "FAIL: $*"; fail=$((fail + 1)); }
check() { # description command...: PASS if the command succeeds
	local d=$1; shift
	if "$@"; then ok "$d"; else bad "$d"; fi
}
sec() { echo; echo "== $*"; }
# The boot's lines: from logd's kernel buffer, which keeps them longer
# than dmesg's ring buffer (AVC denials wrapped that before the checks
# ran, #194 run 1)
klog() { logcat -b kernel -d -v tag 2>/dev/null | grep 'doha-audio-init:'; }
# A marker in the kernel log before each step; since STEP prints the
# doha-audio-init lines after it (immune to the ring buffer wrapping)
mark() { echo "audio-init-check $$: $1" > /dev/kmsg; }
since() { dmesg | sed -n "/audio-init-check $$: $1\$/,\$p" | grep 'doha-audio-init:'; }
# Never leave the forced failure set: setup() reads it at every rerun,
# e.g. after an ADSP crash
trap 'setprop vendor.doha.audio.test_cap_fail 0' EXIT INT TERM
prop() { getprop "vendor.doha.audio.$1"; }
# by its ALSA id: the name Motorola-doha without the '-'
card() { local l; l=$(readlink /proc/asound/Motoroladoha) && echo "${l#card}"; }
val() { tinymix -D "$(card)" -v "$1" 2>&1 | head -1; }
# In a block of doha-audio-init lines (stdin): the first "verified"
# line comes before the first "route on" line.
cap_before_route() {
	local b v r
	b=$(cat)
	v=$(echo "$b" | grep -n 'gain cap set and verified' | head -1 | cut -d: -f1)
	r=$(echo "$b" | grep -n 'speaker route on' | head -1 | cut -d: -f1)
	[ -n "$v" ] && [ -n "$r" ] && [ "$v" -lt "$r" ]
}
# The mixer as doha-audio-init sets it
mixer_ok() {
	local c e v r=0
	for c in "PRI_MI2S_RX Audio Mixer MultiMedia2=On" "ASP2TX1 Input 1=ASP1RX1" \
		"ASP2TX2 Input 1=ASP1RX2" "SPK PCM Source=ASP" "SPK Analog PCM Volume=10" \
		"SPK Digital PCM Volume=769" "MultiMedia1 Mixer PRI_MI2S_TX=Off" \
		"MultiMedia1 Mixer TX_CODEC_DMA_TX_3=On" "TX DEC0 MUX=SWR_MIC" "TX SMIC MUX0=SWR_MIC0" \
		"TX_AIF1_CAP Mixer DEC0=On" "ADC1 Switch=On" "ADC1_MIXER Switch=On" "ADC1 Volume=8"; do
		e=${c#*=}; c=${c%=*}
		v=$(val "$c")
		# volume controls may have one value per channel
		case " $v " in *" $e "*) ;; *) echo "  $c: $v, expected $e"; r=1 ;; esac
	done
	return $r
}
route_off() { [ "$(val "PRI_MI2S_RX Audio Mixer MultiMedia2")" = Off ]; }
wait_mixer() { # seconds state...: until vendor.doha.audio.mixer is one of them
	local t=$1 i=0 s; shift
	while [ "$i" -lt "$((t * 2))" ]; do
		for s in "$@"; do [ "$(prop mixer)" = "$s" ] && return 0; done
		sleep 0.5; i=$((i + 1))
	done
	return 1
}
restart_service() {
	stop doha-audio-init
	setprop vendor.doha.audio.mixer restarting
	start doha-audio-init
	wait_mixer 40 ok capfail error wrongcard
}
state() { echo "service $(getprop init.svc.doha-audio-init), mixer $(prop mixer), card $(prop card), setups $(prop setups)"; }

sec boot
state
cat /proc/asound/cards
klog
check "service running" [ "$(getprop init.svc.doha-audio-init)" = running ]
check "card Motorola-doha is card 0" [ "$(card)" = 0 ]
check "mixer state ok" [ "$(prop mixer)" = ok ]
b=$(klog | sed '/mixer on card/q')
echo "$b" | grep -q 'mixer on card .*, setup 1$' &&
	echo "$b" | cap_before_route &&
	ok "boot: gain cap set and verified before the speaker route" ||
	bad "boot: gain cap set and verified before the speaker route"
check "mixer values" mixer_ok
check "USB audio kept off card 0 (cmdline)" grep -q 'snd_usb_audio.index=-2' /proc/cmdline

sec forced cap-write failure
mark forced
setprop vendor.doha.audio.test_cap_fail 1
restart_service
state
since forced
check "forced: state capfail" [ "$(prop mixer)" = capfail ]
check "forced: speaker route off" route_off
since forced | grep -q 'speaker route on' &&
	bad "forced: no 'speaker route on' in the log" || ok "forced: no 'speaker route on' in the log"
echo "SPK Digital PCM Volume: $(val "SPK Digital PCM Volume"), route: $(val "PRI_MI2S_RX Audio Mixer MultiMedia2")"
mark normal
setprop vendor.doha.audio.test_cap_fail 0
restart_service
state
since normal | cap_before_route &&
	ok "normal restart: cap verified before the route" ||
	bad "normal restart: cap verified before the route"
check "normal restart: state ok" [ "$(prop mixer)" = ok ]
check "normal restart: mixer values" mixer_ok

sec ADSP restart
r=
for x in /sys/class/remoteproc/remoteproc*; do
	[ "$(cat "$x/name")" = adsp ] && r=$x
done
if [ -z "$r" ]; then
	bad "no adsp remoteproc"
else
	s0=$(prop setups)
	mark adsp
	echo "adsp ($r): $(cat "$r/state"), setups $s0"
	echo stop > "$r/state"
	check "card gone after stop" wait_mixer 20 gone
	echo "adsp: $(cat "$r/state"); cards: $(cat /proc/asound/cards | tr '\n' ' ')"
	echo start > "$r/state"
	wait_mixer 40 ok capfail error wrongcard
	state
	since adsp
	check "after restart: setups went up" [ "$(prop setups)" -gt "$s0" ]
	check "after restart: state ok" [ "$(prop mixer)" = ok ]
	since adsp | cap_before_route &&
		ok "after restart: cap verified before the route" ||
		bad "after restart: cap verified before the route"
	check "after restart: mixer values" mixer_ok
	dmesg | grep -E 'remoteproc|q6|apr|ASoC|Unable to handle|Oops|BUG' | tail -20
fi

echo
echo "RESULT: $pass pass, $fail fail"
