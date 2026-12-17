#!/bin/bash
# Build the doha (Moto G8 Plus) mainline kernel and boot images.
# Forgejo #87, docs/mainline/FIRST-BOOT.md (boot 1), docs/mainline/BOOT2.md,
# docs/mainline/INTERCONNECT.md (boot 3), docs/mainline/BOOT4.md (boot 4),
# docs/mainline/BOOT5.md (boot 5).
#
# Usage: mainline/build.sh [config|kernel|camera|panels|initramfs|bootimg|all]
#
# camera rebuilds only the camera modules, for an image whose kernel came
# from this KOUT: "kernel" would link a new kernel that they no longer match.
#
# NAME picks the image: $OUTDIR/$NAME.img, with its intermediate files in
# $OUTDIR/$NAME/. The default is boot-mainline-7: boot 6 (boot 5 plus the
# fixes that get past Motorola's bootloader, docs/mainline/BOOT6.md) with
# its small errors fixed (#157, built and tested as boot6-157).
# The names of boots 1-6 (boot-mainline, boot-mainline-2 ... -6) are
# refused, so those images and their intermediate files are left alone.
#
# initramfs runs mainline/firmware/stage-firmware.sh into $FWDIR (blobs
# from the vendor tree and the phone's modem partition backup, never in
# git) and adds them to the cpio. NO_FIRMWARE=1 builds without them; the
# stage script's own variables (FW_DSP, MODEM_IMG, ...) pass through.
# With the modem (FW_MODEM=1, the default) it also builds rmtfs,
# tqftpserv and qrtr-lookup (mainline/userspace/build-userspace.sh, in
# $KOUT/doha-userspace) and adds them to /bin; the ramdisk then holds the
# test unit's EFS copies (IMEI): never publish such an image
# (docs/mainline/MODEM.md). With the sensors (FW_SENSORS=1, default with
# FW_DSP=1) it adds hexagonrpcd, ssc-list, ssc-stream and qrtr-lookup, and the
# ramdisk holds the test unit's sensor registry (docs/mainline/SENSORS.md).
# Unless NO_FIRMWARE=1 it also adds tinymix, tinyplay, tinycap,
# tinypcminfo and a quiet test tone (userspace/tone.py) for the init's
# speaker test (docs/mainline/AUDIO.md).
# bootimg also writes $NAME-fb.img: the same kernel with msm.modeset=0,
# i.e. no DRM driver and the bootloader framebuffer as console.
#
# ANDROID=1 also merges config-android.fragment (what Android's userspace
# needs, M1 #170) for the kernel that mainline/android/build.sh packs; use
# its own KOUT (~/android/doha-mainline-kernel-out-m1). Without it the
# kernel is the test-init one, as for boots 1-7.
#
# Needs: the mainline checkout with mainline/patches applied
# (KSRC), and an AOSP tree for clang, flex/bison, mkbootimg (AOSP); with
# ANDROID=1 also its rustc 1.91.1 and bindgen (RUSTC, BINDGEN).
# Logs go to $LOGDIR; only tails are printed.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
KSRC=${KSRC:-$HOME/android/doha-mainline-kernel}
KOUT=${KOUT:-$HOME/android/doha-mainline-kernel-out}
AOSP=${AOSP:-$HOME/android/doha-24.0}
OUTDIR=${OUTDIR:-$HOME/doha/mainline}
LOGDIR=${LOGDIR:-$OUTDIR/logs}
NAME=${NAME:-boot-mainline-7}
FWDIR=${FWDIR:-$KOUT/doha-firmware}
case $NAME in boot-mainline|boot-mainline-2|boot-mainline-3|boot-mainline-4|boot-mainline-5|boot-mainline-6)
	echo "refusing to overwrite an earlier boot image (NAME=$NAME)"; exit 1 ;;
