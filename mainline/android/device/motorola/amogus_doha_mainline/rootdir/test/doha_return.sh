#!/system/bin/sh
# Return to LineageOS (slot A) from a mainline test image (doha_android#215).
# Usage: doha_return.sh [reason]  (default reason doha-return).
#
# LineageOS hangs on its boot animation over the /data that mainline
# Android leaves, and then needs the owner's hands for "fastboot erase
# userdata". Both sides are f2fs, but mainline mounts it with
# fileencryption=aes-256-xts v2 and checkpoint=fs and has written its own
# keys and layout; LineageOS can mount it yet can't use it. Zeroing the
# first 64 MiB of userdata destroys both f2fs superblocks (blocks 0 and 1),
# the checkpoint packs and the start of the metadata area, so the next
# boot sees no filesystem and its "formattable" fstab flag makes vold
# format it, as after "fastboot erase userdata". /metadata is left alone,
# as fastboot does: neither fstab uses metadata_encryption, and mainline
# keeps nothing in /metadata that LineageOS reads.
# A plain reboot follows (not "reboot bootloader"), so pstore keeps the
# console log of this mainline boot.
# Messages go to /dev/kmsg so they land in pstore; a failed wipe also
# changes the reboot reason ("-nowipe"), so the cause of a following
# LineageOS hang is visible.
REASON="${1:-doha-return}"
msg() { echo "doha_return: $*" > /dev/kmsg 2> /dev/null; log -t doha_return "$*"; }
# Non-zero bytes left in blocks 0-1 of userdata, or "unreadable" when the
# O_DIRECT readback doesn't return all 8192 bytes (a failed read must not
# pass as a clean wipe).
leftover() {
    n=$(dd if="$UD" iflag=direct bs=4096 count=2 2> /dev/null | wc -c)
    if [ "$n" != 8192 ]; then echo unreadable; return; fi
    dd if="$UD" iflag=direct bs=4096 count=2 2> /dev/null | tr -d '\000' | wc -c
}
# Only ever wipe from a mainline test boot on slot B: LineageOS (slot A)
# must never run this, it would lose its /data.
if [ "$(getprop ro.boot.slot_suffix)" != _b ]; then
    msg "not on slot _b, refusing to wipe or reboot"
    exit 1
fi
UD=/dev/block/by-name/userdata
[ -b "$UD" ] || UD=/dev/block/bootdevice/by-name/userdata
echo doha_return > /sys/power/wake_lock 2> /dev/null
sync
if [ -b "$UD" ]; then
    # p1221w (2026-12-18): LineageOS once hung on its boot animation after
    # a return, with no "wiped" line kept. The wipe writes under a mounted
    # f2fs that is still being written to; f2fs can rewrite its superblock
    # (checkpoint, unmount) after the zeroes, and a surviving superblock
    # means mainline's /data is mounted again. So stop zygote (the framework), try
    # to unmount /data first (best effort: the dd runs either way), and
    # check afterwards with O_DIRECT reads that the superblock is gone.
    stop zygote 2> /dev/null
    sync
    if umount /data 2> /dev/null; then
        msg "unmounted /data"
    else
        msg "umount /data failed, wiping under the mounted filesystem"
    fi
    if err=$(dd if=/dev/zero of="$UD" bs=1M count=64 conv=fsync 2>&1); then
        msg "wiped the first 64 MiB of $UD"
        # f2fs superblock magic 0xF2F52010 sits at byte 1024 of block 0
        # and of block 1 (4 KiB blocks).
        left=$(leftover)
        if [ "$left" != 0 ]; then
            msg "userdata still has data in blocks 0-1 after the wipe ($left bytes), wiping again"
            dd if=/dev/zero of="$UD" bs=1M count=64 conv=fsync 2> /dev/null
            left=$(leftover)
            if [ "$left" != 0 ]; then
                msg "wipe did not stick ($left bytes left in blocks 0-1)"
                REASON="$REASON-nowipe"
            fi
        fi
    else
        msg "wipe of $UD failed: $err"
        REASON="$REASON-nowipe"
    fi
else
    msg "no userdata block device, not wiping"
    REASON="$REASON-nowipe"
fi
sync
# Check once more after the final sync: an f2fs checkpoint written between the
# wipe and here would bring the old superblock back. (A write during the
# reboot's own unmount can't be seen from here.)
case "$REASON" in
    *-nowipe) ;;
    *) if [ -b "${UD:-}" ]; then
           left=$(leftover)
           if [ "$left" != 0 ]; then
               msg "userdata changed again after the wipe ($left), rebooting anyway"
               REASON="$REASON-nowipe"
           fi
       fi ;;
esac
setprop sys.powerctl "reboot,$REASON"
