#!/vendor/bin/sh
# doha on a mainline kernel (doha_android#189, M8a; #194): start the ADSP
# and set the sound card's mixer for AOSP's example audio HAL, which
# plays on card 0 device 1 (MultiMedia2) and records on device 0
# (MultiMedia1; primary_audio_policy_configuration.xml says why two)
# but never touches the mixer itself. Values from #155
# (docs/mainline/AUDIO.md, section 0).
#
# 1. The ADSP runs the audio services (APR: q6afe, q6asm, q6adm); the
#    card "Motorola-doha" only appears once they are up. Its remoteproc
#    tries to boot at probe, ~1 s after power-on, when its firmware
#    (/vendor/firmware, firmware_class.path) isn't mounted yet, and
#    stays offline; start it here, once.
# 2. Speaker gain cap first: the amp's protection firmware isn't loaded
#    (untried), so the gain is capped: analog 10.5 dB (as in #155) and
#    digital -6 dB (769; 0.125 dB steps, 817 = 0 dB). A full-scale
#    signal then gives about 1.5 V peak at the speaker (#155 estimate:
#    0.3 V at -20 dBFS and 0 dB digital), some 0.14 W into 8 ohm. Both
#    values are written and read back before anything reaches the amp;
#    if either write fails or reads back wrong, the speaker route stays
#    off (#194: the first version turned the route on first and carried
#    on after a failed write).
# 3. Speaker route, only after the cap holds: codec ASP1 RX -> ASP2 TX
#    (codec-to-codec link) -> CS35L41 speaker amp, and last the switch
#    that connects MultiMedia2 to primary MI2S RX. That switch is the
#    gate: without it no stream reaches the amp, so it is turned off
#    before the caps are (re)written and only turned on at the end.
# 4. Capture: main microphone (WCD9370 ADC1, SoundWire, TX macro
#    decimator 0) -> TX_CODEC_DMA_TX_3 -> MultiMedia1 (the HAL's input).
#    Until #224 this was primary MI2S TX, which carries no microphone, so
#    apps recorded zeros. DAPM powers the path only while something
#    captures. Same values as a call sets (DohaCallAudio), so neither
#    changes the other's path; ADC1 volume 8 is also stock's. A call's
#    mute owns "TX_DEC0 Volume" (driver default 84 = 0 dB): not touched.
#
# The card is found by its ALSA id (/proc/asound/Motoroladoha, a link
# to cardN; ALSA drops the '-' of the name Motorola-doha), not assumed
# to be card 0. The audio policy (CARD_0_DEV_1) and the HAL's capture
# default still need card 0, so another number is logged as an error
# (BoardConfig.mk keeps USB audio cards off slot 0).
#
# Then it stays running and sets the mixer again whenever the card is
# registered anew: an ADSP restart (crash recovery, or stop/start on its
# remoteproc) takes the card down and brings it back with default
# (silent) routing. Checked every 2 s: the card's presence and the inode
# of its control node, which ueventd creates anew with each card.
#
# State for tests: vendor.doha.audio.mixer = ok, capfail (cap not set or
# not verified, speaker route off), error (another control failed),
# wrongcard (set up, but not card 0), gone (card went away), nocard
# (none yet); vendor.doha.audio.card = card number;
# vendor.doha.audio.setups = how many times the mixer was set.
# Adb-key test builds only (ro.vendor.doha.adbkey_build=1, set by
# mainline/android/build.sh with ADB_KEY; they are userdebug
# builds, but ro.debuggable is 0 on them): vendor.doha.audio.test_cap_fail=1 makes the
# digital cap write fail (it goes to a control that doesn't exist, so
# nothing is written), to test that the route stays off. It is read at
# every setup (also after an ADSP restart); restart the service to
# apply it now.
# The vendor copy: SELinux lets a vendor service run only vendor tools (#231).
TINYMIX=/vendor/bin/tinymix
CARD_ID=Motoroladoha
ANALOG_CAP=10
DIGITAL_CAP=769
log() { echo "doha-audio-init: $*"; }

for r in /sys/class/remoteproc/remoteproc*; do
	[ "$(cat "$r/name" 2>/dev/null)" = adsp ] || continue
	st=$(cat "$r/state")
	if [ "$st" = offline ]; then
		echo start > "$r/state" || log "starting the ADSP failed"
	fi
	log "ADSP was $st, now $(cat "$r/state")"
done

# The card's number, from /proc/asound/<id> -> cardN; empty if none.
card_number() {
	local l
	l=$(readlink "/proc/asound/$CARD_ID" 2>/dev/null) || return 1
	case $l in card[0-9]*) echo "${l#card}" ;; *) return 1 ;; esac
}

