#!/vendor/bin/sh
# doha on a mainline kernel (doha_android#225, S3): the vendor.hexagonrpcd
# service (doha-sensors.rc). Waits for the ADSP, runs hexagonrpcd on the
# tree doha-sensors-prep built, and runs it again when it exits (ADSP
# restart; what hexagonrpcd does then is untested).
#
# The ADSP is started by doha-audio-init (post-fs, "if offline"); this
# only waits for state=running, and starts it itself after 20 s of
# waiting, in case the audio service is gone. A second start on a running
# ADSP fails harmlessly (EBUSY); the audio script starts only from
# offline, so neither script has to know of the other.
tag=doha-sensors
tree=/data/vendor/sensors/tree
waited=0

adsp_state() {
	local r
	for r in /sys/class/remoteproc/remoteproc*; do
		if [ "$(cat "$r/name" 2>/dev/null)" = adsp ]; then
			echo "$r"
			return 0
		fi
	done
	return 1
}

while :; do
	r=$(adsp_state)
	st=$(cat "$r/state" 2>/dev/null)
	if [ "$st" != running ]; then
		waited=$((waited + 1))
		if [ "$st" = offline ] && [ "$waited" -ge 40 ]; then
			log -p w -t $tag "ADSP still offline after 20 s, starting it"
			echo start > "$r/state"
			waited=0
		fi
		sleep 0.5
		continue
	fi
	# The plain node; the -secure one only if it is missing (init.c).
	dev=/dev/fastrpc-adsp
	[ -e "$dev" ] || dev=/dev/fastrpc-adsp-secure
	if [ ! -e "$dev" ]; then
		sleep 0.5
		continue
	fi
	log -p i -t $tag "ADSP running, hexagonrpcd -f $dev -d adsp -s -R $tree"
	/vendor/bin/hexagonrpcd -f "$dev" -d adsp -s -R "$tree"
	log -p w -t $tag "hexagonrpcd exited ($?), waiting for the ADSP again"
	waited=0
	sleep 2
done
