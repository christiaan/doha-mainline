#!/bin/bash
# Build Mesa freedreno for the mainline Android product: EGL + GLES
# (gallium freedreno, a6xx incl. the A610) and turnip (Vulkan), M5 of
# docs/mainline/ANDROID-USERSPACE.md (doha_android#180).
#
# Usage: mainline/android/mesa/build-mesa.sh
#
# Soong has no freedreno recipes: the generated Android.bp files in
# external/mesa3d only cover gfxstream and lavapipe. So this is Mesa's
# own Android flow (docs/android.rst): meson + the Android NDK, with
# -Dandroid-stub=true (link against stub liblog/libcutils/libsync/
# libhardware/libnativewindow, the real ones are on the device). The
# source is the tree's external/mesa3d (Mesa 26.1-devel, AOSP's pin),
# copied to $MOUT/src because meson's libdrm fallback writes
# into subprojects/. libdrm is linked in statically (meson wrap, pinned
# by its hash in subprojects/libdrm.wrap). 64-bit only: the product has
# no 32-bit ABI (ANDROID-USERSPACE.md section 12).
#
# Output: $MOUT/lib64/ with libEGL_mesa.so, libGLESv1_CM_mesa.so,
# libGLESv2_mesa.so, libgallium_dri.so, vulkan.freedreno.so
# (renamed and re-sonamed libvulkan_freedreno.so) and MESA_VERSION;
# mainline/android/build.sh sync copies them into the source tree as
# prebuilts. Log: $LOGDIR/mesa-build.log.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
TREE=${TREE:-$HOME/android/doha-24.0-mainline}
SRC=${MESA_SRC:-$TREE/external/mesa3d}
NDK=${NDK:-$HOME/android/ndk/android-ndk-r29}
MOUT=${MESA_OUT:-$HOME/android/doha-mesa-out}
LOGDIR=${LOGDIR:-$HOME/doha/mainline/logs}
# The NDK's newest API level (r29: 35). Android 17 is 37; nothing in
# Mesa's Android code is gated above 35 except the libui-based gralloc,
# which needs the platform build anyway.
API=${MESA_API:-35}
IMAGE=doha-mesa-build:2

die() { echo "build-mesa: $*" >&2; exit 1; }
[ -f "$SRC/meson.build" ] || die "no Mesa source at $SRC"
[ -x "$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/aarch64-linux-android$API-clang" ] ||
	die "no NDK with API $API at $NDK (android-ndk-r29-linux.zip from dl.google.com/android/repository)"

if ! docker image inspect "$IMAGE" > /dev/null 2>&1; then
	docker build -q -t "$IMAGE" - <<-'EOF' > /dev/null
	FROM debian:stable-slim
	RUN apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
	    --no-install-recommends meson ninja-build pkg-config bison flex \
	    python3-mako python3-yaml python3-packaging patchelf glslang-tools \
	    ca-certificates \
	    > /dev/null && rm -rf /var/lib/apt/lists/*
	EOF
fi

mkdir -p "$MOUT" "$LOGDIR"
rm -rf "$MOUT/build" "$MOUT/lib64"
# A plain copy (~0.5 GB): meson writes the libdrm wrap into subprojects/
# Keep meson's downloaded wraps (the libdrm tarball, pinned by hash in
# subprojects/libdrm.wrap) so a rebuild works offline.
rsync -a --delete --exclude=.git --exclude=/subprojects/packagecache \
	--exclude='/subprojects/libdrm-*' "$SRC/" "$MOUT/src/"
ver="$(cat "$SRC/VERSION") ($(git -C "$SRC" rev-parse --short=12 HEAD 2>/dev/null || echo unknown))"
# Our fixes on top of the tree's Mesa (mesa/patches/*.patch, -p1)
for p in "$HERE"/patches/*.patch; do
	[ -e "$p" ] || continue
	patch -s -p1 -d "$MOUT/src" < "$p" || die "$(basename "$p") doesn't apply"
	ver="$ver +$(basename "$p" .patch | cut -d- -f1)"
done

cat > "$MOUT/cross.ini" <<-EOF
[constants]
ndk = '/ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/'

[binaries]
ar = ndk / 'llvm-ar'
nm = ndk / 'llvm-nm'
c = [ndk / 'aarch64-linux-android$API-clang']
cpp = [ndk / 'aarch64-linux-android$API-clang++', '-fno-exceptions', '-fno-unwind-tables', '-fno-asynchronous-unwind-tables', '--start-no-unused-arguments', '-static-libstdc++', '--end-no-unused-arguments']
c_ld = 'lld'
cpp_ld = 'lld'
strip = ndk / 'llvm-strip'

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8'
endian = 'little'
EOF

log=$LOGDIR/mesa-build.log
echo "building Mesa $ver for API $API, log $log"
if ! docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp \
	-v "$NDK":/ndk:ro -v "$MOUT":/out "$IMAGE" bash -euc '
	cd /out/src
	meson setup /out/build --cross-file /out/cross.ini \
		-Dbuildtype=release -Db_ndebug=true -Dstrip=true \
		-Dplatforms=android -Dplatform-sdk-version='"$API"' \
		-Dandroid-stub=true -Dandroid-libbacktrace=disabled \
		-Dgallium-drivers=freedreno -Dvulkan-drivers=freedreno \
		-Dfreedreno-kmds=msm \
		-Degl=enabled -Dgles1=enabled -Dgles2=enabled -Dopengl=false \
		-Degl-lib-suffix=_mesa -Dgles-lib-suffix=_mesa \
		-Dglx=disabled -Dgbm=disabled -Dllvm=disabled \
		-Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=disabled \
		-Dxmlconfig=disabled -Dexpat=disabled \
		-Dallow-fallback-for=libdrm -Dlibdrm:default_library=static
	meson compile -C /out/build
	' > "$log" 2>&1; then
	grep -E 'ERROR|error:|FAILED' "$log" | head -20
	tail -5 "$log"
	die "build failed (log $log)"
fi

b=$MOUT/build
mkdir -p "$MOUT/lib64"
# Mesa 26 puts the GLES dispatch libraries under src/mesa/glapi and the
# gallium megadriver (all of GL + freedreno) in libgallium_dri.so; the
# EGL and GLES libraries link it by that soname.
for f in src/egl/libEGL_mesa.so src/mesa/glapi/es1api/libGLESv1_CM_mesa.so \
	src/mesa/glapi/es2api/libGLESv2_mesa.so src/gallium/targets/dri/libgallium_dri.so; do
	[ -f "$b/$f" ] || die "missing $f"
	cp -L "$b/$f" "$MOUT/lib64/"
done
# Android's Vulkan loader opens hw/vulkan.<ro.hardware.vulkan>.so and
# wants the SONAME to match the file name (docs/android.rst).
cp -L "$b/src/freedreno/vulkan/libvulkan_freedreno.so" "$MOUT/lib64/vulkan.freedreno.so"
docker run --rm --user "$(id -u):$(id -g)" -v "$MOUT":/out "$IMAGE" \
	patchelf --set-soname vulkan.freedreno.so /out/lib64/vulkan.freedreno.so
echo "$ver" > "$MOUT/lib64/MESA_VERSION"
(cd "$MOUT/lib64" && ls -l ./*.so && sha256sum ./*.so > SHA256SUMS)
echo "ok: Mesa $ver in $MOUT/lib64"
