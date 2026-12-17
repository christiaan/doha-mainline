#!/system/bin/sh
# Front camera bring-up on the phone, one step at a time (#239,
# docs/mainline/CAMERA.md section 3.6). Run as root from the folder with
# the modules, media-ctl and v4l2-ctl, normally through camera-host.sh.
#
#   load        insert the drivers; nothing touches the camera hardware yet
#   cci         enable the CCI: first register access, sensor chip ID
#   camss       enable CAMSS: probes, still no register access
#   setup       links and formats
#   capture [N] N frames (default 5) into frames.raw: first CAMSS access
#   tpg CSID [VFE]  5 frames of the CSID's own test generator into
#               frames.raw, without a sensor (default VFE 0); run setup
#               again afterwards
#   state       clocks, power domains, regulators; reads no camera register
#   ctrl C=V    set a sensor control (exposure, analogue_gain, ...)
#
# Reboot instead of unloading these modules (docs/mainline/CAMERA.md 3.8).
cd "$(dirname "$0")" || exit 1

W=2880 H=2160 CODE=SGRBG10_1X10
DBG=/sys/kernel/debug

# In the kernel log, so that pstore shows the last step after a hang
say() { echo "== $*"; echo "doha-camera-step: $*" > /dev/kmsg; sync; }
die() { echo "FAILED: $*"; echo "doha-camera-step: FAILED: $*" > /dev/kmsg; exit 1; }
klog() { dmesg | tail -n 400 | grep -iE 'camss|cci|s5k2x5|csiphy|csid|ispif|vfe|doha_camera|arm-smmu|gdsc|doha-camera-step' | tail -n "${1:-25}"; }
loaded() { grep -q "^$1 " /proc/modules; }

mdev() {
	for m in /dev/media*; do
		if ./media-ctl -d "$m" -p 2>/dev/null | grep -q msm_csiphy2; then
			echo "$m"; return
		fi
	done
}
sensor() { ./media-ctl -d "$1" -p | sed -n 's/^- entity [0-9]*: \(s5k2x5 [^ ]*\) .*/\1/p'; }

case $1 in
load)
	grep -q "motorola,doha" /proc/device-tree/compatible || die "not doha"
	for m in v4l2-cci videobuf2-dma-sg i2c-qcom-cci qcom-camss s5k2x5; do
		n=$(echo "$m" | tr - _)
		loaded "$n" && continue
		say "insmod $m"
		insmod "./$m.ko" || die "insmod $m"
	done
	mount | grep -q " $DBG " || mount -t debugfs debugfs $DBG
	echo "ok: loaded, nothing enabled"
	;;
cci)
	loaded i2c_qcom_cci && loaded s5k2x5 || die "run load first"
	loaded motorola_doha_camera && die "already enabled"
	say "enable CCI (first register access)"
	insmod ./motorola-doha-camera.ko || die "insmod motorola-doha-camera"
	sleep 2
	klog
	dmesg | grep -q 's5k2x5.*chip ID 0x2185' || die "no chip ID"
	echo "ok: sensor answers"
	;;
camss)
	loaded motorola_doha_camera || die "run cci first"
	say "enable CAMSS (probe)"
	echo 1 > /sys/module/motorola_doha_camera/parameters/camss || die "enable CAMSS"
	sleep 2
	klog
	m=$(mdev)
	[ -n "$m" ] || die "no CAMSS media device"
	s=$(sensor "$m")
	[ -n "$s" ] || die "the sensor is not in the media graph"
	echo "ok: $m, $s"
	;;
setup)
	m=$(mdev); [ -n "$m" ] || die "run camss first"
	s=$(sensor "$m"); [ -n "$s" ] || die "no sensor"
	# RDI0 of VFE0 through PHY 2 and CSID 2, the path of #127
	say "media graph"
	./media-ctl -d "$m" -r || die "reset links"
	./media-ctl -d "$m" -l "'msm_csiphy2':1->'msm_csid2':0[1]" || die "link csiphy2"
	./media-ctl -d "$m" -l "'msm_csid2':1->'msm_ispif0':0[1]" || die "link csid2"
	./media-ctl -d "$m" -l "'msm_ispif0':1->'msm_vfe0_rdi0':0[1]" || die "link ispif0"
	for p in "'$s':0" "'msm_csiphy2':0" "'msm_csiphy2':1" "'msm_csid2':0" \
		"'msm_csid2':1" "'msm_ispif0':0" "'msm_ispif0':1" "'msm_vfe0_rdi0':0"; do
		./media-ctl -d "$m" -V "$p[fmt:$CODE/${W}x$H field:none]" || die "format $p"
	done
	./media-ctl -d "$m" -p | grep -E '^- entity.*(s5k2x5|csiphy2|csid2|ispif0|vfe0_rdi0|vfe0_video0)|ENABLED' |
		grep -v IMMUTABLE
	echo "ok: graph set"
	;;
