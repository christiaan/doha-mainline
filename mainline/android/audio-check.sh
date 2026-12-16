#!/system/bin/sh
# Audio check on the mainline Android product (doha_android#189, M8a),
# run as root on the phone by `test-boot.sh audio`. Proves without ears
# that the framework path reaches the speaker amp, and that capture
# through the framework returns data:
#  1. state: card, PCMs, remoteprocs, doha-audio-init's result, the
#     HAL's period properties, mixer values;
#  2. a tone through the framework (doha_audiotest: AAudio ->
#     AudioFlinger -> example HAL -> MultiMedia2): AudioFlinger's
#     threads and tracks, the PCM's hw_params and state, DAPM, the
#     speaker amp's registers, all while it plays;
#  3. the same tone again with the amp's current and voltage monitors
#     (IMON/VMON) routed back over MI2S TX to MultiMedia1 and recorded
#     with tinycap (as #155 did, there on MultiMedia2): proof that it
#     reaches the speaker;
#  4. a framework recording (AAudio input -> HAL -> MultiMedia1 capture)
#     of the built-in mic route, then one with the IMON/VMON loopback on
#     the capture route while the tone plays: proof that the framework's
#     capture path carries real data;
#  5. crash check: audioserver and HAL pids before/after, crash buffer.
# Puts the mixer controls it changes back as it found them, but leaves
# the music volume at its maximum (as before the test only if it already
# was). WAV files go to
# /data/local/tmp/doha-audio for test-boot.sh to pull and analyse.
D=/data/local/tmp/doha-audio
T=/system_ext/bin/doha_audiotest
rm -rf $D; mkdir -p $D
sec() { echo; echo "== $*"; }
mix() { tinymix -D $C "$1" "$2" > /dev/null || echo "tinymix failed: $1 = $2"; }
amp() { # name reg: read a speaker amp register (0x41) over I2C
	echo "amp $1: $(i2ctransfer -f -y 0 w4@0x41 0x00 $2 r4 2>&1 | tr '\n' ' ')"
}
amp_regs() {
	amp PWR_CTRL1 "0x00 0x20 0x14"
	amp PWR_CTRL2 "0x00 0x20 0x18"
	amp SP_ENABLES "0x00 0x48 0x00"
	amp IRQ1_STATUS1 "0x01 0x00 0x10"
	amp IRQ1_STATUS3 "0x01 0x00 0x18"
}
pcm_state() { # pcm dir (1p, 0c)
	for f in hw_params status; do
		echo "pcm$1 $f: $(tr '\n' ' ' < /proc/asound/card$C/pcm$1/sub0/$f)"
	done
}
dapm_on() {
	grep -l ': On' /sys/kernel/debug/asoc/Motorola-doha/*/dapm/* 2>/dev/null |
		sed 's|.*/dapm/||' | tr '\n' ',' ; echo
}
hal_pid() { pidof android.hardware.audio.service-aidl.example; }