esac
# Appended to cmdline-doha.txt. separate_gpu_kms=1: the display does not
# wait for (or fail with) the GPU.
CMDLINE_EXTRA=${CMDLINE_EXTRA-msm.separate_gpu_kms=1}
RAMDISK=initramfs-doha.cpio.xz
CLANG=${CLANG:-$AOSP/prebuilts/clang/host/linux-x86/clang-r596125}
BT=$AOSP/prebuilts/build-tools
# Binder is Rust-only in 7.4 (config-android.fragment): rustc >= 1.85 with
# rust-src and bindgen >= 0.71.1, both from the AOSP tree.
RUSTC=${RUSTC:-$AOSP/prebuilts/rust-toolchain/linux-x86/1.91.1/bin/rustc}
BINDGEN=${BINDGEN:-$AOSP/prebuilts/clang-tools/linux-x86/bin/bindgen}
FRAGMENTS=("$HERE/config-doha.fragment")
[ "${ANDROID:-0}" = 1 ] && FRAGMENTS+=("$HERE/config-android.fragment")

export PATH=$CLANG/bin:$BT/linux-x86/bin:$PATH
export BISON_PKGDATADIR=$BT/common/bison
export M4=$BT/linux-x86/bin/m4
MAKE=(make -C "$KSRC" O="$KOUT" ARCH=arm64 LLVM=1 RUSTC="$RUSTC" BINDGEN="$BINDGEN" -j"$(nproc)")

mkdir -p "$KOUT" "$OUTDIR" "$LOGDIR"

run() { # name, command...
	local name=$1; shift
	if ! "$@" > "$LOGDIR/$name.log" 2>&1; then
		tail -30 "$LOGDIR/$name.log"
		echo "FAILED: $name (log $LOGDIR/$name.log)"
		exit 1
	fi
	echo "ok: $name"
}

