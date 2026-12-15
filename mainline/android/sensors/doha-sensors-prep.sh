#!/vendor/bin/sh
# doha on a mainline kernel (doha_android#225, S3): run once per boot by
# init (doha-sensors.rc) before hexagonrpcd starts.
#
# hexagonrpcd serves the ADSP's sensors PD a file tree (the "HexagonFS"
# of linux-msm/hexagonrpc, -R <dir>): sensors/sns_reg.conf, sensors/config,
# sensors/registry, socinfo. This builds it in /data/vendor/sensors/tree:
# - sensors/sns_reg.conf: Motorola's file, in the image as
#   /vendor/etc/hexagonrpcd/sensors/sns_reg.conf (device.mk);
# - sensors/config: empty, as on the 4.14 build (SENSORS.md, #132);
# - socinfo/: the six /sys/devices/soc0 values the DSP reads, as seen on
#   4.14 (mainline's socinfo has only two of them in sysfs, and
#   hexagonrpcd never reads the kernel's anyway; SENSORS.md);
# - sensors/registry: a copy of THIS phone's persist
#   sensors/registry/registry (its own factory calibration), so the image
#   holds none of it and it works on any doha. Like doha-modem-rfs.
#
# persist holds per-device calibration and IDs and must never be
# written: the kernel read-only flag is set first, then it is mounted
# ro,noload at a private 0700 mountpoint, copied, unmounted. Nothing but
# counts is logged. hexagonrpcd serves the tree read only, so the DSP's
# registry writes (calibration updates) are dropped (S8 later).
#
# The read-only flag stays set until reboot, on purpose: fstab.doha does
# not mount persist, so nothing else needs it writable. If persist is
# ever added to fstab (S8 or others), mount it ro there too: a rw mount
# would fail with EROFS, and fs_mgr runs before this script, so a rw
# mount made there would make this one fail instead (registry empty).
dev=/dev/block/by-name/persist
mnt=/mnt/vendor/persist-sns
tree=/data/vendor/sensors/tree
tag=doha-sensors-prep
src=/vendor/etc/hexagonrpcd

umask 077
setprop vendor.doha.sensors.registry none
rm -rf "$tree.new"
mkdir -p "$tree.new/sensors/config" "$tree.new/sensors/registry" "$tree.new/socinfo" || exit 1
if ! cp "$src/sensors/sns_reg.conf" "$tree.new/sensors/sns_reg.conf"; then
	log -p e -t $tag "$src/sensors/sns_reg.conf missing from the image"
	exit 1
fi
# Values read on the 4.14 build of the test unit (make-hexagonrpcd-tree.sh).
echo IDP > "$tree.new/socinfo/hw_platform"
echo Unknown > "$tree.new/socinfo/platform_subtype"
echo 0 > "$tree.new/socinfo/platform_subtype_id"
echo 65536 > "$tree.new/socinfo/platform_version"
echo 394 > "$tree.new/socinfo/soc_id"
echo 1.0 > "$tree.new/socinfo/revision"

if ! blockdev --setro "$dev" || [ "$(blockdev --getro "$dev")" != 1 ]; then
	log -p e -t $tag "$dev: could not make it read-only, registry not copied"
else
	mkdir -p "$mnt" && chmod 0700 "$mnt"
	if mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$dev" "$mnt"; then
		if [ -d "$mnt/sensors/registry/registry" ] &&
			cp -a "$mnt/sensors/registry/registry/." "$tree.new/sensors/registry/"; then
			n=$(ls -A "$tree.new/sensors/registry" | wc -l)
			log -p i -t $tag "registry: $n files copied from persist"
			setprop vendor.doha.sensors.registry persist
		else
			log -p e -t $tag "no sensors/registry/registry in persist, registry empty"
		fi
		umount "$mnt"
	else
		log -p e -t $tag "$dev: read-only mount failed, registry empty"
	fi
fi
# root:system with group read: hexagonrpcd (system) only reads the tree,
# and root then needs no CAP_DAC_OVERRIDE to replace it next boot (the
# platform's neverallow forbids that capability for vendor domains).
chown -R root:system "$tree.new"
chmod -R g+rX "$tree.new"
rm -rf "$tree"
mv "$tree.new" "$tree"
