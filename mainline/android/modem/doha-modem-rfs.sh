#!/system/bin/sh
# doha on a mainline kernel (doha_android#222): run once by init before
# tqftpserv starts (doha-modem.rc).
#
# Motorola's modem asks tqftpserv for /readwrite/<file> (shob.bin and
# others) at boot and goes offline when they are missing. On stock and
# LineageOS /readwrite is the persist partition's rfs/msm/mpss/, so this
# copies that directory into tqftpserv's readwrite directory
# (/data/vendor/tmp/tqftpserv, see translate.c). Each phone copies its
# own persist, so the image holds none of it and it works on any doha
# variant. Like postmarketOS' moto-modem-rfs-setup and tqftpserv's
# tqftpserv-populate-readwrite.
#
# persist holds per-device calibration and IDs and must never be
# written: the kernel read-only flag is set first, then it is mounted
# ro,noload (plain ro can still replay the ext4 journal, which writes)
# at a private 0700 mountpoint, nothing is logged but counts, and the
# block device stays read-only afterwards.
#
# Only when the destination has no .complete marker (first boot after a
# wipe): later boots keep the files the modem changed in /data.
dev=/dev/block/by-name/persist
mnt=/mnt/vendor/persist-ro
dst=/data/vendor/tmp/tqftpserv
tag=doha-modem-rfs

umask 077
mkdir -p "$dst" && chmod 0700 "$dst" || exit 1
# On every boot, before any early exit: the flag is gone after a reboot.
if ! blockdev --setro "$dev" || [ "$(blockdev --getro "$dev")" != 1 ]; then
	log -p e -t $tag "$dev: could not make it read-only, not copying"
	exit 1
fi
# A copy that crashed halfway must not count as done: the files are
# copied into a sibling temp dir and renamed into place, so $dst either
# is complete or doesn't exist (a stale temp dir from a crash is wiped).
tmp=$dst.new
if [ -f "$dst/.complete" ]; then
	log -p i -t $tag "$dst complete, keeping the modem's files"
	exit 0
fi
rm -rf "$tmp"
mkdir -p "$mnt" && chmod 0700 "$mnt" || exit 1
if ! mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$dev" "$mnt"; then
	log -p e -t $tag "$dev: read-only mount failed, /readwrite stays empty"
	exit 1
fi
mkdir -p "$tmp" && chmod 0700 "$tmp"
if [ -d "$mnt/rfs/msm/mpss" ] && cp -a "$mnt/rfs/msm/mpss/." "$tmp/"; then
	n=$(ls -A "$tmp" | wc -l)
	touch "$tmp/.complete"
	# $dst exists (empty or partial, made above): replace it atomically-ish
	rm -rf "$dst" && mv "$tmp" "$dst" &&
		log -p i -t $tag "copied $n entries from persist rfs/msm/mpss"
else
	log -p e -t $tag "copy from persist rfs/msm/mpss failed"
	rm -rf "$tmp"
fi
umount "$mnt"
rmdir "$mnt"
mkdir -p "$dst" && chmod 0700 "$dst"
exit 0