do_config() {
	run defconfig "${MAKE[@]}" defconfig
	run merge env -C "$KOUT" "$KSRC/scripts/kconfig/merge_config.sh" -m \
		-O "$KOUT" "$KOUT/.config" "${FRAGMENTS[@]}"
	run olddefconfig "${MAKE[@]}" olddefconfig
	# Report fragment lines that did not end up in .config (the last
	# fragment wins, as in merge_config.sh; "# CONFIG_X is not set" = n)
	cat "${FRAGMENTS[@]}" | sed -E 's/^# (CONFIG_[A-Za-z0-9_]+) is not set$/\1=n/' | grep -E '^CONFIG_' | tac | awk -F= '!seen[$1]++' | while IFS= read -r l; do
		sym=${l%%=*}; val=${l#*=}
		if [ "$val" = n ]; then
			grep -q "^$sym=" "$KOUT/.config" && echo "config: $sym still set"
		else
			grep -qx "$sym=$val" "$KOUT/.config" || echo "config: wanted $l, got: $(grep "^$sym=\|# $sym " "$KOUT/.config" || echo missing)"
		fi
	done || true
	# Without rustc/bindgen olddefconfig silently drops RUST and with it
	# binder; Android can't boot without it, so stop here.
	if [ "${ANDROID:-0}" = 1 ] && ! grep -qx 'CONFIG_ANDROID_BINDER_IPC_RUST=y' "$KOUT/.config"; then
		echo "FAILED: no Rust binder in .config (RUSTC=$RUSTC BINDGEN=$BINDGEN)"
		exit 1
	fi
}

do_kernel() {
	run kernel "${MAKE[@]}" Image.gz qcom/sm6125-motorola-doha.dtb
	grep -n -i 'warning' "$LOGDIR/kernel.log" | grep -i 'doha' || echo "no doha warnings"
	# The PMI632 charger is a module (#153): the init loads it in
	# doha.chgtest runs, after its register dump. A single-module build
	# needs vmlinux, so after the kernel.
	if grep -qx 'CONFIG_CHARGER_QCOM_PMI632=m' "$KOUT/.config"; then
		run module "${MAKE[@]}" drivers/power/supply/qcom_pmi632_charger.ko
	fi
	if grep -qx 'CONFIG_QCOM_MOTOROLA_DOHA_CAMERA=m' "$KOUT/.config"; then
		do_camera
	fi
}

# The camera (#239) is modules only, pushed to the phone by hand and
# loaded by mainline/camera/camera-phone.sh; no image has them. The kernel's
# build ID goes with them, so that camera-host.sh can tell whether they fit:
# the release string is the same for every build.
do_camera() {
	local m mods out=$KOUT/doha-camera-modules
	mapfile -t mods < <(grep -v '^#' "$HERE/camera/modules.txt")
	run camera-modules "${MAKE[@]}" "${mods[@]}"
	grep -n -i 'warning' "$LOGDIR/camera-modules.log" || echo "no camera module warnings"
	rm -rf "$out"
	mkdir -p "$out"
	for m in "${mods[@]}"; do
		"$CLANG/bin/llvm-strip" --strip-debug -o "$out/${m##*/}" "$KOUT/$m"
	done
	"$CLANG/bin/llvm-readelf" -n "$KOUT/vmlinux" | sed -n 's/.*Build ID: //p' > "$out/kernel-build-id"
	[ -s "$out/kernel-build-id" ] || { echo "FAILED: no build ID in $KOUT/vmlinux"; exit 1; }
	echo "camera modules in $out"
}

# W=1 compile test of our own C files (panels, SM6125 interconnect,
# touchscreens, variant selector, PMI632 LCDB, doha sound card, TA test,
# PMI632 charger and the ADC5 channel it needs)
do_panels() {
	run panels "${MAKE[@]}" W=1 \
		drivers/gpu/drm/panel/panel-motorola-doha-ft8719.o \
		drivers/gpu/drm/panel/panel-motorola-doha-hx83112a.o \
		drivers/interconnect/qcom/sm6125.o \
		drivers/input/touchscreen/focaltech_ft8719.o \
		drivers/input/touchscreen/himax_hx83112a.o \
		drivers/soc/qcom/motorola-doha-variant.o \
		drivers/regulator/qcom-lcdb-regulator.o \
		sound/soc/qcom/motorola-doha.o \
		drivers/firmware/qcom/doha_ta_test.o \
		drivers/power/supply/qcom_pmi632_charger.o \
		drivers/iio/adc/qcom-spmi-adc5.o
	grep -n -i 'warning' "$LOGDIR/panels.log" || echo "no W=1 warnings"
}

do_initramfs() {
	local d=$KOUT/doha-initramfs
	rm -rf "$d"; mkdir -p "$d"
	clang --target=aarch64-linux-gnu -static -nostdlib -fno-stack-protector \
		-Os -Wall -include "$KSRC/tools/include/nolibc/nolibc.h" \
		-I "$KOUT/usr/include" -fuse-ld=lld -o "$d/init" "$HERE/initramfs/init.c" \
		> "$LOGDIR/init.log" 2>&1 || { cat "$LOGDIR/init.log"; exit 1; }
	grep -i warning "$LOGDIR/init.log" || true
	llvm-strip "$d/init"
	sed "s|@INIT@|$d/init|" "$HERE/initramfs/initramfs.list" > "$d/list"
	# #153: the charger module for doha.chgtest (debug info stripped)
	local ko=$KOUT/drivers/power/supply/qcom_pmi632_charger.ko
	if grep -qx 'CONFIG_CHARGER_QCOM_PMI632=m' "$KOUT/.config"; then
		[ -f "$ko" ] || { echo "missing $ko (run build.sh kernel)"; exit 1; }
		llvm-strip --strip-debug -o "$d/qcom_pmi632_charger.ko" "$ko"
		printf 'dir /lib 0755 0 0\ndir /lib/modules 0755 0 0\nfile /lib/modules/qcom_pmi632_charger.ko %s 0644 0 0\n' \
			"$d/qcom_pmi632_charger.ko" >> "$d/list"
	fi
	if [ "${NO_FIRMWARE:-0}" != 1 ]; then
		run firmware "$HERE/firmware/stage-firmware.sh" "$FWDIR"
		tail -1 "$LOGDIR/firmware.log"
		cat "$FWDIR/cpio.list" >> "$d/list"
		# same defaults as stage-firmware.sh
		local modem=${FW_MODEM:-1} sensors=${FW_SENSORS:-${FW_DSP:-1}}
		[ "${FW_DSP:-1}" = 1 ] || sensors=0
		# the userspace helpers; tinyalsa and a test tone for the
		# speaker test (#155) in every image with firmware
		local u=$KOUT/doha-userspace bins="qrtr-lookup tinymix tinyplay tinycap tinypcminfo"
		[ "$modem" = 1 ] && bins="$bins rmtfs tqftpserv"
		[ "$sensors" = 1 ] && bins="$bins hexagonrpcd ssc-list ssc-stream"
		run userspace "$HERE/userspace/build-userspace.sh" "$u"
		{
			echo "dir /bin 0755 0 0"
			for f in $bins; do
				echo "file /bin/$f $u/$f 0755 0 0"
			done
			python3 "$HERE/userspace/tone.py" "$u/tone.wav"
			grep -qx "dir /usr/share 0755 0 0" "$FWDIR/cpio.list" ||
				printf 'dir /usr 0755 0 0\ndir /usr/share 0755 0 0\n'
			echo "dir /usr/share/sounds 0755 0 0"
			echo "file /usr/share/sounds/tone.wav $u/tone.wav 0644 0 0"
			if [ "$modem" = 1 ]; then
				# tqftpserv's /readwrite/ files (kept in RAM only)
				echo "dir /var 0755 0 0"
				echo "dir /var/lib 0755 0 0"
				echo "dir /var/lib/tqftpserv 0700 0 0"
			fi
		} >> "$d/list"
	fi
	cc -O2 -o "$d/gen_init_cpio" "$KSRC/scripts/gen_init_cpio.c"
	mkdir -p "$OUTDIR/$NAME"
	# xz (CONFIG_RD_XZ; the kernel's decoder wants crc32): the firmware
	# makes the ramdisk ~18 MB, gzip -9 would give ~9 MB, xz ~5 MB.
	"$d/gen_init_cpio" "$d/list" > "$d/initramfs.cpio"
	xz --check=crc32 --lzma2=preset=9e,dict=32MiB -T1 -c "$d/initramfs.cpio" \
		> "$OUTDIR/$NAME/$RAMDISK"
	echo "ok: initramfs $(stat -c %s "$d/initramfs.cpio") bytes, $RAMDISK $(stat -c %s "$OUTDIR/$NAME/$RAMDISK") bytes"
}

do_bootimg() {
	local img=$KOUT/arch/arm64/boot/Image.gz
	local dtb=$KOUT/arch/arm64/boot/dts/qcom/sm6125-motorola-doha.dtb
	local d=$OUTDIR/$NAME
	mkdir -p "$d"
	cat "$img" "$dtb" > "$d/Image.gz-dtb"
	cp "$dtb" "$d/"
	local cmdline
	cmdline="$(cat "$HERE/cmdline-doha.txt")${CMDLINE_EXTRA:+ $CMDLINE_EXTRA}"
	mkimg "$d" "$cmdline" "$OUTDIR/$NAME.img"
	mkimg "$d" "$cmdline msm.modeset=0" "$OUTDIR/$NAME-fb.img"
	(cd "$OUTDIR" && sha256sum "$NAME.img" "$NAME-fb.img" | tee "$NAME.sha256")
	# doha's boot_a/boot_b are 64 MiB (GPT, docs/mainline/BOOT5.md)
	for f in "$NAME.img" "$NAME-fb.img"; do
		local sz; sz=$(stat -c %s "$OUTDIR/$f")
		echo "$f: $sz bytes ($((sz * 100 / (64 << 20)))% of the 64 MiB boot partition)"
		[ "$sz" -le $((64 << 20)) ] || { echo "$f does not fit the boot partition"; exit 1; }
	done
}

mkimg() { # dir, cmdline, output
	python3 "$AOSP/system/tools/mkbootimg/mkbootimg.py" \
		--header_version 2 --pagesize 4096 --base 0x00000000 \
		--kernel_offset 0x00008000 --ramdisk_offset 0x01000000 \
		--tags_offset 0x00000100 --dtb_offset 0x01f00000 \
		--os_version 17.0.0 --os_patch_level 2026-11 \
		--kernel "$1/Image.gz-dtb" \
		--ramdisk "$1/$RAMDISK" \
		--dtb "$1/sm6125-motorola-doha.dtb" \
		--cmdline "$2" \
		--output "$3"
}

case ${1:-all} in
config) do_config ;;
kernel) do_kernel ;;
camera) do_camera ;;
panels) do_panels ;;
headers) run headers "${MAKE[@]}" headers ;;
initramfs) do_initramfs ;;
bootimg) do_bootimg ;;
all) do_config; do_kernel; do_panels; run headers "${MAKE[@]}" headers; do_initramfs; do_bootimg ;;
*) echo "usage: $0 [config|kernel|panels|headers|initramfs|bootimg|all]"; exit 2 ;;
esac
