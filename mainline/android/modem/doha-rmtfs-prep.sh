#!/system/bin/sh
# doha on a mainline kernel (doha_android#184): run once by init before
# rmtfs (doha-modem.rc).
#
# 1. Sets the kernel's read-only flag on the modem's EFS partitions
#    (modemst1/2: the live EFS with the IMEI and RF calibration, fsc,
#    fsg_a/b: the factory copy). rmtfs runs with -r and then opens them
#    O_RDONLY into memory buffers and never writes (storage.c), which is
#    the real guarantee; the flag makes the kernel refuse a write too
#    (EPERM), should rmtfs ever run without -r. The flag lasts until the
#    next reboot; LineageOS is not affected.
# 2. The modem's FSG (#222): fsg_<slot> is an ext4 filesystem, not a raw
#    EFS image. Motorola's rmt_storage serves the gunzipped
#    <device>[_dsds]_<radio>.img.gz from inside it as modem_fsg. This
#    mounts it ro,noload (no journal replay, so no write) at
#    /mnt/vendor/fsg, picks the image of this phone's variant from the
#    boot properties and builds /mnt/vendor/rmtfs (tmpfs, 0700 root) for
#    rmtfs -P -o: symlinks to the EFS partitions and the unpacked image
#    as a regular file "fsg". tqftpserv serves the MBNs from the same
#    mount (/readonly/vendor/fsg/). If the variant is unknown or the
#    image is missing, "fsg" links to the raw partition as before.
#
# Sets vendor.doha.efs_ro=1 only when every partition reports
# read-only; rmtfs, and with it the modem, doesn't start otherwise.
d=/dev/block/by-name
for p in modemst1 modemst2 fsc fsg_a fsg_b; do
	if ! blockdev --setro "$d/$p" || [ "$(blockdev --getro "$d/$p")" != 1 ]; then
		log -p e -t doha-rmtfs-prep "$d/$p: could not make it read-only; rmtfs and the modem stay off"
		exit 1
	fi
done
slot=$(getprop ro.boot.slot_suffix)
case $slot in
_a|_b) ;;
*) log -p e -t doha-rmtfs-prep "unknown slot suffix '$slot'"; exit 1 ;;
esac

r=/mnt/vendor/rmtfs
mkdir -p /mnt/vendor/fsg "$r"
chmod 0700 "$r"
# A service restart must not stack another mount on top: reuse a mount
# that is there, and replace the links/image in it.
if ! grep -q " $r tmpfs " /proc/mounts; then
	mount -t tmpfs -o mode=0700 tmpfs "$r" || { log -p e -t doha-rmtfs-prep "cannot mount tmpfs on $r"; exit 1; }
fi
rm -f "$r/modemst1" "$r/modemst2" "$r/fsc" "$r/fsg"
for p in modemst1 modemst2 fsc; do
	if [ -e "$d/$p" ]; then ln -s "$d/$p" "$r/$p"; else ln -s "$d/$p$slot" "$r/$p"; fi
done

# fsg_<slot> was made read-only above; mount it only if it still is.
fsgdev=$d/fsg$slot
fsgok=0
if grep -q " /mnt/vendor/fsg ext4 " /proc/mounts; then
	fsgok=1
elif [ "$(blockdev --getro "$fsgdev")" = 1 ] &&
   mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$fsgdev" /mnt/vendor/fsg; then
	fsgok=1
fi

img=
if [ $fsgok = 1 ]; then
	dev=$(getprop ro.boot.device); [ -n "$dev" ] || dev=doha
	radio=$(getprop ro.boot.radio | tr 'A-Z' 'a-z')
	fsgid=$(getprop ro.boot.fsg-id | tr 'A-Z' 'a-z')
	dsds=
	[ "$(getprop ro.boot.dualsim)" = true ] && dsds=dsds_
	# The strings come from the bootloader; only plain names go in a path.
	case $dev$radio$fsgid in
	*[!A-Za-z0-9_-]*) log -p e -t doha-rmtfs-prep "unexpected characters in boot properties, not using them"; radio= ;;
	esac
	if [ -z "$radio" ]; then
		log -p w -t doha-rmtfs-prep "ro.boot.radio is not set or invalid"
	else
		# Try the dsds name first, then the non-dsds one.
		for n in ${fsgid:+${dev}_${fsgid}_${dsds}${radio}} ${dev}_${dsds}${radio} \
		         ${fsgid:+${dev}_${fsgid}_${radio}} ${dev}_${radio}; do
			if [ -f "/mnt/vendor/fsg/$n.img.gz" ]; then img=$n.img.gz; break; fi
		done
	fi
fi
if [ -n "$img" ] && zcat "/mnt/vendor/fsg/$img" > "$r/fsg" && [ -s "$r/fsg" ]; then
	chmod 0400 "$r/fsg"
	msg="FSG image $img ($(wc -c < "$r/fsg") bytes)"
else
	# Pre-#222 behaviour: serve the raw (read-only) partition. The modem
	# will most likely stay offline with it, hence the loud message.
	rm -f "$r/fsg"
	ln -s "$d/fsg$slot" "$r/fsg"
	echo "doha-rmtfs: no FSG image for $dev/$radio, modem will likely stay offline" > /dev/kmsg
	msg="no FSG image for radio '$radio' dualsim '$(getprop ro.boot.dualsim)' (fsg mounted: $fsgok): serving the raw fsg$slot partition"
fi
log -p i -t doha-rmtfs-prep "$msg"
echo "doha-rmtfs-prep: $msg" > /dev/kmsg
setprop vendor.doha.efs_ro 1
log -p i -t doha-rmtfs-prep "EFS partitions read-only, slot ${slot#_}"
