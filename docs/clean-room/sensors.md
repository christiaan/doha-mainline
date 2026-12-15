# Sensors stack (SSC on the ADSP): layer-2 interface description (#129)

Clean-room layer 2 for doha's sensors stack, written by the documenter for
the mainline work in #87 (see [PLAN.md](PLAN.md)). Unlike the daemon
docs, this one covers a whole stack, because the pieces only make sense
together and most of the work happens on the ADSP, not in any one
daemon. Layer 1 (generated) is
[`interfaces/sensors/INDEX.md`](interfaces/sensors/INDEX.md), made with
`tools/blob-interfaces.py --group sensors`.

**Labels.** Every claim carries one:
- *(observed)*: seen on the test phone (`<test-unit>`, LineageOS 24.0
  test build `CP2A.260605.016`, kernel 4.14.357, 2026-12-01, Wi-Fi adb,
  no SIM needed), with `strace -f -yy`, `qrtr-lookup`, `dumpsys
  sensorservice`, `logcat`, `/proc`, and the 4.14 `adsprpc` debugfs.
- *(spec)*: from a public source, linked below.
- *(binary, unverified)*: from layer 1 only (symbol names and path
  strings). An implementation may rely on these only with a test that
  checks them.
- *(inferred)*: our interpretation of observed facts; a hypothesis.

**What the observation covers.** Restarts through init
(`setprop ctl.stop/ctl.start`) of `vendor.sensors.qti`,
`vendor.adsprpcd_sensorspd` and `vendor.sensors-hal-2-0-multihal`, each
traced from about one second after exec (the tracer attaches to the new
pid), one run of `adsprpcd sensorspd` by hand under `strace` from exec,
a 75 s trace of the sensors-PD listener while the HAL restarted, and a
run with `sensors.qti` stopped. After every step the services were
running, `system_server` kept its pid, the ADSP `ssrcount` stayed 0, and
the accelerometer delivered new events. **Not observed:** the ADSP
booting the sensors PD (that needs an ADSP restart, which we must not
trigger while the phone is on Wi-Fi adb only), so the registry load
from files is described from public sources; the direct-channel and
low-latency paths; an SSR of the ADSP.

Public sources used throughout:
- **libssc** (Dylan Van Assche, GPL-3.0-or-later), tag v0.4.4
  `0cf77b93`: <https://codeberg.org/DylanVanAssche/libssc/src/commit/0cf77b93b55752da34dca2dcecc06fca8665184b>
  (`src/libssc-client.c`, `src/libssc-sensor.c`, `data/*.proto`,
  `docs/Qualcomm-Sensorcore-Docs.md`). Its protobuf files are its own
  reimplementation, not Qualcomm's.
- **libqmi** QMI SSC service definition (LGPL), `data/qmi-service-ssc.json`
  (added in MR 346, 2023-10-02):
  <https://gitlab.freedesktop.org/mobile-broadband/libqmi/-/blob/main/data/qmi-service-ssc.json>
- **hexagonrpc / hexagonrpcd** (linux-msm, GPL-3.0):
  <https://github.com/linux-msm/hexagonrpc> (README; man page
  <https://dokk.org/manpages/debian/13/hexagonrpcd/hexagonrpcd.1.en>).
- **iio-sensor-proxy** libssc support, MR 381 (merged 2026-02-08):
  <https://gitlab.freedesktop.org/hadess/iio-sensor-proxy/-/merge_requests/381>
- **Linux mainline** (torvalds/linux, master of 2026-12-01):
  `drivers/misc/fastrpc.c`, `include/uapi/misc/fastrpc.h`,
  `Documentation/devicetree/bindings/misc/qcom,fastrpc.yaml`,
  `arch/arm64/boot/dts/qcom/sm6125.dtsi`,
  `drivers/remoteproc/qcom_q6v5_pas.c`, `drivers/iio/`.
- **doha's 4.14 kernel** (GPL), `~/android/doha-kernel` at `f5993081`:
  `drivers/char/adsprpc.c`, `drivers/char/adsprpc_shared.h` (ioctls),
  `arch/arm64/boot/dts/qcom/trinket-doha-camera-overlay.dtsi`.