capture)
	n=${2:-5}
	m=$(mdev); [ -n "$m" ] || die "run camss first"
	v=$(./media-ctl -d "$m" -e msm_vfe0_video0)
	[ -c "$v" ] || die "no video node"
	rm -f frames.raw
	say "set format on $v"
	./v4l2-ctl -d "$v" --set-fmt-video="width=$W,height=$H,pixelformat=pgAA" || die "format"
	./v4l2-ctl -d "$v" --get-fmt-video
	say "stream $n frames (powers the pipeline: first CAMSS access)"
	timeout 30 ./v4l2-ctl -d "$v" --stream-mmap=4 --stream-count="$n" \
		--stream-to=frames.raw --verbose 2>&1 | tail -n 25
	say "stream ended"
	klog 30
	size=$(stat -c %s frames.raw 2>/dev/null || echo 0)
	[ "$size" = $((n * W * H * 5 / 4)) ] || die "frames.raw is $size bytes, expected $((n * W * H * 5 / 4))"
	echo "ok: $n frames"
	;;
tpg)
	c=$2 f=${3:-0} w=1920 h=1080 n=5
	case $c$f in [0-3][01]) ;; *) die "usage: tpg CSID(0-3) [VFE(0-1)]" ;; esac
	m=$(mdev); [ -n "$m" ] || die "run camss first"
	say "test generator: CSID$c to VFE$f"
	./media-ctl -d "$m" -r || die "reset links"
	./media-ctl -d "$m" -l "'msm_csid$c':1->'msm_ispif0':0[1]" || die "link csid$c"
	./media-ctl -d "$m" -l "'msm_ispif0':1->'msm_vfe${f}_rdi0':0[1]" || die "link ispif0"
	s=$(./media-ctl -d "$m" -e "msm_csid$c")
	# 1: each byte of a line is one more than the one before it
	./v4l2-ctl -d "$s" -c test_pattern=1 || die "test pattern"
	for p in "'msm_csid$c':1" "'msm_ispif0':0" "'msm_ispif0':1" "'msm_vfe${f}_rdi0':0"; do
		./media-ctl -d "$m" -V "$p[fmt:$CODE/${w}x$h field:none]" || die "format $p"
	done
	v=$(./media-ctl -d "$m" -e "msm_vfe${f}_video0")
	rm -f frames.raw
	./v4l2-ctl -d "$v" --set-fmt-video="width=$w,height=$h,pixelformat=pgAA" || die "format"
	timeout 30 ./v4l2-ctl -d "$v" --stream-mmap=4 --stream-count=$n \
		--stream-to=frames.raw --verbose 2>&1 | tail -n 12
	say "stream ended"
	./v4l2-ctl -d "$s" -c test_pattern=0
	klog 10
	size=$(stat -c %s frames.raw 2>/dev/null || echo 0)
	[ "$size" = $((n * w * h * 5 / 4)) ] || die "frames.raw is $size bytes, expected $((n * w * h * 5 / 4))"
	echo "ok: $n frames"
	;;
ctrl)
	m=$(mdev); [ -n "$m" ] || die "run camss first"
	v=$(./media-ctl -d "$m" -e "$(sensor "$m")")
	[ -n "$2" ] && { ./v4l2-ctl -d "$v" -c "$2" || die "control $2"; }
	./v4l2-ctl -d "$v" -L
	;;
state)
	mount | grep -q " $DBG " || mount -t debugfs debugfs $DBG
	grep -E 'camss|csi|camera' $DBG/clk/clk_summary | awk '{print $1,$2,$3,$5}'
	grep -A3 -E 'camss|^cx|vddcx' $DBG/pm_genpd/pm_genpd_summary
	grep -A2 -E 'cam_front| l12 | l18 ' $DBG/regulator/regulator_summary
	;;
*)
	sed -n '2,19s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
