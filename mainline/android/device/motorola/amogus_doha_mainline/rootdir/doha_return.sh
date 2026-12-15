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
    if err=$(dd if=/dev/zero of="$UD" bs=1M count=64 conv=fsync 2>&1); then
        msg "wiped the first 64 MiB of $UD"
    else
        msg "wipe of $UD failed: $err"
        REASON="$REASON-nowipe"
    fi
else
    msg "no userdata block device, not wiping"
    REASON="$REASON-nowipe"
fi
sync
setprop sys.powerctl "reboot,$REASON"
