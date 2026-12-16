#!/bin/bash
# Test for #238 blocker (a): can Venus' CAPTURE (and OUTPUT) queue import
# dma-bufs from /dev/dma_heap/system? Decodes short H.264 clips with
# vdec-dmabuf and compares the sha256 of the visible NV12 output with a
# software decode (ffmpeg) of the same clip.
#
#   run.sh gen [DIR]            host: make clips + reference sha256 (docker
#                               debian:12 with ffmpeg; clips stay out of git)
#   run.sh phone SERIAL [DIR]   adb: push, run both sizes, compare
#
# DIR defaults to ~/doha/mainline/codec2-238 (also holds vdec-dmabuf from
# build.sh). Clips: video only (no audio track), 30 frames, x264 main
# profile, no B-frames, 640x480 and 1280x720 (testsrc2).
# On the phone adb needs root (adb root works on the test builds), and
# /dev/video1 is root 0660 media (ueventd rule) so root is fine.
set -euo pipefail
dir_default=$HOME/doha/mainline/codec2-238
sizes="640x480 1280x720"

case "${1:-}" in
gen)
	dir=${2:-$dir_default}; mkdir -p "$dir/clips"
	docker run --rm -v "$dir/clips:/out" debian:12 sh -c '
		set -e
		apt-get update -qq && apt-get install -y -qq ffmpeg >/dev/null
		cd /out
		for s in '"$sizes"'; do
			ffmpeg -v error -y -f lavfi -i testsrc2=size=$s:rate=30 -frames:v 30 -an \
				-c:v libx264 -profile:v main -bf 0 -g 15 -pix_fmt yuv420p \
				-bsf:v h264_mp4toannexb -f h264 clip-$s.h264
			ffmpeg -v error -y -i clip-$s.h264 -pix_fmt nv12 -f rawvideo ref-$s.nv12
			sha256sum ref-$s.nv12 | cut -d" " -f1 > ref-$s.sha256
			rm ref-$s.nv12
		done'
	ls -l "$dir/clips"; cat "$dir"/clips/ref-*.sha256
	;;
phone)
	ser=${2:?serial}; dir=${3:-$dir_default}
	adb -s "$ser" push "$dir/vdec-dmabuf" "$dir"/clips/clip-*.h264 /data/local/tmp/ >/dev/null
	adb -s "$ser" shell chmod +x /data/local/tmp/vdec-dmabuf
	adb -s "$ser" shell 'ls -l /dev/dma_heap/ /dev/video*' || true
	rc=0
	for s in $sizes; do
		for mode in "" "-i"; do
			w=${s%x*}; h=${s#*x}
			out=$(adb -s "$ser" shell "cd /data/local/tmp && ./vdec-dmabuf $mode clip-$s.h264 $w $h" 2>&1) || true
			echo "== $s mode='${mode:-dmabuf in+out}'"; echo "$out" | tail -8
			got=$(echo "$out" | sed -n 's/^RESULT .*sha256=//p')
			want=$(cat "$dir/clips/ref-$s.sha256")
			if [ "$got" = "$want" ]; then echo "PASS $s $mode"; else echo "FAIL $s $mode (got '$got', want $want)"; rc=1; fi
		done
	done
	adb -s "$ser" shell dmesg 2>/dev/null | grep -i -E "venus|smmu|iommu|fault" | tail -10 || true
	exit $rc
	;;
*) sed -n 2,16p "$0"; exit 1;;
esac
