#!/vendor/bin/sh
# Wall clock across reboots (doha_android#201). The PM6125 RTC is
# read-only for Linux (rtc-pm8xxx without an nvmem offset cell, and the
# owner ruled out PMIC/SDAM writes), so after every boot the clock reads
# 1970 + the RTC's count since PMIC power-on. Here the difference is kept
# in a file instead: offset = wall clock - RTC seconds.
#
# Usage: doha_rtc.sh restore | save | loop
#   restore  post-fs-data: set the clock to RTC + offset
#   save     write the offset now (also on shutdown)
#   loop     save whenever Android has changed the time (NITZ, NTP, user)
#
# File: <offset> <rtc at save> <wall at save>. The wall time is a lower
# bound: if the RTC count went backwards the PMIC lost power since the
# save, the offset is useless, and the clock is set to the saved wall time
# (about when the phone was last on). Nothing earlier than the build date
# (ro.vendor.build.date.utc: a vendor property, so a vendor domain may
# always read it, #231) is ever saved or restored. A missing, empty or
# garbled file counts as "no saved offset".
#
# Races: writes go to a unique temp file, are synced, then mv'd over the
# file (atomic), so a reader never sees a half-written file and two
# writers at worst replace each other with equally valid content. init.rc
# also stops the loop service before the shutdown save.
# DOHA_RTC_FILE / DOHA_RTC_SYSFS / DOHA_RTC_MIN override paths for tests.
F=${DOHA_RTC_FILE:-/data/vendor/doha/rtc_offset}
DIR=${F%/*}
RTC=${DOHA_RTC_SYSFS:-/sys/class/rtc/rtc0/since_epoch}
MIN=${DOHA_RTC_MIN:-$(getprop ro.vendor.build.date.utc)}
[ -n "$MIN" ] || MIN=0

rtc() { read r < "$RTC" 2> /dev/null && echo "$r"; }
log() { echo "doha_rtc: $*" > /dev/kmsg 2> /dev/null; }

# isnum VALUE [-]: non-empty digit string (a leading '-' only with "-").
isnum() {
    case "$1" in
    -) return 1 ;;
    -*) [ "$2" = - ] || return 1; v=${1#-} ;;
    *) v=$1 ;;
    esac
    case "$v" in
    ''|*[!0-9]*) return 1 ;;
    esac
    return 0
}

# load: read and validate the file into so/sr/sw; 1 if absent or invalid.
load() {
    [ -r "$F" ] || return 1
    so=; sr=; sw=
    read so sr sw < "$F" 2> /dev/null
    if isnum "$so" - && isnum "$sr" && isnum "$sw"; then return 0; fi
    log "bad offset file, ignored"
    return 1
}

save() {
    r=$(rtc); [ -n "$r" ] || return 1
    isnum "$r" || return 1
    w=$(date +%s)
    [ "$w" -ge "$MIN" ] || return 1
    o=$((w - r))
    if load; then
        d=$((o - so)); [ "$d" -lt 0 ] && d=$((-d))
        [ "$d" -le 2 ] && return 0
    fi
    mkdir -p "$DIR"
    t="$F.tmp.$$"
    rm -f "$F".tmp.* 2> /dev/null
    echo "$o $r $w" > "$t" && sync && mv -f "$t" "$F" || rm -f "$t"
}

case "$1" in
restore)
    mkdir -p "$DIR"
    load || { log "no saved offset"; exit 0; }
    r=$(rtc); [ -n "$r" ] || exit 1
    isnum "$r" || exit 1
    if [ "$r" -ge "$sr" ]; then t=$((r + so)); else t=$sw; log "RTC restarted"; fi
    [ "$t" -ge "$MIN" ] || { log "saved time $t before build date, ignored"; exit 0; }
    date -u -s "@$t" > /dev/null && log "clock set to $t"
    ;;
save)
    save
    ;;
loop)
    while :; do
        save
        sleep 30
    done
    ;;
esac