- **AOSP** sensors multi-HAL, in the 24.0 tree (`hardware/interfaces`
  at `a0221f1124`): `sensors/2.0/multihal/` (service, `.rc`, VINTF
  fragment) and `sensors/common/default/2.X/multihal/HalProxy.cpp`;
  upstream <https://android.googlesource.com/platform/hardware/interfaces/+/refs/heads/main/sensors/common/default/2.X/multihal/>.
- **Device tree and init files** in the 24.0 tree (open):
  `device/motorola/amogus/rootdir/vendor/bin/init.amogus.sh`,
  `device/motorola/common/rootdir/vendor/etc/init/hw/init.mmi.rc`, and
  the installed `init.vendor.sensors.rc`, `vendor.sensors.qti.rc`,
  `vendor.qti.adsprpc-sscrpc-service.rc`.

## Purpose

On SM6125 the physical sensors are not driven by Linux. They hang off
the ADSP, where Qualcomm's Snapdragon Sensor Core (SSC) runs the drivers,
the calibration and the fusion algorithms in a protection domain of its
own, the *sensors PD* *(spec: libssc and hexagonrpc READMEs)*. The
application processor sees one QMI service on QRTR and talks protobuf
messages to it *(observed)*. The Android side has three parts:

1. `adsprpcd sensorspd` attaches to the sensors PD over FastRPC and
   serves it files from the AP file system (configuration and the
   sensor registry) *(observed: attach; spec: file service)*.
2. The sensors HAL: AOSP's open multi-HAL service, which loads
   `sensors.ssc.so`, Qualcomm's sub-HAL. The sub-HAL is an SSC client
   through `libssc.so`/`libsnsapi.so` and turns SSC sensors into Android
   sensors *(observed)*.
3. `sensors.qti`, a helper that only sets up diag logging for the SSC
   *(observed)*.

Motorola adds gesture algorithms inside the SSC (the `mot_*` data types)
and a second sub-HAL, `sensors.moto.so`, for sensors outside the SSC.
That one is not installed on our build *(observed)*.

## Lifecycle

**Start** *(spec: installed `.rc` files)*:
- `vendor.adsprpcd_sensorspd`: `/vendor/bin/adsprpcd sensorspd`,
  `class core`, user and group `system`. Stopped when
  `vendor.fastrpc.disable.adsprpcd_sensorspd.daemon=1`. The same binary
  also runs as `vendor.adsprpcd` (no argument, root PD, user `system`)
  and `vendor.adsprpcd_audiopd` (user `media`); those are not part of
  this stack.
- `vendor.sensors.qti`: `/vendor/bin/sensors.qti`, `class core`,
  user and group `system`.
- `vendor.sensors-hal-2-0-multihal`: AOSP's service, overridden in
  `init.mmi.rc` to add the groups `input` and `uhid` to `system
  wakelock context_hub`; `class hal`, user `system`, capability
  `BLOCK_SUSPEND`, `rlimit rtprio 10 10`.
- `init.vendor.sensors.rc`, `on early-boot`: writes `1` to
  `/sys/kernel/boot_slpi/boot` (a 4.14-only loader node; both
  `/sys/kernel/boot_slpi` and `/sys/kernel/boot_adsp` exist on doha
  *(observed)*), and `chown system system` on the registry paths under
  `/mnt/vendor/persist/sensors/` and on `/sys/kernel/boot_adsp/ssr`.
  It also defines `vendor-sensor-sh` for `/vendor/bin/init.qcom.sensors.sh`,
  which is not installed *(observed)*.

**Readiness of the SSC** *(observed)*: the HAL looks up QMI service 400
and finds it at once (node 5, the ADSP, port 14), then waits for the
SSC's *registry* sensor to answer a lookup; that took about 1.0 s after
a HAL restart. After that it sends all its type lookups and waits a
fixed second for the answers. The HAL registered
`android.hardware.sensors@2.0::ISensors/default` about 3 s after
exec. libssc does the same wait: it polls for the `registry` data type
until the SSC answers *(spec: `src/libssc-sensor.c`)*.

**Restart behavior** *(observed)*:
- `sensors.qti` restarted or stopped: no effect on sensors. With it
  stopped, the accelerometer kept delivering events.