card=
mix() { # control value
	"$TINYMIX" -D "$card" "$1" "$2" > /dev/null || { log "failed: $1 = $2"; return 1; }
}
# Every value of the control (one per channel) must read back as $2.
verify() { # control value
	local v w
	v=$("$TINYMIX" -D "$card" -v "$1" 2>/dev/null)
	[ -n "$v" ] || { log "readback failed: $1"; return 1; }
	for w in $v; do
		[ "$w" = "$2" ] || { log "readback: $1 is $v, not $2"; return 1; }
	done
}

setup() {
	local fail=0 capfail=0 digital_ctl="SPK Digital PCM Volume" state
	if [ "$(getprop ro.vendor.doha.adbkey_build)" = 1 ] &&
		[ "$(getprop vendor.doha.audio.test_cap_fail)" = 1 ]; then
		log "test: forcing the digital cap write to fail"
		digital_ctl="SPK Digital PCM Volume (forced failure)"
	fi
	# Gate off first: on a fresh card it already is, on a rerun of this
	# script it may not be.
	mix "PRI_MI2S_RX Audio Mixer MultiMedia2" 0 || fail=1
	# Gain cap, then read it back
	mix "SPK Analog PCM Volume" "$ANALOG_CAP" || capfail=1
	mix "$digital_ctl" "$DIGITAL_CAP" || capfail=1
	verify "SPK Analog PCM Volume" "$ANALOG_CAP" || capfail=1
	verify "SPK Digital PCM Volume" "$DIGITAL_CAP" || capfail=1
	if [ "$capfail" = 0 ]; then
		log "gain cap set and verified: analog $ANALOG_CAP, digital $DIGITAL_CAP"
		mix "ASP2TX1 Input 1" ASP1RX1 || fail=1
		mix "ASP2TX2 Input 1" ASP1RX2 || fail=1
		mix "SPK PCM Source" ASP || fail=1
		if mix "PRI_MI2S_RX Audio Mixer MultiMedia2" 1; then
			log "speaker route on"
		else
			fail=1
		fi
	else
		log "ERROR: gain cap not set; speaker route left off"
		verify "PRI_MI2S_RX Audio Mixer MultiMedia2" Off ||
			log "ERROR: the speaker route is not off"
	fi
	# Capture. q6routing keeps one port per front end: the old one off first.
	mix "MultiMedia1 Mixer PRI_MI2S_TX" 0 || fail=1
	mix "TX DEC0 MUX" SWR_MIC || fail=1
	mix "TX SMIC MUX0" SWR_MIC0 || fail=1
	mix "TX_AIF1_CAP Mixer DEC0" 1 || fail=1
	mix "ADC1 Switch" 1 || fail=1
	mix "ADC1_MIXER Switch" 1 || fail=1
	mix "ADC1 Volume" 8 || fail=1
	mix "MultiMedia1 Mixer TX_CODEC_DMA_TX_3" 1 || fail=1

	if [ "$capfail" = 1 ]; then
		state=capfail
	elif [ "$fail" = 1 ]; then
		state=error
	elif [ "$card" != 0 ]; then
		log "ERROR: $CARD_ID is card $card, but the audio policy (CARD_0_DEV_1) and the HAL's capture use card 0: the framework won't reach it"
		state=wrongcard
	else
		state=ok
	fi
	setups=$((setups + 1))
	setprop vendor.doha.audio.card "$card"
	setprop vendor.doha.audio.setups "$setups"
	setprop vendor.doha.audio.mixer "$state"
	log "mixer on card $card set ($state), setup $setups"
}

# The card appears a few seconds after the ADSP (#155: ~3 s); its
# control node a moment after /proc/asound.
setprop vendor.doha.audio.mixer nocard
setups=0 node= waited=0
while :; do
	n=$(card_number)
	if [ -n "$n" ] && [ -e "/dev/snd/controlC$n" ]; then
		ino=$(stat -c %i "/dev/snd/controlC$n" 2>/dev/null)
		if [ "$n:$ino" != "$node" ]; then
			log "sound card $CARD_ID is card $n$([ "$setups" = 0 ] || echo ' (registered again)')"
			card=$n
			setup
			node=$n:$ino
		fi
		sleep 2
		continue
	fi
	if [ -n "$node" ]; then
		log "sound card gone (ADSP stopped or restarting); mixer is set again when it is back"
		setprop vendor.doha.audio.mixer gone
		node=
	fi
	waited=$((waited + 1))
	[ "$setups" = 0 ] && [ "$waited" = 60 ] && log "no sound card after 30 s; still waiting"
	[ "$setups" = 0 ] && sleep 0.5 || sleep 2
done
