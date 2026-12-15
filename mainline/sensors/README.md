# hexagonrpcd file tree for doha (#87)

`make-hexagonrpcd-tree.sh` builds the directory `hexagonrpcd` serves to the
ADSP sensors PD on a mainline kernel. `mainline/firmware/stage-firmware.sh`
calls it for the initramfs (`FW_SENSORS=1`), and the init starts
`hexagonrpcd` on it (#156). `ssc-list.c` is the small QRTR client the init
uses to list the SSC's sensors; `ssc-stream.c` enables them and prints
samples (#225), both on `ssc-common.h`. Results: `docs/mainline/SENSORS.md`
section 0.

## Run

    mainline/sensors/make-hexagonrpcd-tree.sh [OUT_DIR]

Default `OUT_DIR` is `~/doha/mainline/hexagonrpcd-tree` (wiped and rebuilt;
the script refuses to wipe a directory it did not create). Inputs, all read
only (override with `VENDOR_TREE`, `REGISTRY_TAR`, `KERNEL_TREE`):

- `~/android/doha-24.0/vendor/motorola/amogus/.../sensors/sns_reg_config`
- `~/android/doha-24.0/vendor/motorola/amogus_doha/.../sensors/config-doha/`
- `~/doha/backup-20261110-<test-unit>/partitions/persist.img.zst` (the
  registry is read with `debugfs`, no mount; `REGISTRY_TAR` takes a tar of
  persist's `sensors/` instead)
- `~/android/doha-mainline-kernel/drivers/soc/qcom/socinfo.c` (grep only)

Later, on the target: `hexagonrpcd -s -R <tree>` (`-s` = attach to sensorspd;
upstream's convention is to install the tree as
`/usr/share/qcom/sm6125/Motorola/doha`).

## Layout (source: linux-msm/hexagonrpc README and `hexagonrpcd/rpcd_builder.c`)

| Tree path | Android path | Filled from |
|---|---|---|
| `sensors/sns_reg.conf` | `/vendor/etc/sensors/sns_reg_config` | vendor file, verbatim |
| `sensors/config/` | `/vendor/etc/sensors/config` | empty by default, as on 4.14; `SNS_CONFIG=doha`: `config-doha/*.json` (79 files, includes chips doha lacks) |
| `sensors/registry/` | `/mnt/vendor/persist/sensors/registry/registry` | the inner `registry/registry/` of the backup (206 files, factory calibration) |
| `socinfo/` | `/sys/devices/soc0` | shim: all six keys `sns_reg.conf` reads, values from 4.14 |
| `acdb/`, `dsp/` | `/vendor/etc/acdbdata`, `/vendor/dsp` | empty (the sensors PD does not need them per SENSORS.md; not verified) |

Current result: 213 files, about 57 KB (206 registry, conf, 6 shim; with
`SNS_CONFIG=doha` 292 files).
hexagonrpcd serves the tree read only, so the registry is a snapshot: the
DSP cannot write calibration back. The `registry` entry is the only thing it
exposes under `/mnt/vendor/persist/sensors/registry/`, so the persist files
beside it (`file1`, `sns_reg_version`, `sensors_settings`, ...) are not
copied; the three `property=` lines in `sns_reg.conf` point at that parent
directory and cannot be served.

## soc0 diff (mainline `socinfo.c`, 2026-12-01)

`sns_reg.conf` reads six `/sys/devices/soc0` attributes. Mainline's
`soc_device` has `family`, `machine`, `revision`, `serial_number`, `soc_id`.

| Key | Android (observed) | Mainline |
|---|---|---|
| `soc_id` | 394 | ok (SM6125 is in the id table) |
| `revision` | 1.0 | ok (`major.minor`) |
| `hw_platform` | IDP | **missing** (only debugfs `hardware_platform`, a number) |
| `platform_subtype` | Unknown | **missing** (only debugfs `hardware_platform_subtype`, a number) |
| `platform_subtype_id` | 0 | **missing** (same debugfs number) |
| `platform_version` | 65536 | **missing** (only debugfs `platform_version`) |

Mainline therefore lacks four keys in sysfs. hexagonrpcd serves the DSP's
`/sys/devices/soc0` from the tree's `socinfo/` and never reads the
kernel's (`rpcd_builder.c`), so the shim covers this without a kernel
patch (#156; `hexagonfs_plat_subtype_name.c` is not used by
`rpcd_builder.c`). On hardware mainline's debugfs gives
`hardware_platform` 34 (IDP), subtype 0 and `platform_version` 65536,
the same as the shim.

## Still unknown

- Whether the missing parent-dir files (`file1`, `file2`, `hw_radio`,
  `sns_reg_version`) matter beyond the sensors listing: the DSP asks for
  them and the sensors come up without them.
- Whether `SNS_CONFIG=doha` (the JSON config) works: untested; the DSP
  would want to write a new registry, and the tree is read only.