- `adsprpcd sensorspd` restarted: it re-attaches to the sensors PD in a
  few milliseconds. The ADSP was not restarted (`ssrcount` 0 in the
  `adsprpc` debugfs), sensors kept working, and in 75 s after the
  restart (including a HAL restart) the PD made no file requests.
  So the sensors PD reads its files when the ADSP boots it, not when
  the daemon reattaches *(inferred)*.
- HAL restarted: `system_server` reconnects (AOSP `SensorDevice`
  handles HAL death and reconnects) and keeps its pid. The sensor list
  must come back with the same handles, otherwise `system_server`
  aborts *(spec: `frameworks/native/services/sensorservice/SensorDevice.cpp`,
  `reconnect()`)*; here it came back identical (47 HAL sensors; the framework adds 8 virtual ones).

**Shutdown**: init kills the processes. Nothing was seen that tells the
SSC a client has gone, beyond the QRTR sockets closing *(observed:
nothing else in the trace; inferred: QRTR's `BYE`/`DEL_CLIENT` from the
kernel is what the SSC sees)*.

## Interfaces provided

- **`android.hardware.sensors@2.0::ISensors/default`** (HIDL), by the
  multi-HAL service; declared in
  `/vendor/etc/vintf/manifest/android.hardware.sensors@2.0-multihal.xml`
  *(spec, observed in logcat)*.
- **Sub-HAL entry point** `sensorsHalGetSubHal` (V2_0), exported by
  `sensors.ssc.so` and by `sensors.moto.so` *(binary, unverified:
  dynamic symbol table)*. `sensors.tof.vl53l1.so` exports neither
  `sensorsHalGetSubHal` nor `sensorsHalGetSubHal_2_1`, so it is not a
  multi-HAL sub-HAL *(binary, unverified)*.
- **FastRPC reverse-call listener** for the sensors PD, served by
  `adsprpcd sensorspd`: the DSP calls into it to open, read and write
  AP files *(observed: a listener thread that sits in the FastRPC
  invoke ioctl waiting for calls; spec: hexagonrpcd, which implements
  the same listener)*.
- Nothing on QRTR: none of the three processes registers a QRTR
  service *(observed: `qrtr-lookup` shows no service on node 1 owned by
  them; the sensor service is on node 5)*.

## Interfaces used

| Piece | Uses | Label |
|---|---|---|
| `sensors.ssc.so` (in the HAL process) | AF_QIPCRTR `SOCK_DGRAM` sockets to QMI service 400 v1 instance 0 on node 5 | observed |
| | `/mnt/vendor/persist/sensors/sensors_settings` (read), `sensors_list.txt` (read, then opened for append) | observed |
| | `/dev/diag` (diag logging; opened at start) | observed |
| | `/vendor/etc/qmi_fw.conf` (tried, absent) | observed |
| | FastRPC stubs `libsns_low_lat_stream_stub.so`, `libsns_direct_channel_stub.so` via `libadsprpc`/`libsdsprpc` for direct channels | binary, unverified (no FastRPC device open in the HAL process at run time) |
| multi-HAL service | `/vendor/etc/sensors/hals.conf`, `/odm/etc/sensors/hals.conf` (absent), `dlopen` of each listed sub-HAL, `/sys/power/wake_lock`, `wake_unlock`, hwbinder, binder | observed + spec |
| `adsprpcd sensorspd` | `/dev/adsprpc-smd-secure` (opened `O_RDONLY|O_NONBLOCK`), `/dev/ion`, inotify on log-config files, logd | observed |
| `sensors.qti` | `/dev/diag` and its ioctls only; inotify on a log file under `/data/vendor/sensors/` | observed |
| `sensors.moto.so` | `/sys/class/sensors`, `/sys/devices/virtual/laser`, `/dev/input/*`, `ioctl`, property `ro.vendor.sensors.tof.interval_ms` | binary, unverified |
| `sensors.tof.vl53l1.so` | `/dev/input`, `/sys/devices/virtual/input/`, `ioctl`, `poll` | binary, unverified |

