#!/system/bin/sh
# Binds the USB gadget for the FunctionFS MTP/PTP modes (doha_android#254).
# Started by init.doha.rc once the config's function links are in place
# (sys.usb.config = ffsmtp, ffsptp, with or without ,adb).
#
# A FunctionFS function can only be bound to the UDC after its user has
# written the descriptors to ep0; the endpoints ep1..ep3 appear then. For
# MTP/PTP that user is MtpServer in the framework, which AOSP's stock HAL
# waits for with inotify. Here we poll ep3 (the last one) for up to 5 s.
# That wait proves little: UsbDeviceManager's constructor opens
# /dev/usb-ffs/{mtp,ptp}/ep0 and writes the MTP/PTP descriptors itself
# (nativeOpenControl), so ep1..ep3 exist as soon as UsbService runs, long
# before MtpServer gets the fd. It only shows that UsbService is alive,
# and binding right away is fine (same as AOSP).
#
# If MtpServer never shows up (e.g. no UsbService: FEATURE_USB_ACCESSORY
# missing), the mode can't work. Fall back to adb alone and set
# sys.usb.config back to adb, so the phone stays reachable.
G=/config/usb_gadget/g1
C=$G/configs/b.1

# "verify" mode (init.doha.rc's ncm actions, which write the UDC from init
# itself): only read the UDC back and log if the bind did not take.
if [ "$1" = verify ]; then
    if [ "$(cat $G/UDC 2>/dev/null)" != "$(getprop sys.usb.controller)" ]; then
        msg="UDC bind FAILED for $(getprop sys.usb.config): $G/UDC reads '$(cat $G/UDC 2>/dev/null)', want '$(getprop sys.usb.controller)'"
        log -p e -t doha_usb_bind "$msg"
        echo "doha_usb_bind: $msg" > /dev/kmsg 2>/dev/null
    fi
    exit 0
fi
case "$(getprop sys.usb.config)" in
ffsptp*) dir=ptp ;;
*) dir=mtp ;;
esac
cfg=$(getprop sys.usb.config)
ep=/dev/usb-ffs/$dir/ep3
i=0
while [ ! -e "$ep" ] && [ $i -lt 50 ]; do
    sleep 0.1
    i=$((i + 1))
done
if [ -e "$ep" ]; then
    # the config may have changed while waiting: don't bind a stale one
    if [ "$(getprop sys.usb.config)" = "$cfg" ]; then
        echo "$(getprop sys.usb.controller)" > $G/UDC
        # a failed write (busy, no such UDC) is not an error to sh: read
        # the UDC name back and say so, and only then claim the state
        if [ "$(cat $G/UDC 2>/dev/null)" = "$(getprop sys.usb.controller)" ]; then
            setprop sys.usb.state "$cfg"
            log -t doha_usb_bind "bound $cfg after $i x 100 ms"
        else
            msg="UDC bind FAILED for $cfg: $G/UDC reads '$(cat $G/UDC 2>/dev/null)', want '$(getprop sys.usb.controller)'"
            log -p e -t doha_usb_bind "$msg"
            echo "doha_usb_bind: $msg" > /dev/kmsg 2>/dev/null
        fi
    fi
    exit 0
fi
log -t doha_usb_bind "no $ep after 5 s (MtpServer not running?) for $cfg"
# Fall back to adb alone, whichever mode was asked for, so the phone stays
# reachable (p1215a: without UsbService this left adb off for ~25 min).
# Only vendor.usb.config=adb is set: the normal path (init.doha.rc's
# vendor.usb.config=adb action -> sys.usb.config=adb -> AOSP's adb action)
# then owns the UDC. This script used to link and bind adb by hand too,
# which made two writers of the UDC (the p1215b analysis found it dead
# code that could only race init). Switching away from the failed mode
# runs AOSP's "none" teardown (stop adbd, remove the links) first.
setprop vendor.usb.config adb
log -t doha_usb_bind "fell back to adb"
