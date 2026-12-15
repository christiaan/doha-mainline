<!-- Hand-written layer-1 page (#127, #115). Not generated; the generated companion is android.hardware.camera.provider@2.4-service.md. -->

# Camera stack (SM6125 "trinket", Moto G8 Plus doha)

Layer 1 (interfaces only) for the camera. Sources: the installed LineageOS
24.0 `out/` tree (init `.rc`, VINTF, build props, `vendor/etc/camera/*`),
the dynamic symbol and string data summarised in the generated page
[`android.hardware.camera.provider@2.4-service.md`](android.hardware.camera.provider@2.4-service.md),
our kernel tree (`christiaan/android_kernel_motorola_msm-4.14`, branch
`lts`: UAPI headers in `include/uapi/media/`, driver in
`drivers/media/platform/msm/camera_v2/`, DT in
`arch/arm64/boot/dts/qcom/trinket-doha-camera-overlay.dtsi`), and read-only
`ls`/`cat` on a running unit (XT2019-1, 24.0). No disassembly.

## There is no mm-qcamera-daemon

Ticket #127 assumed the usual Qualcomm split of a HAL plus a separate
`mm-qcamera-daemon`. On doha there is no such binary anywhere in
`vendor/bin`. The old "mm-camera" pipeline (the `mct` media controller and
its sensor, ISPIF, ISP, CPP, stats and imglib modules) is a set of
libraries loaded **inside the camera HAL process**. The thing to replace
is therefore a HAL library, not a daemon.

Processes:

| Process | Runs as | Role |
|---|---|---|
| `vendor.camera-provider-2-4`: `/vendor/bin/hw/android.hardware.camera.provider@2.4-service` | `cameraserver`, groups `audio camera input drmrpc` | Thin, open-source passthrough launcher (32-bit ARM, ~6 KB). Registers the HIDL provider and loads the vendor HAL module. All camera hardware access happens in its address space. |
| `cameraserver` | `cameraserver` | AOSP framework service. Talks HIDL to the provider. Not vendor code. |

The init stanza (class `hal`, `interface android.hardware.camera.provider@2.4::ICameraProvider legacy/0`,
`ioprio rt 4`, `capabilities SYS_NICE`, task profiles
`CameraServiceCapacity MaxPerformance`) is reproduced on the generated
page. The provider is a **32-bit** process, so every camera library that
matters is under `/vendor/lib`; `/vendor/lib64` has the AOSP HIDL
libraries only (no `libmmcamera_*`, no sensor libraries).

## HAL and HIDL names

- Provider: `android.hardware.camera.provider@2.4::ICameraProvider`,
  instance `legacy/0` (declared in `/vendor/etc/vintf/manifest.xml`).
  The launcher links the device interfaces `android.hardware.camera.device@1.0`
  and `@3.2`, `@3.3`, `@3.4`, `@3.5` and `camera.common@1.0`. The
  `@3.6` and `@3.7` libraries exist in the tree but the provider does not
  link them, so the provider reaches HAL3 up to 3.5.
- Mapper: it also links `android.hardware.graphics.mapper@2.0`, `@3.0`
  and `@4.0` (declared by the QTI display HAL), plus
  `android.hidl.allocator@1.0` and `android.hidl.memory@1.0`.
- Uses `/dev/vndbinder` (vendor binder), property `ro.vendor.camera.provider24.disable_mem_init`.
- The vendor HAL module is the legacy `hw_module_t` library
  **`/vendor/lib/hw/camera.trinket.so`** (id `camera`, name suffix =
  platform `trinket`, loaded through `libhardware`). It is the QCamera2 HAL
  (1.5 MB; the provider links both the HAL1 and HAL3 device interfaces). The launcher never
  names it; the generated page's closure list only shows it because the
  generator was told to start from it (see `EXTRA_DAEMONS` in
  `tools/blob-interfaces.py`).

## Libraries in the closure

`camera.trinket.so` pulls in (NEEDED or named) 65 proprietary libraries
under `/vendor/lib`. The generated page lists each with its interfaces.
Grouped by role:

- Media controller and pipeline modules: `libmmcamera2_mct`,
  `libmmcamera2_mct_shimlayer`, `libmmcamera2_sensor_modules`,
  `libmmcamera2_iface_modules` (ISPIF/VFE interface), `libmmcamera2_isp_modules`,
  `libmmcamera2_pproc_modules`, `libmmcamera2_cpp_module`,
  `libmmcamera2_c2d_module`, `libmmcamera2_imglib_modules`,
  `libmmcamera2_pp_buf_mgr`, `libmmcamera_ppbase_module`,
  `libmmcamera_vstab_module`, `libmmcamera_eztune_module`,
  `libmmcamera_tuning`, `libmmcamera_tuning_lookup`, `libmm-qcamera`,
  `libmmcamera_interface`.
- 3A and stats: `libmmcamera2_stats_modules`, `libmmcamera2_stats_lib`,
  `libmmcamera2_stats_algorithm`, `libmmcamera2_q3a_core`,
  `libmmcamera2_is`, `libmmcamera_pdaf`, `libmmcamera_pdafcamif`,
  `libmmcamera_paaf_lib`, `libmmcamera_tintless_algo`.
- Image algorithms: `libmmcamera_imglib`, `libmmcamera_facedetection_lib`,
  `libmmcamera_faceproc`, `libmmcamera_faceproc2`, `libmmcamera_hdr_gb_lib`,
  `libmmcamera_depth_map`, `libdepthmapwrapper`, `libmmcamera_quadracfa`,
  `libmmcamera_stillmore_lib`, `libseemore`, `libmmcamera_sw2d_lib`,
  `libmmcamera_ppeiscore`, `libmmcamera_sat_test_lib`,
  `libremosaic_daemon`, `libmmcamera2_frame_algorithm`.
- JPEG: `libmmjpeg_interface`, `libmmjpeg`, `libqomx_core`,
  `libqomx_jpegenc`, `libqomx_jpegenc_pipe`, `libqomx_jpegdec`,
  `libmmqjpeg_codec`, `libmmqjpegdma`, `libjpegehw`, `libjpegdhw`,
  `libjpegdmahw`.
- 2D and GPU: `libmmlib2d_interface`, `libC2D2`, `libc2d30_bltlib`,
  `libadreno_utils`, `libgsl`.
- Motorola additions: `libmot_gpu_mapper`, `lib_motsensorlistener`,
  `libmotimager_utils`, `libmot_lux_standardization`, `libmot_afd`.
- Debug and helpers: `libhal_dbg`, `libmmcamera_dbg`,
  `libmmcamera_thread_services`.

**Not in the static closure: per-module libraries.** The sensor, EEPROM,
actuator, flash and chromatix libraries are opened at run time by a name
built from the camera config XML (below), so they never appear as NEEDED
or as a literal string. They are all 32-bit under `/vendor/lib`:

- `libmmcamera_<SensorName>.so`, `libmmcamera_<EepromName>_eeprom.so`
  (EEPROM libraries of the Motorola modules follow `libmmcamera_mot_<x>_eeprom.so`;
  the s5k5e9 one is `libmmcamera_s5k5e9_eeprom.so`, no `mot_`),
  `libactuator_<ActuatorName>.so`, `libflash_<FlashName>.so`
  (only `libflash_pmic.so` exists),
  `libchromatix_<ChromatixName>_*.so` (about 20 per sensor: common,
  preview, snapshot, video, hfr_60/120/240, zsl 3A, cpp_* variants,
  postproc), plus shared `libmmcamera_eeprom_util.so`.
- Naming rule from the XML's own comment block: sensor and EEPROM and
  actuator and flash libraries follow the patterns above, and the
  chromatix XML (`etc/camera/<ChromatixName>.xml`) lists the chromatix
  library names.
- ToF: `/vendor/lib{,64}/sensors.tof.vl53l1.so` and
  `libvl53l1_daemon.so`; the HAL names `sensors.tof.vl53l1.so` as a string.

## Device nodes

All nodes are `0660 system:camera` (ueventd patterns `/dev/video*`,
`/dev/media*`, `/dev/v4l-subdev*`, `/dev/jpeg*`). The HAL formats
`/dev/media%d`, `/dev/video%d` and `/dev/%s` paths at run time and walks
them, so it does not rely on fixed numbers. Also used: `/dev/ion`
(buffers), `/dev/vndbinder`, `/sys/devices/soc0/soc_id`,
`/sys/devices/system/cpu/present`.

Observed on a running unit (24.0, XT2019-1). Minor numbers can shift with
probe order, match by name from `/sys/class/video4linux/*/name`.

| Node | Name (sysfs `name`) | What it is |
|---|---|---|
| `/dev/media0`..`media4` (major 247) | n/a | Media controller devices (five on this unit; which is which isn't recorded here, the HAL scans them) |
| `/dev/video0` | `sde_rotator` | Display rotator (not camera proper) |
| `/dev/video1` | `msm-config` | Camera server/config node: carries the `VIDIOC_MSM_CAMERA_PRIVATE_IOCTL_CMD` (`msmb_camera.h`) and the V4L2 event channel of the whole stack. mm-camera's `mct` opens it first. |
| `/dev/video2` | `msm_jpegdma` | JPEG DMA engine (`msm_jpeg_dma.h`, V4L2 m2m style) |
| `/dev/video3`..`video6` | `msm-sensor` | One V4L2 node per camera session, four on this phone (four on this phone, matching the four sensor slots; the exact role is not verified) |
| `/dev/video32`, `video33` | (empty name) | Unnamed; most likely the video codec (msm_vidc) nodes, not camera |
| `/dev/jpeg0` (major 503) | n/a | JPEG encoder (`msm_jpeg.h`: `MSM_JPEG_IOCTL_*`; sysfs name not checked). ueventd also grants `jpeg1`, `jpeg2`, `gemini0`. |

### v4l-subdev map (same order on probe, 25 nodes on this unit)

| Subdev | `name` | Kernel driver dir (`camera_v2/...`) | UAPI header and ioctl family |
|---|---|---|---|
| 0 | `msm_cci` | `sensor/cci/msm_cci.c` | `VIDIOC_MSM_CCI_CFG` (private `msm_cci.h`): I2C reads and writes on CCI masters 0 and 1 |
| 1, 2, 3 | `msm_csiphy` (phy 0, 1, 2) | `sensor/csiphy` | `msm_cam_sensor.h`: `VIDIOC_MSM_CSIPHY_IO_CFG` |
| 4, 5, 6 | `msm_csid` (csid 0, 1, 2) | `sensor/csid` | `msm_cam_sensor.h`: `VIDIOC_MSM_CSID_IO_CFG` |
| 7 | (missing: no subdev at index 7) | | |
| 8 | `msm_actuator` | `sensor/actuator` | `msm_cam_sensor.h`: `VIDIOC_MSM_ACTUATOR_CFG` |
| 9, 10, 11, 12 | `msm_eeprom` (cell 0..3) | `sensor/eeprom` | `msm_cam_sensor.h`: `VIDIOC_MSM_EEPROM_CFG` |
| 13 | `msm_camera_flash` | `sensor/flash` | `msm_cam_sensor.h`: `VIDIOC_MSM_FLASH_CFG`, `_LED_DATA_CFG`, `_QUERY_DATA` |
| 14 | `msm_sensor_init` | `sensor/msm_sensor_init.c` | `msm_cam_sensor.h`: `VIDIOC_MSM_SENSOR_INIT_CFG` (userspace feeds probe data for each module) |
| 15 | `cpp` | `pproc/cpp` | `msmb_pproc.h`: `VIDIOC_MSM_CPP_*` (firmware load, stream buffers, clock, config) |
| 16, 17 | `vfe` (vfe0, vfe1) | `isp` | `msmb_isp.h`: `VIDIOC_MSM_ISP_*` (streams, buffers, AXI, stats, dual-sync), `VIDIOC_MSM_VFE_REG_CFG` |
| 18 | `msm_ispif` | `ispif` | `msmb_ispif.h`: `VIDIOC_MSM_ISPIF_CFG`, `_CFG_EXT` |
| 19 | `msm_buf_mngr` | `msm_buf_mgr` | `msmb_generic_buf_mgr.h`: `VIDIOC_MSM_BUF_MNGR_{INIT,GET_BUF,PUT_BUF,BUF_DONE,BUF_ERROR,FLUSH,CONT_CMD,DEINIT,IOCTL_CMD}` |
| 20 | `msm_cci_intf` | `cci_intf.c` | CCI client interface for the sensor-side calls |
| 21..24 | one per probed sensor, named after the sensor library: `mot_s5kgm1sp_doha`, `mot_s5k2x5sp`, `mot_s5k5e9`, `mot_ov16885` | `sensor/msm_sensor_driver.c` | `msm_cam_sensor.h`: `VIDIOC_MSM_SENSOR_CFG`, `_GET_SUBDEV_ID`, `_RELEASE`, `_GET_AF_STATUS`; sensor data structs in `msm_camsensor_sdk.h` |

The sensor subdevs come in the order of the DT `cell-index`
(0 rear, 1 front, 2 depth/aux, 3 video/aux), which matches the slot IDs in
the config XML. Also present in the UAPI but not on doha's DT: laser LED
(`VIDIOC_MSM_LASER_LED_CFG`), OIS (`VIDIOC_MSM_OIS_CFG`), IR cut/LED. Doha
has no OIS node.

How the pieces tie together (from the DT and headers, not from the
binaries): userspace first sends each module's probe description through
`msm_sensor_init`; the kernel then creates a sensor subdev bound to the
CSIPHY/CSID indexes, CCI master, EEPROM, actuator and flash named in the
DT's sensor node. The HAL then drives streaming by opening the `msm-config`
node and the session node and issuing ISPIF, CSID, CSIPHY, VFE and CPP
configuration through the subdevs above.

## Kernel DT (`trinket-doha-camera-overlay.dtsi`)

One file for every doha board revision (EVT1, EVT2, DVT2 all include
`trinket-doha-common-overlay.dtsi`, which includes it). It sets clock rates
for CSIPHY and VFE, the rear flash (PMI632 flash/torch/switch), four
EEPROM nodes and four `qcom,camera` nodes. It names no sensor model and no
I2C slave address: sensor identity comes from userspace (above).

| `qcom,camera@N` | Role | CSIPHY / CSID | CCI master | Mount angle | Extras |
|---|---|---|---|---|---|
| 0 | rear main | 0 / 0 | 0 | 90 | EEPROM 0, actuator (CCI master 0), rear flash |
| 1 | front | 2 / 2 | 1 | 270 | EEPROM 1 |
| 2 | depth (aux, `sensor-position` 0) | 1 / 1 | 1 | 90 | EEPROM 2 |
| 3 | video, second rear aux | 2 / 2 | 0 | 0 | EEPROM 3, rear flash |

Supplies and GPIOs: `cam_vio` from regulator L12A at 1.8 V for the
EEPROMs and sensors; per-slot GPIO groups for MCLK, reset, AF, AVDD, DVDD
(rear on tlmm 34/48/47/49/45; other slots have their own tables). Front
and video slots both use CSIPHY/CSID 2 (the XML's `ComboMode` is 0 for both).

ToF: `stmvl53l0@29` on `qupv3_se3_i2c` (`compatible = "st,stmvl53l0_i2c"`,
GPIOs `TOF_XSHUTDOWN` tlmm 57, `TOF_VANA` 70, `TOF_INT` 58), driven by
the out-of-tree module `stmvl53l1.ko` (loaded on the unit). It is outside
the CCI/V4L2 stack; the HAL reaches it through `sensors.tof.vl53l1.so`.
Build prop `persist.vendor.camera.tof.direct=1` selects direct ToF use.
See `docs/VARIANT-AUDIT.md` for the variant risk.

## Config files and properties

- `persist.vendor.camera.customer.config=camera_config_doha.xml`
  (set in `device/motorola/amogus_doha/props/build_doha.prop`) selects
  the file in `/vendor/etc/camera/`. The file lives in the device tree
  (`rootdir/vendor/etc/camera/camera_config_doha.xml`, community init
  commit "amogus_doha: Init"), not in the Motorola blob tree. It is Qualcomm's
  `CameraConfigurationRoot` schema: up to 10 `CameraModuleConfig` nodes,
  each with `CameraId` (slot 0..3), `SensorName`, `ActuatorName`, `EepromName`,
  `FlashName`, `ChromatixName`, `Position` (`BACK`, `FRONT`, `BACK_AUX`),
  `MountAngle`, a `CSIInfo` (CSID core, lane mask, lane assign, combo mode)
  and a `LensInfo` (focal length, f-number, view angles, focus range).
- `/vendor/etc/camera/`: per-sensor tuning `mot_<sensor>_chromatix.xml`
  (`mot_ov16a1q_rear_`, `mot_ov16e10_sofiarow_` variants exist),
  `dual_golden.bin`, `dual_golden_sofiar.bin`, `dual_golden_doha.bin` (2 KB
  dual-camera calibration reference), `cameraconfig.txt` (a few stream-type
  lines), and the other `camera_config_<device>.xml` files.
- Persisted data: `/mnt/vendor/persist/camera/dualcal/dual_cal_data.bin`
  (dual calibration), `/data/vendor/camera/` (created by init, mode 0770
  `camera:camera`; dumps and logs), `/data/vendor/misc/imager/`,
  `/data/vendor/gpu/`, `/data/vendor/camera/pdaf_cali_dump.bin`.
- Properties (all `persist.vendor.camera.*` unless noted; read by the HAL
  and its libraries, nearly all are debug or tuning switches): the
  functional ones are `customer.config`, `expose.aux` (1 on doha: expose
  the auxiliary cameras to the framework), `tof.direct` (1), `dualcam.*`
  (`override`, `idsyncoff`), `hwsync.enable`, `eis.enable`, `gyro.*`,
  `pdaf.*`, `cal.*`, `led.*` (flash current), `fastaec`, `feature.*`,
  `imglib.*`; debug ones `hal.debug`, `global.debug`, `sensor.debug`,
  `cpp.debug.mask`, `dumpimg`, `dumpmetadata`, `debug.logfile`.
  Plus `ro.vendor.camera.provider24.disable_mem_init` and
  `debug.camera.mf*`. The generated page lists every name found.
- The framework side adds `vendor.camera-provider-2-4` and `cameraserver`
  to the service list (`init.svc.*`).

## Sensors per variant

Doha's config names **four modules, one per slot**, and the same file is
used for every board revision and SKU. Nothing in the ROM picks a different
module for XT2019-1 vs XT2019-2, or for different module suppliers: the
DT is shared (EVT1, EVT2, DVT2), the config property is a fixed build prop,
and the vendor tree has exactly one sensor library per slot for doha.

| Slot | Position | Sensor lib (`libmmcamera_<name>`) | EEPROM | Actuator | Flash | Chromatix | Lens (from XML) |
|---|---|---|---|---|---|---|---|
| 0 | BACK (main), 90 deg | `mot_s5kgm1sp_doha` (Samsung S5KGM1, 48 MP class) | `mot_s5kgm1sp` | `mot_dw9767` | `pmic` | `mot_s5kgm1sp_chromatix` | 4.71 mm, f/1.7, 67 x 53 deg |
| 1 | FRONT, 270 deg | `mot_s5k2x5sp` (Samsung S5K2X5, 25 MP class) | `mot_s5k2x5sp` | none | none | `mot_s5k2x5sp_chromatix` | 3.81 mm, f/2.0 |
| 2 | BACK_AUX (depth), 90 deg | `mot_s5k5e9` (Samsung S5K5E9, 5 MP) | `s5k5e9` (no `mot_`) | none | none | `mot_s5k5e9_chromatix` | 1.98 mm, f/2.2 |
| 3 | BACK_AUX (video, second rear aux), 0 deg | `mot_ov16885` (OmniVision OV16885, 16 MP) | `mot_ov16885` | none | `pmic` | `mot_ov16885_chromatix` | 2.24 mm, f/2.2 |
| ToF | n/a (I2C, not CCI) | `sensors.tof.vl53l1` | | | | | ST VL53L1 laser AF |

Confirmed on the unit: the four sensor subdevs are exactly
`mot_s5kgm1sp_doha`, `mot_s5k2x5sp`, `mot_s5k5e9`, `mot_ov16885`; there
is one actuator node and one flash node. Marketing names (48 MP main,
16 MP action/ultra-wide, 5 MP depth, 25 MP front, laser AF) fit the
chip classes but come from outside the tree.

Sensor libraries in the tree that doha's config does **not** use (they
belong to sibling Motorola devices whose `camera_config_*.xml` also ship):

| Config file | Slots (sensor, position) |
|---|---|
| `camera_config_sofia.xml` | ov16e10 BACK, ov16a1q FRONT, ov02a BACK_AUX (actuator gt9772), s5k4h7 BACK_AUX |
| `camera_config_sofiar.xml` | ov16e10 BACK, ov16a1q FRONT, ov02a BACK_AUX, `s5k4h7_sofiar` BACK_AUX, ov8856 BACK_AUX (actuator dw9714k) |
| `camera_config_sofiap.xml` | s5kgm1sp BACK, ov16a1q FRONT, ov02a BACK_AUX, ov16885 **and** `ov16a1q_rear` both as slot-3 BACK_AUX (a second-source pattern) |
| `camera_config_rav.xml` | ov16e10 BACK, `s5k4h7yx03` FRONT, `ov02a_rav` BACK_AUX, s5k4h7 BACK_AUX |

Libraries `libmmcamera_mot_ov12a10ff` and its chromatix set exist with no
config or XML of any shipped device here. The only doha-specific
sensor library is `mot_s5kgm1sp_doha` (the plain `mot_s5kgm1sp` is the
sofiap variant). Doha's XML has no second-source entries, so a unit with
a different module supplier in a slot (as sofiap models for slot 3) would
not be probed by this ROM; no such doha unit is known, and none could be
tested (only XT2019-1 units were available). Whether XT2019-2 or a
retail SKU used a second source cannot be derived from the ROM's files.

## Open questions for layer 2

- The messages exchanged inside the HAL (HAL command and `mct` event
  types, session/stream lifecycle), the `msm_sensor_init` probe payload
  and per-module calibration formats are not in this page; they need
  runtime observation (strace of `ioctl` on `/dev/video*` and
  `/dev/v4l-subdev*`) rather than the binaries.
- Which of the HAL3 features (3.5 vs 3.2) `camera.trinket.so` really
  implements, and what it does with `sensors.tof.vl53l1.so` without a ToF
  device.
- The CCI hang (#56) is documented in `docs/CAMERA-CCI-HANG.md`.