sec state
cat /proc/asound/cards /proc/asound/pcm
ls -l /dev/snd
for r in /sys/class/remoteproc/remoteproc*; do echo "$(cat $r/name): $(cat $r/state)"; done
echo "doha-audio-init: $(getprop init.svc.doha-audio-init), mixer $(getprop vendor.doha.audio.mixer), card $(getprop vendor.doha.audio.card), setups $(getprop vendor.doha.audio.setups)"
getprop | grep -E 'tinyalsa'
dmesg | grep -E 'doha-audio-init|adsp|q6|apr|ASoC|asoc|cs35l41|cs48l32|snd' | grep -v 'avc:' | tail -40
mount | grep -q ' /sys/kernel/debug ' || mount -t debugfs debugfs /sys/kernel/debug
# The card by its ALSA id (the name without the '-'), as doha-audio-init
# finds it (#194)
C=$(readlink /proc/asound/Motoroladoha); C=${C#card}
[ -n "$C" ] || { echo "FAIL: no Motorola-doha sound card"; exit 1; }
[ "$C" = 0 ] || echo "WARNING: Motorola-doha is card $C; the policy and the HAL use card 0"

sec mixer
for c in "PRI_MI2S_RX Audio Mixer MultiMedia1" "PRI_MI2S_RX Audio Mixer MultiMedia2" "ASP2TX1 Input 1" "ASP2TX2 Input 1" \
	"SPK PCM Source" "SPK Analog PCM Volume" "SPK Digital PCM Volume" \
	"MultiMedia1 Mixer PRI_MI2S_TX" "MultiMedia2 Mixer PRI_MI2S_TX" \
	"ASP1TX1 Input 1" "ASP1TX2 Input 1" "SPK ASP TX1 Source" "SPK ASP TX2 Source"; do
	echo "$c: $(tinymix -D $C -v "$c" 2>&1 | tr '\n' ' ')"
done

sec HAL and policy
as0=$(pidof audioserver) hal0=$(hal_pid)
echo "audioserver $as0, HAL $hal0"
dumpsys media.audio_policy | grep -iE 'stub|module|primary|Speaker|Built-In Mic|48000' | head -30

sec volume
max=$(cmd audio get-max-volume 3 | sed 's/.*-> //')
cmd audio set-volume 3 "$max"
cmd audio get-stream-volume 3

sec framework playback
$T play -n 3 > $D/play1.txt 2>&1 &
p=$!
sleep 1.2
pcm_state 1p
echo "DAPM on: $(dapm_on)"
amp_regs
dumpsys media.audio_flinger > $D/af-playing.txt 2>&1
grep -E 'Output thread|Hal stream|Sample rate|HAL frame count|HAL format|Standby|Output devices|Frames written|Last write|Normal mixer|Tracks of|^ *[0-9]+ +(no|yes)' $D/af-playing.txt | head -40
wait $p; echo "doha_audiotest exit $?"; cat $D/play1.txt
sleep 1
pcm_state 1p
amp_regs

sec IMON/VMON loopback of a framework tone
s1=$(tinymix -D $C -v "SPK ASP TX1 Source" | head -1) s2=$(tinymix -D $C -v "SPK ASP TX2 Source" | head -1)
mix "SPK ASP TX1 Source" IMON
mix "SPK ASP TX2 Source" VMON
a1=$(tinymix -D $C -v "ASP1TX1 Input 1" | head -1) a2=$(tinymix -D $C -v "ASP1TX2 Input 1" | head -1)
mix "ASP1TX1 Input 1" ASP2RX1
mix "ASP1TX2 Input 1" ASP2RX2
# doha-audio-init has the microphone on MultiMedia1
mix "MultiMedia1 Mixer TX_CODEC_DMA_TX_3" 0
mix "MultiMedia1 Mixer PRI_MI2S_TX" 1
$T play -n 3 > $D/play2.txt 2>&1 &
p=$!
tinycap $D/imon.wav -D $C -d 0 -c 2 -r 48000 -b 16 -p 960 -n 4 -T 4 > $D/tinycap.txt 2>&1
wait $p; echo "doha_audiotest exit $?"; cat $D/play2.txt; cat $D/tinycap.txt

sec framework capture, IMON/VMON on the capture route, tone playing
$T play -n 3 > $D/play3.txt 2>&1 &
p=$!
sleep 0.1
$T record 4 $D/rec-loop.wav &
r=$!
sleep 1.5
pcm_state 0c
dumpsys media.audio_flinger > $D/af-recording.txt 2>&1
grep -E 'Input thread|Input device|Sample rate|HAL frame count|Standby' $D/af-recording.txt | head -12
wait $r; echo "record exit $?"
wait $p
mix "ASP1TX1 Input 1" "${a1:-None}"
mix "ASP1TX2 Input 1" "${a2:-None}"
mix "MultiMedia1 Mixer PRI_MI2S_TX" 0
mix "MultiMedia1 Mixer TX_CODEC_DMA_TX_3" 1
[ -n "$s1" ] && mix "SPK ASP TX1 Source" "$s1"
[ -n "$s2" ] && mix "SPK ASP TX2 Source" "$s2"

sec framework capture, built-in mic route, quiet room
$T record 4 $D/rec-mic.wav; echo "record exit $?"

sec crash check
as1=$(pidof audioserver) hal1=$(hal_pid)
echo "audioserver $as0 -> $as1, HAL $hal0 -> $hal1"
logcat -d -b crash | grep -iE 'audio|AHAL' | head -10
logcat -d | grep -E 'AHAL_|alsa|proxy_' | grep -iE 'error|fail|invalid' | tail -20
