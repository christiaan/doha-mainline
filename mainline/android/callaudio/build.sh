#!/bin/bash
# Builds voice-hold (static aarch64, for call-audio.sh) in the cross
# compiler container. Usage: build.sh [OUTDIR], default ~/doha/mainline/android/callaudio
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-$HOME/doha/mainline/android/callaudio}
mkdir -p "$out"
docker run --rm -u "$(id -u):$(id -g)" -v "$here:/src:ro" -v "$out:/out" doha-aarch64-cross:12 \
	aarch64-linux-gnu-gcc -O2 -Wall -Wextra -Werror -static -o /out/voice-hold /src/voice-hold.c
cp "$here/call-audio.sh" "$out/"
file "$out/voice-hold"
