#!/bin/bash
# Builds vdec-dmabuf (static aarch64) in the cross compiler container
# (same one as ../callaudio/build.sh). Usage: build.sh [OUTDIR],
# default ~/doha/mainline/codec2-238. Also copies run.sh there.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-$HOME/doha/mainline/codec2-238}
mkdir -p "$out"
docker run --rm -u "$(id -u):$(id -g)" -v "$here:/src:ro" -v "$out:/out" doha-aarch64-cross:12 \
	aarch64-linux-gnu-gcc -O2 -Wall -Wextra -Werror -static -o /out/vdec-dmabuf /src/vdec-dmabuf.c
cp "$here/run.sh" "$out/"
file "$out/vdec-dmabuf"