**4.14 FastRPC nodes** *(observed)*: `/dev/adsprpc-smd` (`0664
system:system`) and `/dev/adsprpc-smd-secure` (`0644 system:system`),
major 496. All three `adsprpcd` instances open the secure node.

## Messages and sequences

### A. QRTR: finding the SSC

*(observed)* The HAL first sends one QRTR control `NEW_LOOKUP` for all
services (service 0), then one `NEW_LOOKUP` for service 400 per new QMI
client, to the local control port (node 1, port `0xfffffffe`). The
answer is a `NEW_SERVER` for service 400, version 1, instance 0, node 5,
port 14, followed by the end-of-list marker. During one HAL start it
created 82 QRTR sockets (one per SSC client connection) and did
64 lookups; about 10 stay open afterwards. libssc finds the service
the same way *(spec: `src/libssc-client.c`)*.

On mainline the control messages and the socket family are the same,
with the name service in the kernel (`net/qrtr/ns.c`) *(spec; see
[MAINLINE-ANALYSIS.md](MAINLINE-ANALYSIS.md), "QRTR ABI")*.

### B. QMI SSC (service 400)

*(observed; message and TLV names as in libqmi's `qmi-service-ssc.json`,
spec)*

- Requests: QMI message `0x0020` only. TLV `0x01` carries the protobuf
  request, preceded by a 2-byte little-endian length; TLV `0x10` is
  one byte, always `1` in 93 requests.
