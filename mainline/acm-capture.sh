#!/bin/bash
# Wait for the mainline test init's ACM port and copy it to $1 for $2 s
# (default 150). The host user isn't in dialout, so the port is read
# through Docker (docs/mainline/BOOT6.md). Start it before fastboot boot.
out=$1; secs=${2:-150}
for i in $(seq 1 120); do [ -e /dev/ttyACM0 ] && break; sleep 1; done
[ -e /dev/ttyACM0 ] || { echo "no /dev/ttyACM0 after 120 s" > "$out"; exit 1; }
timeout "$secs" docker run --rm --device /dev/ttyACM0 debian:stable-slim \
	sh -c 'stty -F /dev/ttyACM0 raw -echo 2>/dev/null; cat /dev/ttyACM0' > "$out" 2>&1
echo "capture ended ($(wc -l < "$out") lines)" >&2
