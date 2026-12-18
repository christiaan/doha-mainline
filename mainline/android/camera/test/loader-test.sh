#!/bin/bash
# Run doha-camera.sh (doha_android#239) on the PC against a made-up phone:
# when does it load the modules, and when does its marker stay?
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/../../device/motorola/amogus_doha_mainline/rootdir/camera/doha-camera.sh
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
export R=$W/phone
MARKER=$R/data/vendor/doha_camera/loading
FAILS=$R/data/vendor/doha_camera/hal_failures
HAL=init.svc.vendor.camera.provider-libcamera
mkdir "$W/bin"
# -c: a user can't make device nodes. Times are cut short.
sed "s#/\(vendor/lib\|data/vendor\|sys/\|dev/\)#$R/\1#g; s/-c $(sed 's/[/&]/\\&/g' <<<"$R")/-e $(sed 's/[/&]/\\&/g' <<<"$R")/g; s/^WATCH=.*/WATCH=2/; s/wait_for 10/wait_for 1/; s/wait_for 5/wait_for 1/" "$SCRIPT" > "$W/script"

cat > "$W/bin/getprop" <<'S'
#!/bin/sh
cat "$R/props/$1" 2>/dev/null || echo
S
cat > "$W/bin/setprop" <<'S'
#!/bin/sh
echo "$2" > "$R/props/$1"
[ "$1=$2" != vendor.doha.camera.state=ready ] || [ -e "$R/no-hal" ] ||
	echo running > "$R/props/init.svc.vendor.camera.provider-libcamera"
S
cat > "$W/bin/insmod" <<'S'
#!/bin/sh
m=$(basename "$1" .ko)
[ -e "$R/data/vendor/doha_camera/loading" ] || echo "$m without marker" >> "$R/bad"
echo "$m" >> "$R/loaded"
[ "$m" = motorola-doha-camera ] || exit 0
mkdir -p "$R/sys/module/motorola_doha_camera/parameters" "$R/sys/class/video4linux/v4l-subdev0"
[ -e "$R/no-sensor" ] || mkdir -p "$R/sys/bus/i2c/drivers/s5k2x5/1-0010"
echo s5k2x5 > "$R/sys/class/video4linux/v4l-subdev0/name"
touch "$R/dev/media0"
S
cat > "$W/bin/fsync" <<'S'
#!/bin/sh
[ ! -e "$R/full" ]
S
chmod +x "$W"/bin/*

phone() {
	rm -rf "$R"
	mkdir -p "$R"/{props,dev,data/vendor/doha_camera,sys/kernel,vendor/lib/modules/doha-camera}
	echo 1 > "$R/props/persist.vendor.doha.camera"
	echo abcd > "$R/vendor/lib/modules/doha-camera/kernel-build-id"
	printf '\xab\xcd' > "$R/sys/kernel/notes"
	touch "$R/dev/video0" "$R/dev/video1"
}
# The next boot: /data stays
reboot() {
	rm -rf "$R/props" "$R/sys/module" "$R/loaded"
	mkdir "$R/props"
	echo 1 > "$R/props/persist.vendor.doha.camera"
}
run() { PATH=$W/bin:$PATH sh "$W/script" > "$W/log" 2>&1 || true; }
failed=0
# expect NAME STATE MARKER(yes/no) LOADED(yes/no)
expect() {
	local s m=no l=no
	s=$(cat "$R/props/vendor.doha.camera.state" 2>/dev/null || echo none)
	[ ! -e "$MARKER" ] || m=yes
	[ ! -e "$R/loaded" ] || l=yes
	if [ "$s $m $l" = "$2 $3 $4" ] && [ ! -e "$R/bad" ]; then echo "ok: $1"
	else echo "FAILED: $1: state $s, marker $m, loaded $l"; cat "$W/log"; failed=1; fi
}

phone; run; expect "works" ready no yes
phone; echo 0 > "$R/props/ro.boot.doha.camera"; run; expect "off on the command line" none no no
phone; echo 0 > "$R/props/persist.vendor.doha.camera"; run; expect "off by the property" none no no
phone; touch "$MARKER"; run; expect "last attempt hung" blocked yes no
phone; touch "$R/full"; run; expect "/data is full" failed no no
phone; echo xx > "$R/sys/kernel/notes"; run; expect "other kernel, hardware untouched" failed no no
phone; touch "$R/no-sensor"; run; expect "no sensor" failed yes yes
run; expect "no sensor, next boot (loaded check)" failed yes yes
# A HAL that stops in its first minute: tried again at the next boots, off
# from the third in a row on
phone; touch "$R/no-hal"; run; expect "the HAL doesn't start" failed no yes
crash() { (sleep 1.5; echo 1 > "$R/props/vendor.doha.camera.hal_restarted") & run; wait; }
phone; crash; expect "the HAL crashes" failed no yes
reboot; crash; expect "the HAL crashes, 2nd boot" failed no yes
reboot; run; expect "works at the 3rd boot" ready no yes
[ ! -e "$FAILS" ] || { echo "FAILED: count not reset"; failed=1; }
reboot; crash; reboot; crash; reboot; crash; expect "the HAL crashes at 3 boots in a row" failed yes yes
reboot; run; expect "after 3 crashes in a row" blocked yes no
[ ! -e "$FAILS" ] || { echo "FAILED: count left behind"; failed=1; }
phone; PATH=$W/bin:$PATH setsid sh "$W/script" > "$W/log" 2>&1 & p=$!
sleep 1.7; kill -TERM -- -$p; wait $p || true; expect "switched off while the HAL runs" ready no yes
exit $failed
