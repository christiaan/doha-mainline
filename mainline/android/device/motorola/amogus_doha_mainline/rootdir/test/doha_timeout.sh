#!/system/bin/sh
# Bring-up safety net timer (doha_android#212, M1 #170). Usage:
# doha_timeout.sh <seconds>. Reboots (reason doha-timeout) once <seconds>
# of CLOCK_BOOTTIME have passed.
#
# A plain "sleep" uses CLOCK_MONOTONIC, which stops in s2idle, so a phone
# that suspended with nothing to wake it never reached the reboot (#195).
# Here /proc/uptime (CLOCK_BOOTTIME) gives the deadline, the PMIC RTC
# alarm (wakealarm, relative "+N" so the RTC's offset-based time from
# #201 doesn't matter) wakes the phone at the deadline, and the script
# waits for that alarm by reading /dev/rtc0: the read returns from the
# alarm interrupt, so the script runs as soon as tasks thaw after the
# wake and takes a kernel wakelock before Android can suspend again. A
# polling "sleep" would still have most of its (monotonic) time left and
# miss that window.
#
# Before rebooting it runs doha_return.sh, which wipes userdata (#215). If
# the phone is still up 180 s later, it resets it with sysrq (#231).
#
# Stopped by debug.doha.timeout_stop=1: init disarms the alarm and stops
# the service (init.doha.rc).
RTC=/sys/class/rtc/rtc0/wakealarm
DEV=/dev/rtc0
T=$1
[ -n "$T" ] || exit 1

now() { read up _ < /proc/uptime; echo "${up%.*}"; }
hold() { echo doha_timeout > /sys/power/wake_lock 2> /dev/null; }
release() { echo doha_timeout > /sys/power/wake_unlock 2> /dev/null; }
arm() {
    echo 0 > $RTC 2> /dev/null
    a=$1; [ $a -lt 2 ] && a=2
    echo "+$a" > $RTC 2> /dev/null && [ -n "$(cat $RTC 2> /dev/null)" ]
}

end=$(( $(now) + T ))
while :; do
    left=$(( end - $(now) ))
    if [ $left -le 0 ]; then
        hold
        echo 0 > $RTC 2> /dev/null
        # Wipe userdata first so LineageOS boots (#215), then reboot.
        {
            sh /vendor/bin/doha_return.sh doha-timeout ||
                setprop sys.powerctl reboot,doha-timeout-noreturn
        } &
        # Both need a working init. If it is stuck, or refuses the reboot
        # (#231: the first enforcing boots), the hardware watchdog doesn't
        # help, since watchdogd goes on feeding it. So reset the phone
        # through the kernel. A normal shutdown kills this script first.
        sleep 180
        echo "doha_timeout: no reboot 180 s after the deadline, resetting" > /dev/kmsg
        echo b > /proc/sysrq-trigger
        exit 1
    fi
    release
    # Wait for the alarm interrupt; fall back to polling if the RTC alarm
    # or /dev/rtc0 is unusable (then only an awake phone reboots in time).
    if arm $left && [ -c $DEV ] &&
            dd if=$DEV of=/dev/null bs=8 count=1 2> /dev/null; then
        hold
    else
        sleep 5
    fi
done