- Responses: `0x0020` (93).
- Indications: only `0x0022` (the large-report indication, 103 of them);
  `0x0021` (small report) never appeared. TLV `0x02` carries the
  protobuf event, again with a 2-byte length prefix *(observed; prefix
  also described in libssc's `docs/Qualcomm-Sensorcore-Docs.md`)*.
  The TLV `0x10` value `1` selects large reports *(inferred from the
  indication type seen)*.

### C. Protobuf messages

Field numbers and wire types as seen in the traffic. Where libssc's
`.proto` files give names for the same fields, the names below follow
them *(spec)*; otherwise they are our names *(inferred)*.

**Request** (in TLV `0x01`): field 1 = target sensor UID (a message of
two `fixed64`, low and high), field 2 = message ID (`fixed32`), field 3
= client config (processor, suspend mode), field 4 = request, whose
field 2 is the message-specific payload *(observed)*. libssc's
`SscUid`/`SscClientConfig` have the same shape *(spec:
`data/ssc-common.proto`)*.

**Event** (in TLV `0x02`): field 1 = source sensor UID, repeated field 2
= events; each event has field 1 = message ID, field 3 = payload
*(observed)*.

Message IDs seen *(observed)*:

| ID | Direction | Sent to / from | Meaning |
|---|---|---|---|
| 512 | request | the SUID lookup sensor (UID with every byte `0xAB`) | look up the UIDs for a data-type string; payload: data type, register for updates, default only (libssc: `SscSuidRequest`, spec) |
| 512 | request | the `resampler` sensor | configure the resampler (*inferred*: the continuous accelerometer stream after a screen-on went through it) |
| 1 | request | each sensor found | read its attributes (libssc does the same, spec) |
| 514 | request | on-change sensors (Motorola gestures, `sig_motion`, `proximity`, ...) | enable an on-change stream (*inferred*) |
| 768 | event | lookup sensor | answer: data type plus 0..n UIDs |
| 128 | event | each sensor | attributes (name, vendor, type, rates, ...) |
| 1025 | event | streaming sensors | samples (*inferred*: the most frequent event while the accelerometer ran) |
| 129, 457, 458, 470, 769, 772, 776, 1022 | event | various | seen once to a few times; not decoded |

**Discovery sequence** *(observed)*: lookup of `registry`, then one
lookup per data type the HAL knows (52 strings, Qualcomm and `mot_*`
types), then one attribute request per UID returned, then on-change
enables for sensors the framework had active. The SUID lookup sensor's
all-`0xAB` UID is the same one libssc uses *(spec)*.

### D. What the SSC reports on doha

*(observed: SUID lookup answers and attribute events, matched with
`dumpsys sensorservice`)*. Data types with one UID each:

| Data type | Name / vendor (attributes) | Android sensor(s) |
|---|---|---|
| `accel` | lsm6dso / STMicro | accelerometer (+ uncalibrated), wakeup and non-wakeup |
| `gyro` | lsm6dso / STMicro | gyroscope (+ uncalibrated) |
| `sensor_temperature` | lsm6dso / STMicro | none exposed |
| `mag` | mmc5603x / memsic | magnetic field (+ uncalibrated) |
| `ambient_light` | tsl2540 / ams AG | light |
| `proximity` | ltr2568 / Lite-On (name from dumpsys) | proximity |
| `gyro_cal`, `mag_cal`, `mot_accel_cal` | Qualcomm / Motorola calibration | used internally |
| `gravity`, `rotv`, `game_rv`, `geomag_rv` | Qualcomm fusion | gravity, linear acceleration, rotation vectors |
| `pedometer`, `sig_motion`, `tilt`, `psmd`, `cmc` | Qualcomm algorithms | step detector/counter, significant motion, tilt, stationary/motion detect, `qti.sensor.cmc` |
| `resampler` | Qualcomm | none (helper) |
| `mot_flatup`, `mot_flatdown`, `mot_stowed`, `mot_camgest`, `mot_chopchop`, `mot_glance`, `mot_lts`, `mot_ftm`, `mot_ltv`, `mot_log`, `mot_disprot` | Motorola algorithms in the SSC | `com.motorola.sensor.*` types 65537..65557 and device orientation (27) |
| `registry` | - | none (registry service) |

Data types looked up with no answer: `pressure`, `humidity`, `hall`,
`ambient_temperature`, `rgb`, `ultra_violet`, `thermopile`, `sar`,
`heart_rate`, `heart_beat`, `offbody_detect`, `mot_offbody`,
`proximity_1`, `step_detect`, `pose_6dof`, `wrist_tilt_gesture`.

All 47 HAL sensors have handles below `0x01000000`, so they all come
from sub-HAL index 0 *(observed; the 8 framework virtual sensors use handles from `0x5f000000` up)*; the multi-HAL puts the sub-HAL index
in the top 8 bits of each handle *(spec: `HalProxy.cpp`,
`kBitsAfterSubHalIndex = 24`)*. The handles are stable across HAL
restarts *(observed)*.

### E. FastRPC: attaching to the sensors PD

*(observed: `strace` from exec plus `/sys/kernel/debug/adsprpc/<proc>`)*

1. open `/dev/adsprpc-smd-secure`, `/dev/ion`;
2. `FASTRPC_IOCTL_CONTROL` (`'R'`, 12): fails with `EBADRQC` and is
   ignored;
3. `FASTRPC_IOCTL_GETINFO` (`'R'`, 8);
4. `FASTRPC_IOCTL_INIT` (`'R'`, 6) with flags
   `FASTRPC_INIT_ATTACH_SENSORS` (3): debugfs then shows `pd 2` and
   `spdname sensors_pdr_adsprpc` for the process, which only that flag
   sets *(spec: `adsprpc.c`, `fastrpc_init_process`)*;
5. `FASTRPC_IOCTL_INVOKE` (`'R'`, 1) calls that open remote handles,
   among them the default listener; a listener thread then blocks in
   `INVOKE` waiting for reverse calls from the DSP.

ioctl numbers and structures are in the 4.14 UAPI header
`drivers/char/adsprpc_shared.h` *(spec)*. Mainline has the same attach
as `FASTRPC_IOCTL_INIT_ATTACH_SNS` (`'R'`, 8), which attaches to
`SENSORS_PD` (2), on `/dev/fastrpc-adsp` or `/dev/fastrpc-adsp-secure`
depending on the DT property `qcom,non-secure-domain` *(spec:
`include/uapi/misc/fastrpc.h`, `drivers/misc/fastrpc.c`)*. hexagonrpcd
does this with `-s` and serves the reverse calls *(spec: README, man
page)*.

### F. Files the sensors PD reads (registry)

*(spec: hexagonrpcd man page; not observed, see above)* The DSP reads
through the listener: `/vendor/etc/sensors/sns_reg_config`,
`/vendor/etc/sensors/config/*.json`, the registry directory
`/mnt/vendor/persist/sensors/registry/registry`, and `/sys/devices/soc0`.
hexagonrpcd serves the same tree from `-R DIR`, with `sensors/sns_reg.conf`,
`sensors/config/`, `sensors/registry/` and `socinfo/`.

On doha *(observed)*:
- `/vendor/etc/sensors/sns_reg_config` (627 bytes, a vendor text file)
  names: a format version, six `/sys/devices/soc0` attributes used to
  pick the platform (`hw_platform`, `platform_subtype`,
  `platform_subtype_id`, `platform_version`, `soc_id`, `revision`), the
  output directory `/mnt/vendor/persist/sensors/registry/registry`, and
  three system properties mapped to files in the registry directory
  (`persist.vendor.sensors.enable.property`, `...property1`,
  `ro.vendor.hw.radio`). On this phone `soc_id` is 394, `hw_platform`
  `IDP`, `platform_subtype` `Unknown`, `revision` 1.0,
  `ro.vendor.hw.radio` `ROWN`.
- **`/vendor/etc/sensors/config/` is empty.** The device tree's
  `init.amogus.sh` is meant to bind-mount `config-doha` (79 JSON files,
  also for chips doha doesn't have) over it when `ro.boot.device` is
  `doha`. The script ran at boot (`vendor.amogus` stopped, boot time
  set) but neither that mount nor its camera bind mount is visible in
  init's or the HAL's mount namespace. Sensors work anyway, because:
- `/mnt/vendor/persist/sensors/registry/registry` holds 206 files, one
  JSON object per registry group (`lsm6dso_0`, `lsm6dso_0.accel.config`,
  `..._platform.accel.fac_cal.bias`, `mot_ltv`, ...), named after chips
  (doha's and others, such as `ak0991x`, `bmp285`) and after platform and algorithm settings, from 2019-2021 (factory, stock firmware) plus files
  rewritten at run time (gyro calibration, written today).
  `registry/sns_reg_version` says version 4. The registry therefore
  carries **per-unit factory calibration** (`fac_cal`), which no config
  file can recreate *(inferred from the file names)*.

### G. Sub-HALs and `hals.conf`

*(observed)* `/vendor/etc/sensors/hals.conf` lists `sensors.ssc.so` and
`sensors.moto.so`. `sensors.moto.so` is in the proprietary tree but not
in `proprietary-files.txt`, so the build doesn't install it; the
multi-HAL logs that its `dlopen` failed and carries on with
`sensors.ssc.so` alone. `sensors.tof.vl53l1.so` is installed but not
listed, and isn't a sub-HAL (see above).

`sensors.moto.so` *(binary, unverified: exported class names and
strings)* implements sensors from Linux input devices and Motorola's
`/sys/class/sensors` class: capacitive SAR ("CapSensor",
"RearProxSensor" with SAR control), a hall sensor, double tap, touch
palm, proximity, and a distance sensor using `/sys/devices/virtual/laser`.
On the phone `/sys/class/sensors` has `Moto CapSense Ch0`, `Ch2`,
`Ch4` and `dt-gesture` *(observed)*. So on our build the CapSense SAR
channels and the double-tap gesture are not Android sensors (LineageOS
drives double tap through `TARGET_TAP_TO_WAKE_NODE` =
`/sys/class/sensors/dt-gesture/enable` instead, spec: `BoardConfig.mk`).

### H. The ToF sensor

*(spec: doha DT; observed on the phone)* doha's camera overlay declares
an `st,stmvl53l0_i2c` device at address `0x29` on `qupv3_se3_i2c`, an
**AP-side** I2C bus, with GPIOs 57, 70, 58 (`TOF_XSHUTDOWN`, `TOF_VANA`,
`TOF_INT`). On the phone the I2C client `1-0029` (`stmvl53l0_i2c`)
exists but no driver is bound: the loaded module is `stmvl53l1`, which
does not match that compatible, `vl53l1_daemon` isn't running and there
is no ToF device node. The VL53L1 node is only in other `amogus`
variants' overlays (rav, sofiap). Whether doha units really carry a
VL53L0 or a VL53L1 part is not known (see Open questions).

## Files and partitions it reads or writes, and when

| Path | Who | When | Label |
|---|---|---|---|
| `/vendor/etc/sensors/hals.conf` | multi-HAL | start | spec + observed |
| `/mnt/vendor/persist/sensors/sensors_settings` (empty) | `sensors.ssc.so` | start, read | observed |
| `/mnt/vendor/persist/sensors/sensors_list.txt` | `sensors.ssc.so` | start: read, then opened for append; holds the data types found (30 lines on this unit) | observed |
| `/mnt/vendor/persist/sensors/registry/registry/*` | sensors PD via `adsprpcd` | PD boot (read), run time (calibration writes) | spec + observed (timestamps) |
| `/vendor/etc/sensors/sns_reg_config`, `config/*.json` | sensors PD via `adsprpcd` | PD boot | spec |
| `/vendor/lib/rfsa/adsp/adsprpcd.farf`, `/vendor/dsp/adsp/...`, `/vendor/dsp/...` | `adsprpcd` | start, optional log config (absent) | observed |
| `/data/vendor/sensors/` (`sns_diag_flush` FIFO, `file1`) | `sensors.qti` | start; the directory only exists on userdebug builds, so both fail with `ENOENT` here | observed + spec (`init.vendor.sensors.rc`) |
| ADSP firmware `adsp.mdt`/`.bNN` in `/vendor/firmware_mnt/image` | kernel PIL | ADSP boot; the SSC drivers for the chips are inside it (no sensor libraries in `/vendor/dsp/adsp`) | observed (file lists) |

## Properties read and set

- `vendor.fastrpc.disable.adsprpcd_sensorspd.daemon=1` stops the PD
  daemon *(spec: `.rc`)*.
- `sensors.ssc.so` reads properties from the `vendor_sensors_prop`
  context at start (log level, real-time thread, debug flags)
  *(observed: property area opened; names: see layer 1)*.
- `persist.vendor.sensors.enable.property`, `...property1`,
  `ro.vendor.hw.radio`: copied into the registry directory per
  `sns_reg_config` *(spec: the config file)*.
- None are set by these processes *(observed: no property writes in the
  traces)*.

## Permissions it needs

*(observed)* `adsprpcd sensorspd`: uid `system`, SELinux
`vendor_adsprpcd`; read access to the secure FastRPC node and `/dev/ion`,
and write access to `/mnt/vendor/persist/sensors/registry`.
HAL: uid `system`, groups `input` (1004), `wakelock` (3010), `uhid`
(3011), `context_hub` (1080), SELinux `hal_sensors_default`.
`sensors.qti`: uid `system`, SELinux `vendor_sensors_qti`, `/dev/diag`.

## Mainline verdict per piece

Two different targets: **Android on mainline** (keep Android's sensors
HAL; #87's main line) and **plain Linux** (postmarketOS style:
iio-sensor-proxy over libssc), useful for bring-up.

| Piece | Verdict | Why | Label |
|---|---|---|---|
| `sensors.qti` | **drop** | only configures diag logging; sensors work with it stopped; mainline has no `/dev/diag` | observed |
| `adsprpcd sensorspd` | **covered by hexagonrpcd**, plus a doha file tree | mainline `fastrpc.c` has `INIT_ATTACH_SNS`; hexagonrpcd `-s -f /dev/fastrpc-adsp[-secure] -R <tree>` does the attach and serves the files. On Android a small replacement (or hexagonrpcd built for Android) would do the same; the closed `adsprpcd` itself uses 4.14-only nodes and ioctl numbers | spec + observed |
| SSC client protocol (QMI svc 400 over QRTR) | **runs unchanged** | AF_QIPCRTR only; the SSC is ADSP firmware, so the protocol doesn't change with the kernel | observed + spec |
| `sensors.ssc.so` + `libssc.so`, `libsnsapi.so` (Android) | **runs (to be tested)** on mainline Android | its run-time interfaces are QRTR, `/dev/diag` (tolerated elsewhere, see MAINLINE-ANALYSIS), persist files and binder; the FastRPC stubs are only for direct channels | observed (run time) + binary, unverified (direct channel) |
| open route for plain Linux | **covered by libssc + iio-sensor-proxy** for accel, gyro, mag, light, proximity, rotation vector | libssc's data types match doha's (section D) | spec |
| Qualcomm algorithms (pedometer, significant motion, tilt, game/geomag rotation vector, gravity) and Motorola `mot_*` gestures | **needs a doha-specific addition** if wanted outside Android | they run inside the SSC; only client-side message definitions are missing from libssc. The `.proto` files on the vendor partition are marked confidential, so they can't be copied; the implementer would need a layer-2 description of the payloads from observation | spec + observed |
| registry and config files | **needs a doha-specific addition** | ship `sns_reg_config` and keep the unit's own `/mnt/vendor/persist/sensors/registry` (factory calibration). `sns_reg_config` refers to `soc0` attributes mainline doesn't have (`hw_platform`, `platform_subtype*`, `platform_version`; mainline `socinfo.c` has `soc_id`, `revision`, `family`, `machine`, `serial_number`), which matters if the registry is ever regenerated from the JSON config | observed + spec |
| kernel side | **needs #87 work** | mainline `sm6125.dtsi` has no ADSP remoteproc, no ADSP glink edge and no fastrpc node; `qcom_q6v5_pas.c` has no `sm6125` ADSP compatible (nearest: `qcom,sm6115-adsp-pas`). Nothing in this stack works before those exist | spec |
| multi-HAL service | **keep** (open AOSP code) on Android | it's not a blob | spec |
| `sensors.moto.so` | **drop for now** | not installed today; what it adds (CapSense SAR, double tap) depends on Motorola's downstream `/sys/class/sensors` drivers, which mainline lacks (`capsense_reset` is already *drop* in MAINLINE-ANALYSIS) | observed + binary, unverified |
| `sensors.tof.vl53l1.so`, `vl53l1_daemon`, `stmvl53l1` module | **drop**; use a mainline IIO driver instead | ToF is on an AP I2C bus, so mainline `drivers/iio/proximity/vl53l0x-i2c.c` (or `vl53l1x-i2c.c`, depending on the real part) can drive it with a DT node; no daemon needed. Today it doesn't work on 4.14 either | spec + observed |
| physical sensor chips | **no mainline drivers needed** | they belong to the SSC on the ADSP; libssc's README says direct access is blocked. Mainline drivers exist for some (`st_lsm6dsx` for LSM6DSO, `mmc5633.c` for MMC5603) but none for TSL2540 or LTR2568, and the AP can't reach their bus anyway | spec |

## Open questions

1. **Why is `/vendor/etc/sensors/config` empty?** `init.amogus.sh` runs
   but its bind mounts (sensors and camera) are not visible. If
   `/mnt/vendor/persist/sensors/registry` were ever lost (persist wiped
   or a fresh unit), would the SSC rebuild the registry without the
   JSON config, and would sensors work? Worth its own ticket for the
   4.14 builds; the persist backup in
   `~/doha/backup-20261110-<test-unit>/` has a copy.
2. **Which files does the sensors PD read at boot, in which order?**
   Needs a trace of `adsprpcd sensorspd` across an ADSP boot, i.e. at
   phone boot (a test build whose `.rc` wraps the daemon in `strace`),
   not an SSR.
3. **ToF part**: does doha carry a VL53L0 (as the DT says) or a VL53L1
   (as the blobs assume)? Reading the chip ID over I2C on `i2c-1`
   address `0x29` would settle it; not done (writes nothing, but it is
   bus traffic to a device with no driver).
4. **Was leaving out `sensors.moto.so` deliberate?** If installed, it
   would expose the CapSense SAR channels to Android. Does the modem's
   SAR backoff need them (`vendor.ril.radio.sar_sensor_distance` is
   `-1` six times here)?
5. **Payloads of the `mot_*` and algorithm sensors**: not decoded. Needed
   only if a non-Android userspace should offer Motorola gestures.
6. **Does `sensors.ssc.so` survive an ADSP SSR?** It registers an SSR
   handler (observed in its start-up), but an SSR was not triggered.
7. **SM6125 ADSP on mainline**: can `qcom,sm6115-adsp-pas` boot doha's
   ADSP firmware, and is the fastrpc node secure or non-secure on this
   SoC? Belongs to #87.
