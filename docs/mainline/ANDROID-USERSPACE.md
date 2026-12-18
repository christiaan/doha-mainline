# Android 17 userspace on a mainline kernel for doha

Ticket #87, hand-off item 5. Sections 1-11 are the plan, written before
anything was built; section 12 records what M0 built (#158). Nothing has
been booted yet. It says what a "doha on mainline" LineageOS 24.0 device
config needs, which parts become generic AOSP pieces, which stay closed, and
in what order to bring it up. Kernel-side gaps are in `SM6125-STATUS.md`
(cited as "STATUS"), the ADSP draft in `sm6125-adsp.md`, first boot in
`FIRST-BOOT.md`, fingerprint in `docs/clean-room/fingerprint-fpc.md` and
#130.

Evidence levels: **checked** (read in `~/android/doha-24.0` or a cited page),
**guess** (my inference, not verified). Web pages were read through search
snippets only unless noted; several Linaro pages could not be fetched.

## 1. What already exists to copy from

| Project | What it shows | Source |
|---|---|---|
| AOSP `device/linaro/dragonboard` (db845c, SDM845) | AOSP on a near-mainline kernel with Mesa freedreno, `drm_hwcomposer` and `minigbm_msm`; later switched to the generic AIDL allocator/mapper for minigbm | [Linaro blog](https://old.linaro.org/blog/dragonboard-845c-in-aosp), [device/linaro/dragonboard](https://android.googlesource.com/device/linaro/dragonboard/), [CNX](https://www.cnx-software.com/2020/04/08/dragonboard-845c-android-aosp-reference-board-supports-open-source-graphics-mainline-kernel/) |
| Linaro Mesa prebuilts for db845c | Mesa is built outside Soong and dropped in as prebuilts (`TARGET_BUILD_MESA=true`, a README on updating them) | [README_UpdateMesaPrebuilts](https://source.devboardsforandroid.linaro.org/plugins/gitiles/linaro-vendor-package/+/fbe06e33f4c4081ed91d6b54e796c1a0872aacd1/src/db845c/mesa_prebuilt/README_UpdateMesaPrebuilts) |
| AOSP-on-mainline for Pixel 3 / Poco F1 (Linaro) | The closest precedent for a phone: sdm845 forms factor devices on a mainline kernel | [Linaro blog](https://old.linaro.org/blog/aosp-on-pixel3-pocof1-running-aosp-with-mainline-kernel-on-form-factor-devices) (page not fetchable from here; title and search listing only) |
| **aospm** (AOSP Mainline) | Community org: generic sdm845 device tree (`android_device_generic_sdm845`), a Qualcomm RIL (`qrild`, `libqril`, `qmic`, `qrtr`, `uqmi`), an AIDL lights HAL, a force-feedback vibrator HAL, health HAL over the mainline SMB2 charger and gauge. Devices: Poco F1, OnePlus 6, Shift6mq, Fairphone 4. States no active development now; the author calls the RIL "a big mess" | [github.com/aospm](https://github.com/aospm) (fetched) |
| Mesa on Android CI (Collabora) | Turnip, SkiaVK and Cuttlefish are built for Android in Mesa CI; Turnip on A6xx is described as Vulkan 1.3 conformant | [Collabora](https://www.collabora.com/news-and-blog/news-and-events/mesa-on-android-how-we-brought-turnip,-skiavk,-and-cuttlefish-to-ci.html) |
| Collabora, "Android: enabling mainline graphics" | Why `drm_hwcomposer` exists: mainline has no HWC API, so a HAL bridges KMS | [Collabora](https://collabora.com/news-and-blog/blog/2017/03/29/android-enabling-mainline-graphics) |
| Cuttlefish in our own tree | A maintained `drm_hwcomposer` + minigbm config, the template for `device_vendor.mk` lines | `device/google/cuttlefish/shared/graphics/` (checked) |
| GloDroid | Android on mainline-kernel SBCs with Mesa; not read in detail | [slides](https://www.slideshare.net/GlobalLogicUkraine/embedded-webinar-12-glodroid-or-boosting-true-open-source-android-stack-development) |

I found no LineageOS-on-mainline for sm6115 or sm6125. The aospm sdm845 work
is the only phone precedent, and it is stale, so assume we do the integration
ourselves against Android 17.

## 2. Facts about our Android 17 tree (checked)

`~/android/doha-24.0` contains:

- `external/drm_hwcomposer` with both `hwc/` and `hwc3/` (the AIDL
  composer3 service) and `external/minigbm` with `msm.c` (UBWC combinations
  included), `dma_heap.c`, and a `gralloc.minigbm_msm` target in
  `Android.bp`.
- `external/mesa3d` at **26.1.0-devel**. Its `freedreno_devices.py` lists
  `GPUId(610)` with the `a6xx_gen1_low` props (same entry as 605/608/612,
  with the comment "TODO: Test it, based only on libwrapfake dumps"). But its
  Soong files (`Android.bp`, all `Android.bp` under the tree) have **no
  freedreno or turnip module**: AOSP's Soong Mesa only builds a few drivers
  (the gfxstream/virtgpu family and software ones). So Mesa for A610 has to
  come from an out-of-tree meson build, as Linaro does for db845c.
- AIDL versions in `hardware/interfaces` (latest frozen): graphics composer3
  v5, allocator aidl v5, health aidl v5, power aidl v7, sensors aidl v3.
  The HIDL graphics composer 2.1-2.4, mapper 2.0-4.0 and allocator 2.0-4.0
  directories are still present, as are HIDL keymaster 3.0-4.1.
- `device/motorola/amogus` (BoardConfig, `device.mk`): AVB on, EROFS vendor,
  dynamic partitions in `mot_dynamic_partitions` for the other amogus
  devices but **not for doha** (`amogus_doha/device.mk` sets
  `TARGET_USES_DYNAMIC_PARTITIONS := false`; doha's GPT has physical
  `system_a/b` and `vendor_a/b` and no `super`, see section 12), `androidboot.boot_devices=soc/4744000.sdhci`,
  `include device/lineage/sepolicy/libion/sepolicy.mk`, and a soong config
  `libui,legacy_gralloc` so the framework uses the vendor's gralloc 2/3
  mapper (comment at `device.mk:86-90`). Power is
  `PRODUCT_USES_PIXEL_POWER_HAL`. Kernel prebuilt in `device/motorola/amogus-kernel`.

So the graphics frameworks are in the tree. The gap is Mesa for Adreno, the
device config, and a kernel.

## 3. Strategy decisions

1. **Not GKI.** Mainline here is `v7.4-rc5` (STATUS and #87), with doha
   patches. Android 17 requires GKI only for devices launching with it; a
   community port on a 2019 device is outside that, and the vendor-module and
   KMI machinery would add cost for no gain (**guess**: no CTS/GMS
   certification is a goal). Do build the kernel with Android's
   required config fragments so that Android's init, binder, SELinux,
   f2fs/erofs, incremental-fs, `fs-verity`, zram, eBPF (netd needs it, Android
   17 requires the BPF programs to load) work. Start from
   `arch/arm64/configs/gki_defconfig` of android-mainline as the checklist,
   plus `kernel/configs/<ver>/android-base.config` and
   `android-recommended.config` from `kernel/configs` (**guess**: path; check
   in `~/android/doha-24.0/kernel/configs`).
2. **Plain boot, not generic ramdisk.** ABL boots a Motorola `boot.img`
   (header version per FIRST-BOOT.md; the dtbo overlay "sink" must stay).
   Keep the existing A/B layout, `boot` + `dtbo` + `vbmeta` and the
   dynamic-partition `super`. Put the Android ramdisk (first-stage init with
   `/lib/modules` loaded in first stage) in `boot` or `vendor_boot`
   (**guess**: ABL accepts header v3/v4 since the stock Android 10-11 image
   is v2; check FIRST-BOOT.md and the stock `boot` header before choosing;
   header v2 with the ramdisk inside boot is the known-good path, used by
   today's builds).
3. **Modules vs built-in.** First milestones: build everything that matters
   for first-stage mount in (eMMC, PM6125 regulators, USB gadget), the rest
   as modules in `vendor_ramdisk`/`vendor`, loaded by `modules.load`
   (BOARD_VENDOR_KERNEL_MODULES). Same mechanism as today's 4.14 build,
   so the existing `rootdir` module lists can be reused as a template.
4. **Keep the stable build unchanged.** The mainline config is a new product
   (`amogus_doha_mainline`). The plan was to share `device/motorola/amogus_doha`
   makefiles through an `inherit-product`; M0 does not, since everything
   in those makefiles is for the 4.14 kernel and the vendor blobs
   (section 12).
   Do not touch the 4.14 product in `doha-lineage`; keep the mainline
   manifest on its own branch (e.g. `lineage-24.0-mainline`) and its own
   source tree copy per the reflink layout (`~/android/doha-24.0-mainline`).

## 4. Graphics

### Stack

```
SurfaceFlinger (HWC3 AIDL client)
  -> android.hardware.composer.hwc3-service.drm   (external/drm_hwcomposer/hwc3)
       -> libdrm / KMS atomic on /dev/dri/card0   (msm_dpu, DPU 5.4 + DSI)
  -> gralloc: minigbm_msm, allocator+mapper AIDL (external/minigbm)
  -> Vulkan/GLES: Mesa freedreno (GLES, EGL) + turnip (Vulkan) on /dev/dri/renderD128
```

### Kernel requirements (STATUS)

- Display: DPU/DSI are upstream; both panel drivers are done (PR #136
  generated them). A framebuffer is acceptable for the first Android boots.
- GPU: `a6xx_catalog.c` has a610 with `a610_zap.mdt`; **missing**: `gpu`
  node, adreno SMMU, OPP, and sm6125 interconnect (STATUS). Without
  interconnect the GPU may run if the bootloader left the buses up, but
  this is a **guess**; expect to need item 3 of the hand-off.
- `a610_zap.mdt` is a Motorola-signed ZAP shader from the vendor partition.
  It is closed firmware and a non-redistributable blob in the same sense as
  the other vendor blobs, installed to `/vendor/firmware/` (**guess**: path
  depends on how `msm` looks it up, `qcom/` via `firmware-name` in DT).
  Without it the A610 cannot leave secure mode on a locked-down TZ; this is the
  single biggest GPU dependency. A610 has no GMU (Mesa MR 20966 text
  and the kernel patches say it is "cut-down"), which simplifies the kernel side.

### drm_hwcomposer

- Use the **hwc3** build (AIDL `IComposer` v5 in this tree), as Cuttlefish
  does: package `com.android.hardware.graphics.composer.drm_hwcomposer`
  (checked in `cuttlefish/shared/graphics/device_vendor.mk:53`), plus the
  properties `vendor.hwc.drm.device=/dev/dri/card0` and, if fences misbehave,
  `ro.vendor.hwc.drm.present_fence_not_reliable=true`.
- Known risk: drm_hwcomposer is sensitive to the DPU's plane and
  color-pipeline properties. A db845c issue shows a HEAD that stopped
  booting to display on v6.4 ([drm-hwcomposer #76](https://gitlab.freedesktop.org/drm-hwcomposer/drm-hwcomposer/-/issues/76)).
  DPU 5.4 has few planes (SSPP: **guess** 4-5 on SM6125; check `dpu_5_4_sm6125.h`),
  so most layers will be client-composited by SurfaceFlinger on the GPU;
  fine.
- Android 17 needs only HWC3 (AIDL). No HWC2 HIDL shim is needed.
  The current 4.14 build uses `legacy_gralloc`; the mainline product removes
  that soong config so the stock AIDL path is used.

### Gralloc: minigbm_msm

- Use `gralloc.minigbm_msm` with the AIDL allocator v2+ and AIDL mapper
  (`stable-c`) as db845c did. minigbm's `msm.c` allocates through GBM/DRM
  dumb/`DRM_IOCTL_MSM_GEM_NEW`, so it runs with the msm DRM driver.
- Buffers come from the msm GEM or from **dma-heaps** (`dma_heap.c` is in
  minigbm); see section 8. Qualcomm UBWC layout is supported by `msm.c`
  but A610 has `has_8bpp_ubwc = False` in Mesa's table only for newer gens;
  start with linear to avoid a UBWC mismatch between DPU and GPU, enable
  UBWC later (**guess**: DPU 5.4 UBWC version 2.0, highest bank bit 13 from
  Mesa `highest_bank_bit = 13`; needs matching `ubwc_swizzle`).
- Alternatives: `gbm_mesa` (Mesa's GBM gralloc, GloDroid style) gives the
  same buffers with less AOSP-specific code but is not in this tree.
  Decision: minigbm because it is in the tree and used by Cuttlefish.

### Mesa freedreno / turnip for A610

- Status of "a6xx gen1": Mesa carries `a6xx_gen1_low` for 605/608/610/612.
  The GLES/EGL side (freedreno gallium a6xx) works on A610 in postmarketOS
  class projects; I have **no verified report** of a current Mesa passing
  tests on A610. Turnip on A610 was reported working but at a low Vulkan
  version: an Android 12 phone with A610 and Mesa 23.3 showed Vulkan 1.0.255
  ([mesa #9453](https://gitlab.freedesktop.org/mesa/mesa/-/issues/9453));
  Android 17's CDD wants Vulkan 1.1 for a certified device, but a community
  build only needs it for apps that demand it. Plan for **GLES first**, and treat
  Vulkan as optional. HWUI's default renderer on 17 is Skia GL or SkiaVK
  depending on the product: HWUI picks SkiaVK only when
  `ro.hwui.use_vulkan` is true (checked, `Properties.cpp`), and the build
  sets that property from `TARGET_USES_VULKAN` (`sysprop_config.mk`); the
  product sets it false (M5, section 16).
- Build (done in M5, section 16): Soong has no freedreno recipes
  (checked again: the generated `Android.bp` files in `external/mesa3d`
  only cover gfxstream and lavapipe), so Mesa is built with its own
  Android flow, meson + the NDK, by `mainline/android/mesa/build-mesa.sh`
  from the tree's `external/mesa3d` (26.1.0-devel), and imported as
  `cc_prebuilt_library_shared` by `build.sh sync`. Nothing is checked in;
  the script rebuilds it in under a minute.
- Install names: `/vendor/lib64/egl/libEGL_mesa.so`, `libGLESv2_mesa.so`,
  `libGLESv1_CM_mesa.so` and their `libgallium_dri.so`,
  `/vendor/lib64/hw/vulkan.freedreno.so`; `ro.hardware.egl=mesa`,
  `ro.hardware.vulkan=freedreno`. 64-bit only: M0 dropped the 32-bit ABI
  (section 12), so one build.
- Fallback if A610 GLES fails: `llvmpipe`/`softpipe` or SwiftShader
  (`ro.hardware.egl=angle` + `swiftshader`) gives a booting UI so the rest of
  bring-up is not blocked. Cuttlefish already uses this path, and so did
  this product until M5 (section 12).

## 5. Generic HALs

| Area | Mainline-friendly choice | What it needs from the kernel | Effort | Notes |
|---|---|---|---|---|
| **Audio** | AOSP `audio.primary` replaced by the **AIDL audio HAL** (`hardware/interfaces/audio/aidl`, `android.hardware.audio.service-aidl.example` or the "default"/`primary` module with tinyalsa) | ASoC sound card; needs ADSP (APR) + a Cirrus cs48l32/cs35l41 machine driver (STATUS: both **done**: ADSP/APR #155, Cirrus machine driver #189) | high | Mixer paths come from a hand-written `audio_policy_configuration.xml` plus a small mixer-path XML, since there is no UCM in AOSP; Android audio HAL has no UCM support (**guess**; upstream tinyalsa + hand-rolled configuration is what db845c uses). First test: speaker playback via tinyplay. Call audio needs a path mainline lacks (STATUS), so voice calls via mainline are the last item |
| **Sensors** | Generic AIDL sensors HAL on top of the **IIO** subsystem (`hardware/interfaces/sensors/aidl` exists; AOSP's `iio-sensors-hal`-like HAL is not in tree, **guess**) | Accel/gyro/proximity/light via IIO drivers | medium | Which sensors doha has: SX933x SAR and VL53L0X (STATUS); the main accel/gyro/ALS are on the ADSP SLPI/sensor hub or I2C? not verified here. If they are ADSP-only, the sensor hub (fastrpc/SSC) is closed and the plan changes. Verify in the downstream DT |
| **Wi-Fi** | `android.hardware.wifi` AIDL (`hardware/interfaces/wifi`) with the generic wifi legacy HAL on **ath10k snoc** (WCN3990) + wpa_supplicant/hostapd from AOSP, via `nl80211` | ath10k_snoc node, `board-2.bin`, `wlan_msa_mem`; **needs modem remoteproc running** (STATUS) | medium once the modem boots | The `wifi.vendor.*` Qualcomm vendor HAL is dropped; ath10k's `cfg80211` is stock. Firmware `wlanmdsp`-style files come from the vendor partition |
| **Bluetooth** | `android.hardware.bluetooth` AIDL default HAL using the HCI user channel (`/dev/hci0`) with the kernel `hci_qca` + serdev | serdev UART node with 4 supplies (done, `BLUETOOTH.md`) | low | WCN3950 firmware `cmnv12.bin`, `cmbtfw12.tlv` in `/vendor/firmware/qca`; the BD address has to be set from `ro.boot.btmacaddr` before use (unconfigured controller). The Qualcomm `btproperty`/`bt_adv` userspace is not needed |
| **Power / thermal** | `PRODUCT_USES_PIXEL_POWER_HAL` is already used; keep it (it writes cpufreq/sysfs hints, not Qualcomm-specific; paths must be re-pointed). Thermal: `android.hardware.thermal` AIDL default HAL with `thermal_info_config` mapping mainline `thermal_zone*` | tsens + thermal zones (STATUS: ours, 15 zones read on hardware), cpufreq (STATUS: ours, scales; #232) | low-medium | Power HAL `power.stats` can start empty |
| **Health / battery** | **Default health AIDL** (`android.hardware.health-service.example` style) reading `/sys/class/power_supply` | A `power_supply` for the battery. The PMI632 driver (#153) is built into the Android kernel since #302, report only, with a capacity estimated from the voltage. **No QG (fuel gauge) driver**, so no current, charge counter or cycle count (`PMI632-CHARGER.md`) | medium (level: built, not run yet; charging: open) | aospm used exactly this over the SMB2 driver. For early milestones set `ro.charger.disable_init_blank`, report a static battery via a `dummy` power_supply (kernel `test_power`), then replace |
| **Camera** | None (as the task says). Provide only `android.hardware.camera.provider` absent; remove camera features from the manifest and `PRODUCT_COPY_FILES` feature XML | none | trivial | Apps that need a camera will see none. STATUS puts CAMSS far away |
| **Codecs** | Software `c2.android.*` only at first. Later Codec2 V4L2 (`android.hardware.media.c2` with `libcodec2_v4l2`, in `external/v4l2_codec2` if present, **guess**) on the **Venus** driver | Venus on SM6125: **missing** (STATUS) | low now, high later | Not needed for first usable phone; video playback runs in software |
| **Vibrator** | AIDL vibrator HAL using forcefeedback input (like aospm's `vibrator-ff`) | AW8695 driver (STATUS: missing; `aw86927` is a different chip) | medium | Or `qcom,qpnp-vibrator-ldo` on PMI632 if the on-board LRA path is used instead |
| **Lights** | AIDL lights HAL writing `/sys/class/backlight` and `leds` (aospm lights HAL as example) | Backlight is panel/DSI based; check panel drivers expose `backlight` | low | |
| **USB** | `android.hardware.usb` + `usb.gadget` AIDL default (ConfigFS). Mainline gadget needs `usb_gadget` configfs functions `ffs.adb`, `mtp`, `ptp`, `rndis`, `midi` | dwc3 peripheral, PMI632 typec (STATUS) | low | This is how adb works at M0 |
| **NFC** | Keep AOSP NFC stack with the NXP HAL (NQ-NCI): closed `nfc_nci.nqx` vs mainline `nxp-nci` ioctl-less driver | STATUS: partial | low-medium (later) | |
| **Gatekeeper / Keymint** | See section 6 | | | |

## 6. What stays closed, and how it plugs in

### Modem, RIL, IMS

**Status (#222):** the clean-room radio service (qcom-open-daemons `radio-hal-open`, pinned in `mainline/userspace/pins.txt`) runs in the product and the modem goes online (SMEM item 134, kernel patch 0072; `MODEM.md`, "Bringing the modem online (#222)"). Tested without SIM: emergency-only service state. **SIM session 2026-12-16 (image p1216d):** SIM, registration, outgoing and incoming call, SMS send and the hearing side of call audio work; the far side did not hear us then (microphone bias missing), but does since image p1219c (`AUDIO.md` section 5); answering, rejecting, receiving SMS, data (#229) and SIM re-insert are untested. Details: `MODEM.md`, "SIM session of 2026-12-16".

**No "Emergency calls only" text while emergency calls are blocked (#295).** The radio service's emergency call guard refuses emergency calls, so Android must not offer them. Overlay `config_dohaNoEmergencyCallsOnlyText=true` (`mainline/android/device/motorola/amogus_doha_mainline/overlay/.../config.xml`) makes the carrier text say "No service" (the `lockscreen_carrier_default` string, so it is translated) instead of `emergency_calls_only`, in the status bar, lock screen and quick settings. Patches: `patches/frameworks/opt/telephony/0001` (ServiceStateTracker and CarrierDisplayNameResolver, which build the carrier name) and `patches/frameworks/base/0002` (the config bool, and SystemUI's `CarrierTextManager`, which also appends the string itself). Only the text changes: service state (`STATE_EMERGENCY_ONLY`), the emergency dialer button, number lists and call logic are untouched. Settings' "Service state" already says "Out of service". Not covered: the Phone app's hidden RadioInfo screens (`radioInfo_service_emergency`). **Switch off** when emergency calls work: remove the bool from the overlay (the patches then change nothing). Needs a build (patches are applied by `build.sh sync`); untested on the phone.

- **Mainline path.** Remoteproc `qcom_q6v5_pas` boots MPSS from firmware in the
  vendor partition; `qrtr` and glink/smd connect it to Linux; IPA needs its
  own node (STATUS). No Qualcomm kernel service stack from 4.14 (msm
  ipc_router, `diag`, `rmnet` data driver, `ipa` Qualcomm fork) is carried over.
- **Userspace (Android side).** The vendor RIL `libril-qc-hal-qmi` and the
  `qcrild` family depend on QMI over the *old* `/dev/socket/qmux_radio` and
  Qualcomm's `libqmi_cci` + `qmuxd`/`netmgrd` and, for IMS, on proprietary
  `ims` and `imsrtp`; these assume the downstream `ipc_router` socket
  family AF_MSM_IPC (27) and `/dev/rmnet_ctl`. On mainline the router is
  `AF_QIPCRTR` (42). The vendor binaries use the msm-ipc socket and **will not
  work unmodified** (**guess**, but consistent with the aospm experience that
  they wrote their own `qrild`).
- **Options, ranked.**
  1. **Our clean-room code** (`~/qcom-open-daemons`: `crates/qmi`,
     `crates/qrtr`, `daemons/netmgrd`, `libs/mdmdetect`). It already speaks QRTR
     and QMI and has a `netmgrd` for data. Extend it to a small Android
     RIL: implement `android.hardware.radio.*` AIDL (modem, sim, data,
     network, messaging, voice) over QMI (NAS, WDS, DMS, UIM, WMS, VOICE).
     This is what aospm's `qrild`/`libqril` does, so use it as design reference
     (licence permitting, read it before copying; unknown here).
     Effort: **very high** for full telephony, **medium** for SIM +
     registration + SMS + data.
  2. **Shim the vendor RIL** by providing a compatibility layer that maps
     `AF_MSM_IPC` calls to `AF_QIPCRTR` via LD_PRELOAD or a patched
     `libqmi_cci`. Fastest to try, fragile, and the vendor stack carries
     its own dependency chain (`qmuxd`, `time_daemon`, `cnd`, `dpmd`,
     `qti` services) (**guess**).
  3. oFono/ModemManager are not Android-integrated; skip.
- **IMS/VoLTE, VoWiFi.** Closed Qualcomm `ims` runs on top of the vendor
  QMI; IMS registration needs the IMS data-channel `rmnet`, the MBN
  carrier configs (`mbn_fallback` in our device tree) and carrier
  provisioning. On mainline this is the highest-risk item: no known
  open path. Put calls on CS fallback / 3G if the carrier still allows it
  (**NL carriers have shut down 2G/3G, so likely not**; the owner's
  carriers are Dutch). Plan to ship with SMS and data and **voice only
  if IMS works**; treat voice as stretch.
- **Data path.** `netmgrd`'s clean-room version needs `rmnet`
  (mainline `rmnet` + IPA in the kernel, **not** downstream `rmnet_data`).
  STATUS: the IPA node is a modem-milestone item.
- **Voice audio** needs the modem-to-ADSP path mainline lacks (STATUS).

### Fingerprint (#130, Route A)

- Chosen route: our Rust `qseecom` crate loads `fpctzapp` through the legacy
  QSEECOM SCM interface (works on 4.14; the mainline dma-heap allocator
  backend is untested; `docs/clean-room/fingerprint-fpc.md:12,173`).
- **Mainline has no `/dev/qseecom`.** Route A needs an out-of-tree character
  device that implements the SCM calls for app load / send command; the
  kernel side is a doha patch (`qseecom` driver, GPL, derived from our 4.14
  tree) plus a **dma-heap** instead of ION for the shared buffers
  (`MAINLINE-ANALYSIS.md`, per fingerprint doc). The alternative
  `drivers/tee/qcomtee` needs SHM bridge, unknown for this TZ (#130).
- Android side: a **fingerprint AIDL HAL** (`android.hardware.biometrics.fingerprint`)
  wrapping our `fpctzapp` client, a small `fpc1020` driver for power,
  reset and the finger IRQ (TrustZone owns the SPI bus; Linux never talks
  to the sensor, `fingerprint-fpc.md` section B), and
  `keymaster64` load (Class 3 requires it, see `fingerprint-keymaster.md`).
  Fallback: weak/convenience unlock on software KeyMint.
- TA protocol traced with a finger on 2026-12-05 (owner session):
  authenticate, enroll, remove, `setActiveGroup`, cancel, template file
  and TA status are in `fingerprint-fpc.md` section D and "Owner session
  2026-12-05". `fpctzapp` used **no `qseecomd` listener** in the traced
  commands (its start-up is still untraced); keymaster64 (command 0x10b)
  and gatekeeper (RPMB) did.

### Keymaster / KeyMint, Gatekeeper

- Today: vendor keymaster (`keymaster64` TA via QSEECOM; our notes in
  `device.mk:86` mention keymaster/gatekeeper abort without ION).
- On mainline there are three choices:
  1. **Software KeyMint** (`android.hardware.security.keymint` AIDL `default`
     with `libkmsoftkeymint`; keys not hardware-bound, **no StrongBox/TEE
     attestation** so Play Integrity stays at best "basic"); gatekeeper
     software. This is the **M1-M3 default**, zero kernel dependence.
  2. A KeyMint HAL that talks to the real `keymaster64` TA via the same Route A
     crate. Needs the TA to run keymaster4 API (`hardware/interfaces/keymaster/4.x`
     exists in tree) and a KeyMint-over-Keymaster4 shim
     (`KeyMintAidlShim` exists in AOSP; **guess**). Medium-high, and shares
     work with fingerprint Class 3.
  3. **Trusty** is not available on this SoC.
- With `AVB` on and test keys, rollback-protected keys require RPMB; software
  KeyMint stores a fake rollback counter (**fine** for a community build).

### GNSS

- The GNSS is in the modem (QMI LOC) or GPS in the WCN3990. Closed `gnss`/
  `loc_api` userspace depends on the old IPC router. Options: stub
  `android.hardware.gnss` default (no fix), or extend our clean-room QMI
  crate with the LOC service plus an AIDL GNSS HAL (high, low priority).
  First ship without GNSS.

### Other closed pieces

- **Firmware blobs** for ADSP/MPSS/CDSP/ZAP/Wi-Fi/BT (`/vendor/firmware`, from
  the stock `modem`/`persist`/`vendor` partitions): these are not
  redistributable and are the same blobs we use today; keep them in the
  existing `proprietary-files.txt` mechanism, extracted by `extract-files.sh`.
- **cs35l41 `.wmfw`/`.bin`** tuning (STATUS) is vendor firmware too.

## 7. SELinux, init, fstab, ueventd, boot image

- **SELinux.** Keep enforcing (`BOARD_USE_ENFORCING_SELINUX := true`). The
  vendor sepolicy (`device/motorola/amogus/sepolicy`) is full of Qualcomm
  domains (`hal_*_default`, `qseecomd`, `adsprpcd`, `cnd`, `rild`, `ims`,
  `time_daemon`). Make a new `sepolicy/mainline/` dir, start from
  `device/google/cuttlefish` + `external/minigbm/cros_gralloc/sepolicy`
  (checked in `cuttlefish/shared/graphics/BoardConfig.mk:19`) and add only
  needed domains. **Bring-up rule:** use `androidboot.selinux=permissive`
  until M4, then fix denials with `audit2allow`, then flip to enforcing
  (needs the Mesa `/dev/dri` and `/dev/dma_heap/*` labels via `file_contexts`).
  Drop `libion/sepolicy.mk` once ION is gone.
- **init rc.** New `init.mainline.rc` replacing `init.qcom.rc` pieces:
  drop `msm_irqbalance`, `cnss-daemon`, `qseecomd`, `pd-mapper` (needed? on
  mainline `pd-mapper` is a userspace daemon for ADSP/modem protection
  domains: **Linux's `qcom_pd_mapper` is in-kernel since 6.x**, so check),
  `rmt_storage`/`tftp_server`/`irsc_util` (Qualcomm userspace for modem
  file systems; these are **required for the modem on mainline too**, the
  `rmtfs` and `tqftpserv` open-source equivalents from
  [linux-msm](https://github.com/linux-msm) cover them: add as Android
  services, built from source in `external/` or `vendor/`).
- **Qualcomm helper daemons to rebuild.** `rmtfs`, `tqftpserv`, `qrtr-ns`
  (the QRTR name service, needed for all QMI), `pd-mapper` if not in-kernel.
  All are small C programs (BSD-3) from the linux-msm GitHub org.
- **fstab.** `fstab.qcom` -> `fstab.doha`; first-stage mount of `/system`,
  `/vendor`, `/product` from `super` (dynamic partitions, needs
  `dm-linear` + the `logical partitions` DT `firmware/android` node
  or `androidboot.boot_devices`, already used). `boot_devices` is the same
  eMMC (`soc/4744000.sdhci`) so the path keeps working if the DT keeps that
  unit address. `/data` f2fs/ext4 with `fileencryption`: FBE via inline
  encryption on eMMC needs the ICE (`qcom,sm6125-ice`, **missing**
  in STATUS; **guess**) so start with `fileencryption=aes-256-xts` without
  `inlinecrypt` (software crypto; slower).
- **ueventd.** Replace `ueventd.qcom.rc` device nodes: add `/dev/dri/*`,
  `/dev/dma_heap/*`, `/dev/qseecom` (Route A), `/dev/hci*`, `/dev/rpmsg*`,
  `/dev/qrtr*`; remove `/dev/ion`, `/dev/kgsl-3d0`, `/dev/msm_*`, `/dev/ipa`
  old names.
- **Boot image.** Same `boot` + `dtbo`. Keep DTB concatenation as in
  `FIRST-BOOT.md`, kernel `Image.gz`, ramdisk with `init`. `androidboot.hardware=qcom`
  can stay as a name; ABL cmdline `androidboot.*` (slot, serial,
  `androidboot.bootloader`) is kept because Motorola ABL appends it.
  AVB: `vbmeta` with `--flags 2` (disabled verification) at first, same flow
  as `doha-flash`; the anti-rollback warning is expected (CLAUDE.md).
- **Module signing / `vendor_dlkm`.** Skip for now; a plain `/vendor/lib/modules`
  with `modules.load` is enough.

## 8. ION vs dma-heap

- Mainline removed ION (staging, gone since 5.11). Android uses **dma-buf
  heaps** (`/dev/dma_heap/system`, `system-uncached`, `linux,cma`).
- minigbm has `dma_heap.c`; AIDL allocator uses it; Mesa uses the msm GEM or
  GBM. So gralloc is fine. What breaks: any vendor blob that opens
  `/dev/ion` (vendor `keymaster`, `gatekeeper`, `libqdutils`, the camera HAL
  per `device.mk:86`). On mainline we remove those, so the blobs matter only
  for the Route A pieces, which our Rust crate already gives a dma-heap
  allocator (untested, #130).
- Kernel config: `CONFIG_DMABUF_HEAPS=y`, `CONFIG_DMABUF_HEAPS_SYSTEM=y`,
  `CONFIG_DMABUF_HEAPS_CMA=y` (+ a `linux,cma` reserved region in DT),
  `CONFIG_DRM_MSM=y/m`, `CONFIG_DRM_PANEL_*` (generated drivers).
- The Android-specific `libion` compat in AOSP maps ION calls onto dma-heaps,
  so any leftover ION client keeps working at first (**guess**: `libion` in 17
  still tries `/dev/ion` then falls back to heaps; check `system/memory/libion`).

## 9. Milestones

Kernel dependencies refer to the "Suggested order" in STATUS. Effort: S <= 2
days, M ~ 1 week, L several weeks, XL months. Risk is for the step itself.

| # | Milestone | What | Needs from kernel | Effort | Risk |
|---|---|---|---|---|---|
| M0 | Product skeleton (**built**, #158, section 12) | New `amogus_doha_mainline` product, `BoardConfig`, `fstab`, empty `sepolicy`, build `boot.img` + `super` with AOSP generic HALs only (no vendor blobs), `PRODUCT_USES_... ` software EGL (SwiftShader/llvmpipe). Decide 64-bit-only. Builds on `~/android/doha-24.0-mainline` copy | none (build only) | M | low |
| M1 | **Boot to a shell and adb** | `fastboot boot` the mainline image; first-stage init mounts `super`; `adbd` over USB gadget (ConfigFS `ffs.adb`); `androidboot.selinux=permissive`; serial/`pstore` for logs | Boot 1 (FIRST-BOOT.md), eMMC, PM6125 regulators, USB peripheral (STATUS step 1) | M | **high** (first boot of the kernel itself is not done; ABL, TZ-protected GPIOs, framebuffer format are the guesses) |
| M2 | Android userspace up, no display (**reached**, #172, section 14: stable system_server, boot_completed) | `zygote`, `system_server` up, `adb logcat` clean-ish, software keymint, no health, fake battery | M1 + `CONFIG_*` Android base (binder, eBPF, f2fs/erofs, zram, memcg) | M | medium (kernel config mismatches surface here) |
| M3 | **SurfaceFlinger on drm_hwcomposer** | MDSS/DPU/DSI + panel driver, hwc3 drm service, minigbm, software GLES; boot animation on the panel | Display (STATUS step 2), both panel drivers | L | **high** (DPU property handling, vsync/present fences, UBWC off) |
| M4 | Input: touch + buttons (**reached**, #176, section 15: owner tapped, swiped, pressed the keys on 2026-12-05) | FocalTech then Himax SPI drivers, gpio keys, pwrkey; enforce SELinux begins | Touch drivers (STATUS step 3; hand-off item 1) | M | medium |
| M5 | GPU: Mesa freedreno GLES (**reached**, #180, section 16: SurfaceFlinger and HWUI on the A610) | Mesa meson build for Android, prebuilts, `ro.hardware.egl=mesa`; Vulkan optional | GPU node, SMMU, ZAP firmware, interconnect (STATUS step 4; hand-off items 2-3) | L | **high** (A610 gen1 untested in this tree; ZAP; interconnect) |
| M6 | Charging and battery | Health HAL on a real battery | PMI632 driver reports the battery since #302 (not run yet); charging from Android is off and untested; QG fuel gauge driver missing (STATUS step 7; item 4) | L-XL (kernel) | high |
| M7 | Connectivity: Bluetooth, Wi-Fi | hci_qca BT, ath10k Wi-Fi, wpa_supplicant, `rmtfs`/`tqftpserv`/`qrtr-ns`, modem firmware | Modem remoteproc, smp2p/glink (STATUS step 5; item 2) | L | high (Wi-Fi depends on modem boot) |
| M8 | Audio (M8a **reached**, #189, section 20: framework playback to the speaker amp, framework capture path; mics, earpiece, headset in M8b) | AIDL audio HAL with tinyalsa, speaker, headset, then mic | ADSP + q6 + cs48l32/cs35l41 machine driver (STATUS step 6) | XL | **very high** (no machine driver; Motorola DSP firmware) |
| M9 | Mobile data and SMS | Clean-room RIL (QMI NAS/WDS/UIM/WMS) from `~/qcom-open-daemons`, IPA/rmnet, `radio` AIDL | IPA, modem (M7) | XL | very high |
| M10 | Fingerprint (Route A) and hardware KeyMint | Out-of-tree `qseecom` driver + dma-heap, fingerprint AIDL HAL, keymaster64 over Route A | `qseecom` patch, SPI fpc node, TZ app-load (#130) | L | high (Class 3 needs keymaster; weak unlock fallback) |
| M11 | Calls, IMS, GNSS, polish | Voice/IMS, LOC/GNSS HAL, NFC, vibrator, lights, cpufreq/thermal, suspend | voice audio path, tsens, cpufreq, idle states | XL | very high (voice/IMS has no known open route) |
| M12 | Camera, video codecs | Out of scope for now | CAMSS, Venus (STATUS "Later") | XL | n/a |

Ordering notes:

- M0-M2 are independent of most kernel work and can start now, in parallel
  with hand-off items 1-3. M3 is the first real kernel dependency.
- M5 could have been skipped for a long time (software rendering gives a
  usable-but-slow UI); it was done on 2026-12-05 anyway (section 16).
- A phone without M6 is hard to live with; a phone without M8/M9 is not a phone.
  Realistically the first demonstrable result is "Android 17 UI with touch
  and Wi-Fi", i.e. M0-M5 + M7.

## 10. Biggest risks

1. **Mainline kernel does not boot yet** (boot 1 untested; ABL, TZ-protected
   GPIO ranges). Everything after M1 is hostage to it.
2. **Modem/IMS/voice**: Qualcomm userspace assumes `AF_MSM_IPC`; our own RIL is
   a large piece of work; Dutch carriers need VoLTE; no verified open IMS.
3. **Audio**: no machine driver for cs48l32 + cs35l41 + ADSP APR, no call
   audio path in mainline.
4. **A610 graphics**: gen1 Mesa entry marked untested, ZAP firmware, missing
   interconnect, no Soong Mesa recipe (out-of-tree build to maintain).
5. **Battery**: level from the voltage only (#302), no QG driver. Mainline
   doesn't charge, also with the cable in: the battery only goes down
   (`PMI632-CHARGER.md`, "State after #302").
6. **Hardware variants** (CLAUDE.md: the ROM must work for every G8 Plus): two
   touch panels, two fingerprint sensors, SIM variants; each milestone needs a
   statement about what was tested on which variant.
7. **Maintenance cost**: a mainline product tracks `v7.4-rc5` plus out-of-tree
   Mesa and RIL; Android 17 monthly merges of AOSP/LineageOS interact with the
   hand-built vendor pieces. Keep it a separate manifest branch; never mix
   with the shipping 4.14 build.

## 11. Open questions to resolve before M0

- Where are the accel/gyro/ALS sensors (I2C or ADSP sensor hub)? Check the
  downstream DT and `#132` notes on sensor HAL registry.
- Does ABL accept boot header v3/v4 + `vendor_boot` (see FIRST-BOOT.md)?
- 64-bit only or keep the 32-bit second arch? **Decided in M0: 64-bit
  only** (section 12).
- Does `~/android/doha-24.0/kernel/configs` hold the Android 17 requirements
  fragments for a non-GKI kernel?
- Is the `qrild`/`libqril` licence compatible with reuse, or do we only read it?
- Do we ship software rendering if A610 Mesa is not ready?

## 12. M0: the product skeleton (#158)

Built 2026-12-04, not booted (M0 needs no hardware). Result: `boot.img`
with the mainline kernel and the retrofit super images build from the
new product with AOSP generic HALs only.

### Where things live

- **Device tree:** `mainline/android/device/motorola/amogus_doha_mainline/`
  in this repo, not in doha-lineage. It is not a release product, it
  changes together with the mainline kernel and its docs, and doha-lineage's
  `build.sh` patches and pins are for the 4.14 product. Files:
  `AndroidProducts.mk`, `lineage_amogus_doha_mainline.mk`, `device.mk`,
  `BoardConfig.mk`, `manifest.xml`, `rootdir/{fstab.doha,init.doha.rc,ueventd.doha.rc}`,
  `sepolicy/vendor/` (empty).
- **Source tree:** `~/android/doha-24.0-mainline`, a `cp -a --reflink=always`
  copy of `~/android/doha-24.0` (the doha-lineage `lineage-24.0` pins, with
  its patches applied) including its `out/`, so Soong and ninja reuse
  what the 4.14 build already compiled. No manifest of its own yet: the
  product only adds files, so a separate manifest branch can wait until a
  milestone needs a changed or extra project (Mesa prebuilts in M5,
  `rmtfs`/`tqftpserv` in M7).
- **Build:** `mainline/android/build.sh [tree|sync|build|all]`.
  `sync` copies the device tree into the source tree with `rsync --delete`
  and writes `device/motorola/amogus_doha_mainline-kernel/`: `Image.gz-dtb`
  and `dtbs/sm6125-motorola-doha.dtb` from `$KOUT` (the output of
  `mainline/build.sh config kernel`; since M1 with `ANDROID=1`, default `~/android/doha-mainline-kernel-out-m1`), and `kernel.mk` with the command line
  from `mainline/cmdline-doha.txt` plus `CMDLINE_EXTRA`, the kernel release
  and the `Image.gz` hash. `build` runs `breakfast amogus_doha_mainline
  userdebug; m bootimage target-files-package` in the container
  `doha-mainline-build` (same image as `test-build.sh`, ccache shared with
  the 4.14 build in `~/android/ccache/doha`, whose size setting it leaves
  alone), checks that every HAL `device.mk` lists was installed
  (`ALLOW_MISSING_DEPENDENCIES` would hide a dropped one), then
  `build_super_image.py` on the target files. Images land in
  `~/doha/mainline/android/$NAME/` with `SHA256SUMS`, `misc_info.txt`,
  `dynamic_partitions_info.txt` and `system-build.prop`. `ADB_KEY=...`
  (for `sync` and `build`) adds a trusted adb key through `vendor/extra`,
  as doha-lineage does (#64): `$NAME` gets `-adbkey`, the build number
  starts with `adbkey.`, and the script checks the key is in a keyed
  build and absent from an unkeyed one. Such a build is for testing only.
- **Build rule:** CLAUDE.md says builds come from doha-lineage only.
  That rule is about the LineageOS and /e/ releases; this is a bring-up
  build that, like `mainline/build.sh` for the kernel, lives with the
  mainline work. Moving the product to a doha-lineage branch
  (`lineage-24.0-mainline`) is the natural step once it is meant to be
  released; owner's call.

### Decisions

- **64-bit only.** `core_64_bit_only.mk`, no `TARGET_2ND_ARCH`, zygote64
  only. Reasons: nothing on the vendor side needs 32-bit any more (the
  32-bit vendor blobs were the reason for it on 4.14); Mesa (M5) then
  needs one meson build instead of two; no zygote32 preload saves RAM on
  a 4 GB phone and space in `system`; Google Play has required 64-bit
  code in apps since 2019 and Android itself ships 64-bit-only devices
  (Pixel 7 and later). Cost: apps with 32-bit-only native code won't
  install (rare, mostly old games). The CPUs (Kryo 260, Cortex-A73/A53)
  can still run AArch32, so going back is a BoardConfig change plus a
  32-bit Mesa build, not a dead end.
- **Retrofit dynamic partitions, no new partition table.** doha has no
  `super`: the GPT has `system_a/b` (3238002688 bytes) and `vendor_a/b`
  (620756992). `PRODUCT_RETROFIT_DYNAMIC_PARTITIONS` makes each slot's
  `system_<slot>` + `vendor_<slot>` one 3858759680-byte super (LP metadata
  at the start of `system_<slot>`, `androidboot.super_partition=system`
  on the command line, added by the build), holding `system`,
  `system_ext`, `product` and `vendor` (EROFS) in group
  `doha_dynamic_partitions` (super minus 4 MiB). No GPT change, and the
  other slot's `boot`/`system`/`vendor` keep the 4.14 LineageOS (not
  `/data` and `/metadata`, which both slots share: see "What M1 needs
  next"). The build refuses
  retrofit with `PRODUCT_SHIPPING_API_LEVEL` >= 29, so the product sets
  28, which is doha's real launch level (Android 9); the 4.14 product
  says 29. The output is a pair of split images, `super_system.img` (for
  `system_<slot>`) and `super_vendor.img` (for `vendor_<slot>`), not one
  `super.img`.
- **Kernel and boot image** exactly as `mainline/build.sh` packs the
  images that booted on hardware (BOOT6.md): header v2, page 4096, base
  0, offsets kernel 0x8000 / ramdisk 0x1000000 / tags 0x100 / dtb
  0x1f00000, `Image.gz` with the DTB appended plus the DTB in the dtb
  section. The ramdisk is Android's first-stage ramdisk instead of our
  test init. No recovery (no recovery-as-boot either), no `dtbo` (the
  bootloader keeps applying the dtbo partition's overlay, as in all
  mainline test boots), no kernel modules.
- **Command line** adds `androidboot.hardware=doha` (the bootloader
  sends no `androidboot.hardware`; init finds `fstab.doha` and
  `init.doha.rc` by it), `androidboot.boot_devices=soc@0/4744000.mmc`
  (the eMMC's mainline device path; 4.14 used `soc/4744000.sdhci`) and
  `androidboot.selinux=permissive`. The bootloader also appends
  `skip_initramfs root=PARTUUID=... init=/init` (seen in the boot 11
  logs); mainline Linux ignores `skip_initramfs`, so the ramdisk still
  runs.
- **HALs**, all built from source: boot control
  `android.hardware.boot-service.qti` (hardware/qcom-caf/bootctrl:
  Motorola's bootloader keeps slot state in GPT attributes, which AOSP's
  default boot HAL doesn't write), health, power, USB and USB gadget
  "example" services, non-secure (software) KeyMint and Gatekeeper,
  drm_hwcomposer (HWC3 APEX) and minigbm (AIDL allocator + stable-C
  mapper, `msm` backend). Graphics rendering is software: ANGLE
  (`ro.hardware.egl=angle`) on SwiftShader Vulkan (`vulkan.pastel`), as
  Cuttlefish does (replaced by Mesa freedreno in M5, section 16). No audio, sensors, Wi-Fi, Bluetooth, RIL, camera,
  lights or vibrator HAL yet.
- **VINTF** target level 202604 (Android 17's FCM): every HAL above is
  current AIDL, so no older level is needed.
- **SELinux:** permissive by command line; the policy is in section 24.
- **AVB off** (`BOARD_AVB_ENABLE := false`, no `avb` flags in the
  fstab): no vbmeta image, no dm-verity during bring-up.
- **fstab.doha:** the four logical partitions with `first_stage_mount`;
  `/metadata` ext4; `/data` f2fs with software FBE
  (`aes-256-xts:aes-256-cts:v2`, no `inlinecrypt`, no metadata
  encryption, which needs Android's `dm-default-key`); zram swap; SD
  card on `soc@0/4784000.mmc`.
- **init.doha.rc:** `mount_all --early/--late`, `swapon_all`, and a
  ConfigFS USB gadget (UDC `4e00000.usb`): `ffs.adb` for M1's adb, plus
  the USB modes of section 23 (#254): `ffs.mtp`, `ffs.ptp`, `ncm.gs6`.
  No `mtp.gs0`/`ptp.gs1`: those gadget functions exist only in Android's
  kernel; MTP on mainline is FunctionFS.
- **drm_hwcomposer** gets no `vendor.hwc.drm.device`: with
  `msm.separate_gpu_kms=1` the GPU and the display are two DRM devices
  and probe order decides which one is `card0`, so it is left to pick
  the card with KMS resources (check `/sys/class/drm` in M3).

### Build result

Build `m0-158c` (`~/doha/mainline/android/m0-158c/`, with `SHA256SUMS`),
kernel `7.4.0-rc5-doha+` from `~/android/doha-mainline-kernel-out`
(`Image.gz` sha256 `7ffca502...`). First build 28 min (Soong analysis
plus everything the 4.14 `out/` didn't have), a rebuild after a
`device.mk` change 5 min, the review-fix rebuild 2 min. Builds `m0-158a` (no Gatekeeper) and `m0-158b` were superseded and deleted.

| Image | Size |
|---|---|
| `boot.img` | 15695872 bytes (15.0 MiB, 23% of the 64 MiB `boot_<slot>`) |
| `super_system.img` (sparse) | 1243120000 bytes; holds all four logical partitions |
| `super_vendor.img` (sparse) | 40 bytes: LP leaves `vendor_<slot>` empty, since everything fits in `system_<slot>` |
| logical `system` (EROFS) | 602648576 bytes (574.7 MiB) |
| logical `system_ext` | 259575808 (247.6 MiB) |
| logical `product` | 343207936 (327.3 MiB) |
| logical `vendor` | 37421056 (35.7 MiB) |

Together 1185 MiB of the 3676 MiB group, so there is room for GApps
(MindTheGapps) and Mesa later.

Checked in the output:
- `unpack_bootimg`: header v2, page 4096, the offsets above; the kernel
  is byte-identical to `Image.gz-dtb` and the dtb section to
  `sm6125-motorola-doha.dtb`; command line `<cmdline-doha.txt>
  msm.separate_gpu_kms=1 androidboot.hardware=doha
  androidboot.boot_devices=soc@0/4744000.mmc androidboot.selinux=permissive
  androidboot.super_partition=system`. The ramdisk has first-stage
  `/init` and `/fstab.doha`.
- `lpdump` of `super_system.img`: metadata for 2 slots, partitions
  `system_a`, `system_ext_a`, `product_a`, `vendor_a` in group
  `doha_dynamic_partitions_a`, all extents on block device `system_a`.
  The metadata is written with `--auto-slot-suffixing` (retrofit A/B):
  `lpdump --slot=1` shows the same layout as `system_b`, `vendor_b`
  etc., so the two split images can be flashed to either slot's
  `system`/`vendor`.
- `system/build.prop`: `ro.system.product.cpu.abilist=arm64-v8a`,
  empty `abilist32`, `ro.zygote=zygote64`, no `system/lib`;
  `ro.product.first_api_level=28`, `ro.build.type=userdebug`,
  `ro.hardware.egl=angle`, `ro.hardware.vulkan=pastel`.
- `/vendor/bin/hw`: boot (qti), allocator (minigbm), health, power,
  KeyMint (non-secure), USB, USB gadget; `/vendor/apex`: drm_hwcomposer,
  Gatekeeper (non-secure); `/vendor/lib64/hw`: `mapper.minigbm.so`,
  `vulkan.pastel.so`. The first build missed Gatekeeper:
  `android.hardware.gatekeeper-service.nonsecure` is `installable:
  false` and only ships in its APEX, and with
  `ALLOW_MISSING_DEPENDENCIES` nothing warns about it.
- `rild` and `android.hardware.cas@1.2-service` come along from
  `aosp_base_telephony.mk`; `rild` has no vendor RIL library to load and
  will restart in a loop until M9. Harmless for M1-M2.

Disk: the reflink copy itself took 2 minutes and ~5 GB; after three
builds `btrfs filesystem du` shows ~29 GiB exclusive for
`~/android/doha-24.0-mainline` (the rest, ~324 GiB, is shared with
`~/android/doha-24.0`), and the filesystem went from 196 to 159 GB
free.

### What M1 needs next

M1 is "boot to a shell and adb" with `fastboot boot` (RAM) plus the two
super images written to one slot's `system` and `vendor`, which is a
flash: ask the owner first, and use the slot that doesn't hold the
working LineageOS.

1. **Kernel config.** `mainline/config-doha.fragment` has none of
   Android's requirements yet. Of the 245 `=y` lines in
   `kernel/configs/v/android-6.6/android-base.config` (the newest
   non-empty one in the 24.0 tree; the 6.12/6.18 files are empty there),
   147 aren't set in the current mainline `.config`, among them
   `ANDROID_BINDER_IPC`/`ANDROID_BINDERFS`, `SECURITY_SELINUX`,
   `FS_ENCRYPTION`, `FS_VERITY`, `FUSE_FS`, `PSI`, `DM_VERITY`,
   `DM_SNAPSHOT`, and most netfilter/xt matches that netd needs. Add as
   well what this product's fstab needs: `EROFS_FS=y`, `F2FS_FS=y`
   (+ `F2FS_FS_SECURITY`, quota), `BLK_DEV_DM=y` (it is `m` now; first
   stage needs dm-linear built in), `ZRAM`, `USB_CONFIGFS_F_FS`,
   `USERFAULTFD`. Some base options are Android-kernel-only and don't
   exist upstream (`ASHMEM`, `DM_DEFAULT_KEY`, `CPU_FREQ_TIMES`,
   `UID_SYS_STATS`, `NETFILTER_XT_MATCH_QUOTA2`); Android 17 copes
   without them (memfd instead of ashmem) or degrades (**guess**: check
   netd's quota2 fallback).
2. **`/data` and `/metadata` are shared with the 4.14 slot.** The 4.14
   build encrypts `/data` with `v2+inlinecrypt_optimized` and keys from
   the hardware Keymaster; this product uses plain `v2` and software
   KeyMint, so it can't use that `/data`. vold's `init_user0` would fail
   and init would try to reboot into a recovery this product doesn't
   have. For M1: format `userdata` and `metadata` before the first
   mainline boot (the test unit's data has no value, CLAUDE.md; going
   back to 4.14 then needs a wipe too), or boot M1 with `/data` left out
   of the fstab (or a tmpfs) until the rest works.
3. **Flashing the split super images.** Writing `super_system.img` to
   `system_<slot>` and `super_vendor.img` to `vendor_<slot>` with the
   bootloader's `fastboot flash` should work (Android sparse images, LP
   metadata included), but is untested; Motorola's fastboot may limit
   the sparse chunk size or refuse names. Check with the `doha-flash` skill before trying.
4. **First-stage mount.** Watch for the by-name links
   (`androidboot.boot_devices`), dm-linear and the LP metadata on
   `system_<slot>`.
5. **adb:** build with `ADB_KEY`, check the ConfigFS gadget in
   `init.doha.rc` against the UDC name the running kernel shows
   (`/sys/class/udc`). Until adbd runs, the test init's ACM console is
   gone, so pstore/ramoops (`console-ramoops-0` from LineageOS after the
   reset) is the log path.
6. **Not done here:** no `/data` format test, no boot of `init` second
   stage, no SELinux policy.

## 13. M1: boot to a shell and adb (#170)

**Reached on 2026-12-05** with build `m1-170e`: `adb shell` on the test
unit <test-unit>, Android 17 init on kernel `7.4.0-rc5-doha+`
(`ro.build.fingerprint` `motorola/lineage_amogus_doha_mainline/amogus_doha_mainline:17/.../userdebug/test-keys`,
`ro.boot.slot_suffix=_b`, SELinux permissive, `apexd.status=ready`,
`bpf.progs_loaded=1`, adbd up 68 s after `fastboot boot`). Saved in
`~/doha/mainline/logs/m1-170e-run1/`: `uname.txt`, `getprop.txt`,
`dmesg.txt`, `logcat.txt`, `ps.txt`, `misc.txt` (`/sys/class/drm`,
`/dev/dma_heap`, binderfs, UDC, `/proc/cmdline`).

### Kernel

- `mainline/config-android.fragment` (Android's base requirements,
  merged after `config-doha.fragment`); binder is Rust-only in 7.4
  (`ANDROID_BINDER_IPC_RUST`, needs `CONFIG_RUST=y`), so
  `mainline/build.sh` passes rustc 1.91.1 and bindgen from the AOSP
  prebuilts; `MODVERSIONS=n` (RUST needs it off without GENDWARFKSYMS).
  The full build takes ~3 min, no warnings in our files. The fragment
  is only merged with `ANDROID=1` (the test-init kernel of boots 1-7
  stays as it was), into its own output
  `KOUT=~/android/doha-mainline-kernel-out-m1` (kernel tree branch
  `doha`, patches 0001-0044); `config` stops if the Rust binder didn't
  make it into `.config` (missing rustc/bindgen), and
  `mainline/android/build.sh sync` refuses a `KOUT` without it. Symbols that don't exist
  upstream (ASHMEM, DM_DEFAULT_KEY, CPU_FREQ_TIMES, UID_SYS_STATS,
  xt_quota2) and what Android does without them: research note for #159.
- Found on hardware: `CPUSETS_V1=y` (cgroups.json mounts cpuset as
  cgroup v1; since 6.12 that is its own option and android-base.config
  doesn't list it, GKI's defconfig does); `UCLAMP_TASK(_GROUP)` as GKI.
- From the M2 research, built into `m1-170e`: `DMABUF_HEAPS_SYSTEM=y`
  and `DMABUF_HEAPS_CMA=y` (=m in arm64 defconfig; `/dev/dma_heap/system`
  now exists), `FTRACE`/`TRACING`/`EVENT_TRACING`/`BPF_EVENTS`.

### Product changes the boot needed

- `sys.use_memfd=true` as a system property (`PRODUCT_SYSTEM_PROPERTIES`):
  no ashmem upstream, and libcutils otherwise only uses memfd at vendor
  API level >= 202604, ours is 28. Set from `init.doha.rc` up to
  `m1-170e`; moved because vendor_init may not set this
  `system_restricted_prop` once SELinux enforces.
- `init.doha.rc` bring-up timer `doha_timeout`: with
  `androidboot.doha.timeout=<s>` on the command line it reboots after
  that long (verified: "Reboot start, reason: reboot,doha-timeout" at
  613 s, then LineageOS). `adb shell setprop debug.doha.timeout_stop 1`
  stops it (`stop doha_timeout` would need root).
  Since #212 the timer is `/vendor/bin/doha_timeout.sh`: the old
  `sleep` used CLOCK_MONOTONIC and never fired once the phone sat in
  s2idle (#195: hung suspended, USB dead). The script takes its
  deadline from `/proc/uptime` (CLOCK_BOOTTIME, counts suspend), arms
  the PM6125 RTC alarm (`/sys/class/rtc/rtc0/wakealarm`, `+<remaining>`;
  relative to rtc0's own counter, so the offset-based time of #201
  doesn't matter) and blocks in a read of `/dev/rtc0`, which returns
  from the alarm interrupt. It then takes a kernel wakelock
  (`/sys/power/wake_lock`) before Android can suspend again and
  reboots. A polling `sleep` would not do: its monotonic time doesn't
  pass while suspended, so after the wake it would still be sleeping
  when Android suspends again. Without a usable RTC alarm it falls back
  to polling every 5 s (only an awake phone then reboots in time). The
  stop property makes init disarm the alarm and stop the service. Runs
  as root in `u:r:su:s0` (permissive product, no
  sepolicy added). **Verified 2026-12-13** (image `t212a`, kernel
  build `doha-mainline-kernel-out-201`, `androidboot.doha.timeout=300`,
  log `~/doha/mainline/logs/t212a-run1`): after boot `wakealarm` held
  the deadline (~313 s) and `dd` waited on `/dev/rtc0`; with the
  `doha_bringup` wakelock released and the screen off, Android entered
  s2idle at 164 s (USB dropped, #195), the alarm woke it at 314 s and
  init logged "Reboot start, reason: reboot,doha-timeout" at 314.8 s;
  LineageOS came up and pstore held the run's console. Second boot of
  the same image: `setprop debug.doha.timeout_stop 1` at 58 s left
  `wakealarm` empty and the service stopped, and the phone was still
  in the mainline product at 358 s (kept awake).
- `/vendor/etc/cgroups.json` marks `schedtune` Optional: first API level
  28 makes libprocessgroup load `cgroups_28.json`, whose schedtune
  controller is required and only exists in Android's 4.x kernels.
- `OVERRIDE_PRODUCT_COMPRESSED_APEX := false`: Android 17's apexd mounts
  every APEX in its bootstrap step when init uses a single mount
  namespace (`ro.init.mnt_ns.count=1`, "mount_before_data"), before
  `/data` exists to decompress `.capex` files into. 28 compressed APEXes
  (tethering, adbd, art, ...) stayed inactive, the platform's
  `/system/bin/false` bpfloader ran and init rebooted with
  `netbpfload-missing`. The 4.14 product turns compression off as well.

### Runs

| Build | Result | Cause / fix |
|---|---|---|
| `m1-170b` | first-stage mount of `system_b`'s retrofit super OK, second stage starts, reboot after 18 s | `SetupCgroups`: no cpuset v1 -> every service fails, `apexd-bootstrap` has `reboot_on_failure` -> `CPUSETS_V1` |
| `m1-170c` | same place | schedtune from `cgroups_28.json` -> vendor `cgroups.json` |
| `m1-170d` | `/data` formatted (f2fs, software FBE v2), vold, keystore2, KeyMint up; reboot at 30 s | `netbpfload-missing` (compressed APEXes) -> uncompressed |
| `m1-170e` | **adb shell** | - |
| `m1-170f` | **adb shell** after 72 s (review fixes: `sys.use_memfd` as a system property, timer stop by `debug.doha.timeout_stop`) | - |

Each run's logs: `~/doha/mainline/logs/m1-170*` (console-ramoops from
LineageOS for the failed ones). Everything before the reboot is in
`console-ramoops-0`; the 256 KiB ring holds the whole boot to ~35 s with
`ignore_loglevel`.

### How the test boot works (verified)

- Slot A holds LineageOS 24.0 (`24-20261201`, adbkey build, active,
  successful). The split super images are flashed to `system_b`
  (`super_system.img`, sparse, fastboot sends it in two chunks, 34 s) and
  `vendor_b` (`super_vendor.img`, empty); `boot_b` is untouched (still
  the old 4.14 boot), so **slot B doesn't boot by itself any more**; it
  is never made active.
- The mainline boot.img is only `fastboot boot`ed, with
  `androidboot.slot_suffix=_b` in its own command line. init and fs_mgr
  take the first value (ours comes before the bootloader's
  `androidboot.slot_suffix=_a`: "Init cannot set 'ro.boot.slot_suffix'
  to '_a'" in the log), so first-stage mount uses `system_b`. The active
  slot stays A: every plain reset (init's fatal reboots, the timer, a
  panic) lands in LineageOS (since #176 a reboot with reason
  `bootloader` or `recovery` goes to fastboot or LineageOS recovery
  instead, section 15), where `/sys/fs/pstore/console-ramoops-0` and
  `pmsg-ramoops-0` (logcat) keep the mainline boot. The 4.14 shell can
  read both without root.
- `/data`: `fastboot erase userdata` before each mainline boot; the
  product formats it (formattable, f2fs, software FBE). LineageOS can't
  use that `/data` (hardware Keymaster, inlinecrypt), so erase it again
  before going back. **`/metadata` can't be erased or flashed from
  fastboot** on this bootloader ("Permission denied"); it kept the
  4.14's ext4 and both systems mounted it without trouble.
- Commands, all unattended. Kernel: `ANDROID=1
  KOUT=~/android/doha-mainline-kernel-out-m1 mainline/build.sh config`,
  then the same with `kernel`. Android: `ADB_KEY=~/.android/adbkey.pub
  CMDLINE_EXTRA="msm.separate_gpu_kms=1 androidboot.slot_suffix=_b
  androidboot.doha.timeout=600" NAME=m1-170f mainline/android/build.sh sync`,
  then the same with `build` (one action per call; `KOUT` defaults to the
  `-m1` output). Boot: `mainline/android/test-boot.sh run
  ~/doha/mainline/android/<name>-adbkey <run> [super]` (erases userdata,
  flashes slot B with `super`, `fastboot boot`s, then saves adb output
  if the mainline product answers, or pstore from LineageOS if not);
  back to LineageOS: `mainline/android/test-boot.sh back`, then the
  CLAUDE.md mobile-data steps. `adb reboot bootloader` from the mainline product
  ended in LineageOS before #176 (no reboot mode without the qcom-pon
  module), so the script went through LineageOS to reach fastboot; since
  #176 it reaches fastboot directly (section 15).

### State of the running system (m1-170e, for M2/M3)

- `/sys/class/drm`: `card0` (GPU), `card1` with `card1-DSI-1` and
  `card1-Writeback-1` (display), `renderD128`. UDC `4e00000.usb`, the
  ConfigFS gadget in `init.doha.rc` works as written.
- **surfaceflinger aborts** ("Failed to create a valid texture ... format:1"
  after "surfaceflinger: Mapping failed": gralloc/minigbm buffer mapping),
  drm_hwcomposer logs "Failed to get display bounds for d=0"; zygote
  restarts with it, so `sys.boot_completed` never comes. audioserver
  segfaults in `AudioFlinger::onFirstRef()` (no audio HAL). Both are
  M2/M3 work, not M1.
- `adb root` is refused: LineageOS's `adbroot_service` is off on a fresh
  `/data` ("ADB Root access is disabled by system setting";
  `persist.sys.root_access=3` doesn't change that). Not needed for M1;
  later milestones may want it enabled in the product.
- No RTC time: `date` said 1970 at boot (the PM6125 RTC is read-only
  and counts from PMIC power-on). Fixed by #201, see "Wall clock across
  reboots (#201)" below.

### Wall clock across reboots (#201)

The PM6125 RTC is read-only for Linux, so it counts from PMIC power-on
and the clock reads 1970 at boot. No PMIC/SDAM writes (owner decision);
`rootdir/doha_rtc.sh` keeps `offset = wall - rtc0/since_epoch` in
`/data/vendor/doha/rtc_offset` (`offset rtc wall`). `restore` runs at
`post-fs-data` (DE storage, before unlock) and sets the clock to
RTC + offset; the `doha_rtc` service saves every 30 s when the offset
moved by more than 2 s (NITZ, NTP, user), and `on shutdown` saves once.
Guards: nothing earlier than `ro.vendor.build.date.utc` is saved or restored; if
the RTC count went backwards (PMIC lost power) the saved wall time is
used instead of the offset. Mainline product only. Untested on hardware
until the r201b run (needs a plain `fastboot boot`, which keeps /data).

## 14. M2: userspace up without display (#172)

**Reached on 2026-12-05** with build `m2-172e`: on kernel
`7.4.0-rc5-doha+`, system_server kept pid 664 from 75 s to 703 s uptime
(10+ minutes, sampled every 30 s by `test-boot.sh watch`), no zygote
restart, `bpf.progs_loaded=1`, and **`sys.boot_completed=1` at ~200 s**.
SurfaceFlinger, audioserver, keystore2, vold and netd ran the whole time;
277 services in `service list`; the only crash loop left is
`com.android.bluetooth` (no Bluetooth HAL). Logs:
`~/doha/mainline/logs/m2-172e-run1/` (`pids.txt`, `getprop.txt`,
`ps.txt`, `dmesg.txt`, `logcat.txt`, `logcat-crash.txt`, `misc.txt`).
Despite the milestone's name the display isn't missing: msm DRM gives a
real connector, so the route was drm_hwcomposer + minigbm on it, not vkms
or the ranchu noop composer.

### What blocked system_server, in order

| Run | Symptom | Cause | Fix |
|---|---|---|---|
| M1 `m1-170f` | surfaceflinger aborts in RenderEngine ("Mapping failed", "Failed to create a valid texture ... format:1"), zygote restarts with it | minigbm's msm backend gives GPU-usage buffers the UBWC modifier, and `msm_bo_map` refuses to CPU-map any buffer with a modifier; SwiftShader needs that mapping | `vendor.minigbm.debug=nocompression` (`device.mk`): every buffer linear |
| `m2-172a` | SF, zygote, system_server up; watchdog kills system_server every ~2 min in `AudioSystem.isMicrophoneMuted` / `setLowRamDevice` | no audio HAL at all (M1: audioserver segfaulted in `AudioFlinger::onFirstRef()`); then with AOSP's example AIDL HAL (`com.android.hardware.audio`) it registered only `IConfig`: it builds its modules from `/vendor/etc/audio_policy_configuration.xml` | ship a 7.0 policy (`rootdir/audio/audio_policy_configuration.xml`) and stub streams (`androidboot.audio.tinyalsa.ignore_output=1 simulate_input=1`, as Cuttlefish) |
| `m2-172b` | policy "invalid", still no `IModule` | the included volume/r_submix XMLs were missing: frameworks/av's `prebuilt_etc` modules are in a Soong namespace and `ALLOW_MISSING_DEPENDENCIES` dropped them silently | `PRODUCT_COPY_FILES` from `frameworks/av/services/audiopolicy/config` |
| `m2-172b` (live) | audioserver waits for `IModule/bluetooth` | the HAL's VINTF fragment declares `default`, `r_submix` and `bluetooth`; audioserver waits for every declared module | include `bluetooth_audio_policy_configuration_7_0.xml` |
| `m2-172b` (live) | `sys.boot_completed=1` at ~300 s, then system_server and SystemUI die of `OutOfMemoryError` (growth limit 16777216) | no `dalvik.vm.heap*`: ART's 16 MB default | `phone-xhdpi-4096-dalvik-heap.mk` (same values as the 4.14 build) |
| `m2-172b` | adb gone 60 s after boot_completed, phone silent until the bring-up timer | screen timeout -> Android suspends, dwc3 doesn't survive it (below) | kernel wakelock in `init.doha.rc` |
| `m2-172e` | **stable**: one system_server pid for 10+ minutes, boot_completed | - | - |

The two "live" fixes were tried on the running `m2-172b` before building
them: as root, `/vendor/etc` copied to `/data/local/tmp/vetc`, the
missing XMLs added, `mount --bind` over `/vendor/etc`, the audio HAL and
audioserver restarted; then the six `dalvik.vm.heap*` values set with
`setprop` and `stop; start`. Logs: `~/doha/mainline/logs/m2-172a-run1`,
`m2-172b-run1`, `m2-172b-live` (boot_completed), `m2-172b-live2`
(pids after the heap fix, until the phone dropped off).

Also in this ticket:
- `TARGET_REQUIRES_HIDL_CAS_HAL := false`: base_vendor.mk adds the HIDL
  CAS service for shipping API <= 33; without hwservicemanager it aborted
  every 5 s.
- Userdata wipe before the return to LineageOS (#215): LineageOS hangs
  on its boot animation over mainline's `/data` (f2fs with
  `fileencryption` v2 and `checkpoint=fs`), so the timer used to need
  the owner for `fastboot erase userdata`. `/vendor/bin/doha_return.sh
  [reason]` now zeroes the first 64 MiB of `/dev/block/by-name/userdata`
  (both f2fs superblocks, checkpoints, start of the metadata), syncs and
  does a normal reboot (pstore survives); `formattable` in LineageOS'
  fstab then formats it, as after `fastboot erase userdata`. `/metadata`
  is not touched (fastboot doesn't either; no `metadata_encryption` in
  either fstab). The timer calls it; test scripts run as root call it at
  the end, or a shell sets `debug.doha.return=1` (service `doha_return`).
  SELinux: the services use `seclabel u:r:su:s0` like `doha_timeout`
  and the image is permissive, so no policy was added (since #231 they
  are in `rootdir/test/`, installed in keyed builds only, section 24). Not covered: a
  hang so hard the timer can't run. Untested on hardware until t215a.
  Calling it from a plain `adb shell` (uid 2000) fails (p1215c, #254):
  no wake lock, no write to /dev/kmsg, no read of the block device.
  test-boot.sh doesn't call it (it has no helper for the return), so
  nothing there needs changing. Use `adb shell setprop debug.doha.return
  1` (init starts the root service; works unrooted), or `adb root`
  first and then `adb shell /vendor/bin/doha_return.sh reason`.
- Test builds (`ADB_KEY`) write `/data/adbroot/enabled` on post-fs-data,
  so `adb root` works on the erased `/data` (verified: uid 0, `su`).
- `mainline/android/test-boot.sh watch <run> [minutes]` samples the pids
  of system_server, zygote64 and surfaceflinger every 30 s into
  `pids.txt`, then saves getprop, ps, dmesg, logcat. `to_fastboot` no
  longer waits for `ro.product.device=amogus_doha`: LineageOS doesn't
  finish booting on the mainline `/data` and reports `doha`.
- Bring-up timer for M2 builds: `androidboot.doha.timeout=1800` (first
  boot with dexopt on SwiftShader reaches boot_completed after 3-5 minutes).

### State of the running system (m2-172b, for M3)

- `bpf.progs_loaded=1`, SELinux permissive, `adb root` works.
- SurfaceFlinger: `Display 0`, Internal, 1080x2280 @ 60 Hz from
  drm_hwcomposer on card1 (DSI-1), device composition. drm_hwcomposer
  logs "Failed to get display bounds" (no physical size from the panel,
  `dpi=320` default) and "Failed to create a LibdisplayInfo parser" (no
  EDID); neither stops it. Whether the panel shows anything is M3's
  question (no eyes on the screen in this ticket).
- Still crashing, not blocking: `com.android.bluetooth` aborts in
  `HciBackend::CreateHidl` (no Bluetooth HAL, M7); rild/telephony noise.
- No RTC time: the PM6125 RTC registers as rtc0 but holds 1970-02-01
  (Qualcomm RTCs are read-only for Linux; the 4.14 build keeps an offset
  in userspace). Android corrected the clock later from the build date.

### USB lost after the screen timeout (run m2-172b)

At 835 s uptime of `m2-172b` the phone left USB and stayed silent for 17
minutes, then came back in LineageOS with 98% battery. pstore
(`m2-172b-live2/console-ramoops-0.txt`) showed why: the mainline kernel
kept running until the 1800 s bring-up timer, but after boot_completed
the screen timed out (60 s) and Android suspended (s2idle); dwc3 fails
there ("failed to enable ep0out", `platform_pm_suspend returns -11`) and
the gadget never came back. `init.doha.rc` then held a kernel wakelock (removed by #195, see below)
(`/sys/power/wake_lock doha_bringup`) on boot, so system_suspend never
suspends; `m2-172e` stayed on USB for the whole watch. Remove it once USB
(and the rest) survive suspend (M11). Note also: thermal zones (tsens) and cpufreq exist in the kernel (patches
0006-0009, read on hardware since boot 6), but there is no Android thermal
HAL, no CPU idle states and no throttling tuned yet (#232), and the
PMI632 driver only reports the battery (#302): mainline doesn't charge, also
not with the cable in (`PMI632-CHARGER.md`, "State after #302"), so
keep runs to the bring-up timer and charge in LineageOS between them.

#### WIP (#195, 2026-12-13): first debug run, phone lost

- Kernel branch `usb-195` (= `wifi-206` + debug patches), exported to
  `mainline/patches-wip-195/` (not applied by any build): 0001 dumps
  DSTS, DCTL, DEVTEN, GSTS, DALEPENA, GEVNTCOUNT, GUSB2PHYCFG,
  GUSB3PIPECTL, ep0state and started endpoints at a run/stop halt
  timeout, and logs the returns of `__dwc3_gadget_start()` / ep0 enable
  in soft_connect; 0002 adds runtime switches
  `/sys/module/dwc3/parameters/doha_halt_continue` (go on with the
  suspend after a halt timeout, as before 2025's "Abort suspend on soft
  disconnect failure") and `doha_check_start` (soft_connect checks and
  retries `__dwc3_gadget_start()`); 0003 is the fix candidate below.
  Kernel out dir `~/android/doha-mainline-kernel-out-195` (out-201 +
  `PM_DEBUG`, `PM_SLEEP_DEBUG`). Images (w188c ramdisk repacked, slot B
  super of w188c): `~/doha/mainline/android/u195a-dbg-adbkey` (0001+0002)
  and `u195b-dbg-adbkey` (+0003, untested).
- Run `u195a-run1`: booted fine, `adb root`, `svc power stayon true`,
  `doha_bringup` wakelock released, then a detached script
  (`setsid nohup`) ran one cycle with `pm_test=devices`. USB dropped at
  once (expected); the host then saw a dead device ("device not
  accepting address", 10:16-10:17). **Mistake:** the script set
  `pm_test` back to `none` at its end without re-taking the wakelock, so
  Android's own autosuspend could then enter real s2idle with no wake
  source. Around 10:30:50 the host saw the phone pull up again (a wake?)
  with the same dead ep0, then nothing; no adb, fastboot or lsusb entry
  since. The register dump is in the phone's pstore, not read yet (needs
  a power-key reset by the owner, then LineageOS
  `/sys/fs/pstore/console-ramoops-0`).
- **The bring-up timer doesn't fire while suspended:** `doha_timeout` is
  `sleep N` in init (CLOCK_MONOTONIC), which stops in suspend, and
  nothing wakes s2idle. Future suspend tests need a wake source before
  every cycle (RTC alarm: `echo +30 > /sys/class/rtc/rtc0/wakealarm` or
  `rtcwake`; whether the PM6125 RTC alarm works on mainline is untested),
  must re-take the wakelock when done, and the timer should check
  `/proc/uptime` (boottime, counts suspend) in a loop instead of one
  `sleep`.
- **Leading hypothesis (from code reading, unconfirmed):**
  `dwc3_suspend_common()` sets SUSPHY before the gadget soft disconnect
  when it wasn't set (the 2024 TI AM62 fix). The DT has
  `snps,dis_u2_susphy_quirk` but not `snps,dis_u3_susphy_quirk`, so
  `dwc3_enable_susphy()` sets `GUSB3PIPECTL.SUSPHY` on a core whose USB3
  pipe has no PHY (HS only, `qcom,select-utmi-as-pipe-clk`), and
  `dwc3_gadget_run_stop()` only clears the USB2 bits. Qualcomm's 2025
  series "Add snps,dis_u3_susphy_quirk for some QC targets" describes
  register writes (GEVNTADR) failing with the U3 PHY suspended; failed
  DEPCMDs fit "failed to enable ep0out", a missing halt fits the
  timeout. Fix candidate 0003 adds `snps,dis_u3_susphy_quirk` to
  `sm6125.dtsi`'s dwc3 node. To confirm: GUSB3PIPECTL bit 17 (0x20000)
  in the pstore dump, then a `u195b` run with an RTC wake per cycle.
- **Runs `u195a-run2` / `u195b-run1` (2026-12-13), with the #212 timer**
  (super of `t212a` on slot B; the u195 boot images carry the same
  ramdisk, `androidboot.doha.timeout=900`). Phone-side cycle script
  `~/doha/mainline/logs/u195-tools/u195-cycles.sh` (local): arms
  `wakealarm +N`, releases the wakelocks, busy-waits with shell
  builtins for `suspend_stats/success` to rise, re-takes its wakelock,
  logs, optional reboot at the end. The PM6125 RTC alarm wakes s2idle
  on mainline (entry 91 s, exit 119 s with `+30`).
  - `u195a-run2` (pstore in `~/doha/mainline/logs/u195a-run2`): the
    dump shows `GUSB3PIPECTL 030e0002`, so bit 17 (SUSPHY) **was set**,
    `GUSB2PHYCFG 00002400` (USB2 SUSPHY clear), DSTS `00120001`
    (DEVCTRLHLT clear), DCTL `00f00000`, DEVTEN 0, GEVNTCOUNT 0.
  - `u195b-run1` (fix candidate 0003, `snps,dis_u3_susphy_quirk` in the
    DT): `GUSB3PIPECTL` read `030c0002` after boot (bit 17 clear) and
    stayed so in every dump, **but USB failed the same way**: adb never
    came back after the first suspend, the timer rebooted the phone at
    ~900 s. **0003 does not fix #195; the U3 SUSPHY hypothesis is
    wrong** (or at least not sufficient).
  - What both runs show: the **first** suspend's soft disconnect works
    (no halt timeout, only dwc3-qcom-legacy's "port-1 HS-PHY not in
    L2"); the failure is at **resume**: `failed to enable ep0out (-110)`
    and `__dwc3_gadget_start -110` in soft_connect, i.e. DEPCMDs time
    out on a core that came back from s2idle. From then on every
    run_stop(0) times out (the controller never halts: DEVTEN 0,
    GEVNTCOUNT 0, evbuf flags 0) and every later suspend aborts with
    -EAGAIN. The halt timeout in the ticket is a consequence, not the
    cause. Next lead: what dwc3-qcom-legacy and the QUSB2 PHY do to the
    core's clocks/GDSC/PHY across s2idle, and whether
    `dwc3_resume_common()` re-initializes the core (event buffers,
    PHY) before soft_connect; compare with downstream 4.14's
    dwc3-msm handling.
- **Hypothesis 2 (2026-12-13, code reading): the USB GDSC collapses in
  s2idle and the glue never restores QSCRATCH.**
  - `dwc3_resume_common()` does re-initialise the core in device mode
    (`dwc3_core_init_for_resume()`: PHY init, core soft reset, event
    buffers), and the dump shows the core registers readable after
    resume, so the dwc3 core itself is not the missing part.
  - `gcc-sm6125.c`'s `usb30_prim_gdsc` is `PWRSTS_OFF_ON`, and the usb3
    node has no `wakeup-source`, so genpd switches the GDSC off in
    suspend_noirq (`pd_ignore_unused` only covers boot). sc7180, sm6375,
    sm8250, sm8650, sc8180x use `PWRSTS_RET_ON` upstream for exactly
    this ("The USB subsystem does not expect to lose its state on
    suspend", Val Packett's 2026 sc8180x patch); sm6125/sm6115/qcm2290
    were never changed.
  - What a power-off loses and nobody writes back: `dwc3-qcom-legacy.c`
    sets QSCRATCH `GENERAL_CFG` `PIPE_UTMI_CLK_SEL | PIPE3_PHYSTATUS_SW`
    (`dwc3_qcom_select_utmi_clk()`, for `qcom,select-utmi-as-pipe-clk`:
    SM6125 has no SS PHY) and the VBUS override in `HS_PHY_CTRL` /
    `SS_PHY_CTRL` **only in probe**; `dwc3_qcom_resume()` only turns
    clocks and interconnects back on. Without a pipe clock an HS-only
    core's endpoint commands time out, which fits `failed to enable
    ep0out (-110)` with readable registers. Downstream 4.14 `dwc3-msm.c`
    redoes the UTMI-as-pipe sequence on every
    `DWC3_CONTROLLER_POST_RESET_EVENT` (line ~2020) and runs
    `dwc3_msm_power_collapse_por()` after a GDSC power collapse; the
    2026 SA8255P dwc3-qcom series on the list restores QSCRATCH (UTMI
    clock select, VBUS_VALID) on system resume for the same reason.
  - Patches (kernel branches `usb-195` + `usb-195c` / `usb-195d`, on
    top of 0001-0003): **0004** logs `GENERAL_CFG`, `HS_PHY_CTRL`,
    `SS_PHY_CTRL` in the glue's suspend and resume (lines
    `doha195: suspend:` / `doha195: resume:`, before any restore);
    **0005** (candidate A) `usb30_prim_gdsc` `.pwrsts = PWRSTS_RET_ON`
    (upstream style: the GDSC stays on, genpd marks it always-on);
    **0006** (candidate B) the glue saves `HS/SS_PHY_CTRL` at suspend
    and at resume redoes `dwc3_qcom_select_utmi_clk()` if
    `PIPE_UTMI_CLK_SEL` is gone (logs `doha195: QSCRATCH lost,
    restoring`) and writes the PHY_CTRL values back.
  - Images (u195b's boot.img repacked: same ramdisk and command line,
    `androidboot.doha.timeout=900`; kernel out dir `-out-195`):
    `~/doha/mainline/android/u195c-adbkey` (0001-0005) and
    `u195d-adbkey` (0001-0004 + 0006).
  - Reading the result: if the `resume:` line shows `GENERAL_CFG` with
    bit 0 clear (and the `suspend:` line had it set), the GDSC did
    collapse and the hypothesis holds; u195c should then show equal
    values and adb back after every cycle, u195d the restore message.
    If `GENERAL_CFG` keeps bit 0 across suspend, the cause is
    elsewhere (next: QUSB2 PHY init at resume, `PWR_EVNT` L2 state).
- **Runs `u195c-run1` / `u195d-run1` (2026-12-13)**, 10 RTC-wake cycles
  each (`u195-cycles.sh 10 30 reboot`), logs in
  `~/doha/mainline/logs/u195c-run1` and `u195d-run1`.
  - `u195c` (GDSC retention): **adb survived 10/10 cycles**, `fail 0`,
    the script finished and rebooted to LineageOS. `GENERAL_CFG`
    `0000000d` (bit 0 set), `HS_PHY_CTRL 10100000`, `SS_PHY_CTRL
    01000000` are identical in all 10 `suspend:` and `resume:` lines.
    Each cycle also logs `port-1 HS-PHY not in L2` at suspend and
    `request ... was not queued to ep0out` at resume; UDC state after
    resume flapped (`not attached`/`attached`/`addressed`) but adb came
    back each time. Verdict: retention keeps USB alive. The registers
    were intact with this image, so the "QSCRATCH lost" reading is not
    confirmed by these values (no u195a/b-style resume line from a
    failing image was compared).
  - `u195d` (QSCRATCH restore): **adb died on the first suspend** (last
    adb contact at cycle 0, 70.78 s uptime, only the start line in the
    log, no `doha195` line captured). No adb or fastboot for ~20 min;
    the phone was then found in fastboot (timer reboot), slot a. The
    pstore was lost (not readable: LineageOS after the wipe has no adb
    root), so there are no resume register values for u195d.
- **Fix (2026-12-13): `mainline/patches/0061-clk-qcom-gcc-sm6125-Use-retention-for-the-USB-power-.patch`**
  (candidate 0005: `usb30_prim_gdsc` `PWRSTS_RET_ON`, as sc7180, sm6375,
  sm8250, sm8650 and sc8180x do; commit message in the patch). The
  `wake_lock doha_bringup` workaround (`on boot` in `init.doha.rc`,
  M2 #172) is removed, so Android suspends normally again; the bring-up
  timer (#212) still wakes the phone with the RTC alarm. The debug and
  WIP patches (`mainline/patches-wip-195/`) are gone from the repo; the
  kernel branches `usb-195*` stay in the kernel tree. Test image
  `u195e-adbkey` (kernel `-out-195`, super rebuilt: the rc is in
  vendor, so super must be reflashed). Hardware result (2026-12-13,
  run `u195e-run1`, logs `~/doha/mainline/logs/u195e-run1/`): booted,
  `/sys/power/wake_lock` empty, suspend_stats/success 0. RTC alarm +60 s
  and KEYCODE_SLEEP: **adb never came back** (gone > 25 min; host saw
  `-71` / "not responding to setup address" enumeration errors, one brief
  enumeration at +6 min, none after the 1200 s timer). So patch 0061
  passes the 10/10 forced-cycle test (u195c, with the wakelock) but USB
  still dies in natural Android suspend without the wakelock. Tests B
  and C not run (phone unreachable).
- **Final cause and the two fixes (2026-12-13, #195).**
  - Cause: two separate problems. (1) The USB power domain
    (`usb30_prim_gdsc`) was switched off in suspend and the controller
    lost its state; patch 0061 keeps it in retention. (2) With (1) fixed
    the controller survives suspend, but a device-mode link does not:
    dwc3 soft-disconnects at suspend and the host must enumerate again
    after resume. Android suspends as soon as nothing holds a wakelock,
    so the phone went back to sleep 0.1-6 s after each resume, often
    while the PC was still enumerating (`-71`, "device not accepting
    address"). The downstream `dwc3-msm` avoids this by holding a wakeup
    source while a host is using the link; mainline holds nothing.
  - Fix 1: patch 0061 (GDSC retention). Fix 2: patch 0065
    (`usb: dwc3: keep the system awake while a host uses the device
    link`): a `dwc3-link` wakeup source held from bus reset until
    disconnect, bus suspend or a role change, plus a 5 s enumeration
    grace after role switch, resume and pullup change. A charger without
    data lines never resets the bus, so it does not keep the phone awake.
    Only active when the platform has a role switch.
  - Results so far: `u195c` 10/10 forced cycles with 0061 (wakelock
    taken by the script). `u195e-run2` (0061 only, natural suspend):
    the kernel side was fine (dwc3 suspend returned 0, no -110); the
    phone suspended 5 times and re-suspended right after each resume,
    which is the diagnosis above. `u195f` phase 1 (0061 + 0065, screen
    off, cable in a PC, no `doha_bringup` wakelock): PASS, USB adb up
    for all 10 one-minute samples (134-659 s), UDC `configured`,
    `dwc3-link` active throughout, no dwc3 errors.
  - Phase 2, the release path, PASSED on 2026-12-13 (#195 comment
    9938, `u195f-run2`): unplugging releases `dwc3-link`, the phone
    enters s2idle, the power key wakes it and USB is back in 2.3 s.
    Plugging the cable in does not wake the phone yet: tracked in #244.
    Not tested on other hardware variants (the
    fix is in the USB path, not panel- or sensor-specific).
  - Plug-in wake (#244, branch/PR `plug-244`): plugging a cable into
    the suspended phone did not wake it, because nothing armed the
    PMI632 Type-C interrupts as wake sources. Patches 0078-0080: the
    `qcom,pmic-typec` binding allows `wakeup-source`, `qcom_pmic_typec`
    marks its IRQs as wake IRQs and calls `pm_wakeup_event()` on cable
    events, and doha's `&pmi632_typec` sets `wakeup-source;`. Round 2
    of the hardware test still failed (#244 comment 10092): the host
    addressed the gadget before the role switch reported the device
    role, so `dwc3-link` was never taken and the phone went back to
    sleep. Patch 0065 now also takes the dwc3 link at SetAddress
    (`link_host_seen`) when the role switch arrives later (comment
    10101). Hardware result so far: round 1 pass, round 2 fail before
    that fix; with the fix the owner's test passed 5 of 5 rounds on
    2026-12-14 (combo-1214d, #244 comment 10210): woke on plug-in, adb
    back within ~2 s, stayed awake.

### Next (M3 and later)

- Check what the panel shows (owner's eyes): SF composes 1080x2280 frames
  through drm_hwcomposer onto DSI-1 already; buffers are allocated on
  the GPU node (card0/renderD128) and scanned out on card1.
- Bluetooth app crash loop until M7; RTC offset; suspend; SELinux
  enforcing (M4) with the avc denials in the M2 logs.

## 15. M4: input, touch and keys (#176)

**Reached on 2026-12-05** with builds `m4-176a` and `m4-176b` (kernel
`7.4.0-rc5-doha+` with `POWER_RESET_QCOM_PON=y`; `b` adds the init fatal
reboot target), test unit <test-unit> (Tianma FT8719): the touch firmware
loads, the controller restarts after every panel power cycle, Android
sees a touchscreen mapped to display 0 and the power and volume keys as
keyboards, and the owner's taps, swipe and key presses worked (owner
check below). Logs: `~/doha/mainline/logs/m4-176a-run1/` (`dmesg.txt`
from boot, `input.txt` from `test-boot.sh input`, `dmesg-late.txt`,
`logcat-late.txt`, `reboot-console-ramoops-0.txt`) and `m4-176b-run1/`
(`input.txt`, `getevent-owner.txt`, `logcat-owner.txt`,
`dmesg-owner.txt`, `fatal-console-ramoops-0.txt`).

### What was missing (owner check of M2, #159 comment 8972)

- **Touch firmware.** The FT8719 and HX83112A controllers are zero flash
  (`TOUCH.md`): the driver writes the firmware into the controller's RAM
  at every panel power-up. The M2 product had the blob nowhere, so every
  attempt failed with -2: at 2 s (first panel power-up, before init), at
  50 s (drm_hwcomposer's first modeset re-inits the panel) and on each
  wake. Touch never started, not even at first boot. Fix (`device.mk`):
  both variants' blobs from the vendor tree go into the first-stage
  ramdisk at `/lib/firmware/qcom/sm6125/motorola/doha/` (the built-in
  driver's load at ~2 s comes before init and finds them there, as with
  boot 6's initramfs) and into `/vendor/firmware/qcom/sm6125/motorola/doha/`,
  with `firmware_class.path=/vendor/firmware` (`BoardConfig.mk`) for a load
  after first-stage init has freed the ramdisk. The driver keeps the blob
  in RAM after the first load, so later power cycles don't need either
  copy. The Himax blob ships too (DS units; untested, no such unit for
  flashing).
- **Power key and volume down.** `pm8941_pwrkey` (KEY_POWER) and
  `pm8941_resin` (KEY_VOLUMEDOWN, `&pon_resin` in our DT) are children of
  PM6125's PON node and only get created by the `qcom-pon` driver, which
  arm64 defconfig builds as a module; nothing loads modules here.
  `CONFIG_POWER_RESET_QCOM_PON=y` in `config-doha.fragment` (the test-init
  kernels get it too).
- **Nothing else.** Android's `Generic.kl` maps 114/115/116 to
  VOLUME_DOWN/VOLUME_UP/POWER, and `dumpsys input` shows it used for
  `gpio-keys`, `pm8941_pwrkey` and `pm8941_resin`; the 4.14 build has no
  keylayout of its own for these either. The touchscreen needs no IDC:
  the driver sets `INPUT_PROP_DIRECT` (`INPUT_MT_DIRECT`), so InputReader
  makes it `TOUCH_SCREEN` on the internal display (SPI bus counts as
  internal). AOSP's `ueventd.rc` already gives `/dev/input/*` to
  `root:input`. SELinux stays permissive; no input-related denials in the
  logs except `system_suspend` reading the pwrkey's wakeup `name` in sysfs
  (for when SELinux enforces).

### Verified (unattended)

| Check | Result |
|---|---|
| Input devices | `pm8941_pwrkey` (event0, KEY 0x74), `pm8941_resin` (event1, KEY 0x72), `FocalTech FT8719 Touchscreen` (event2, `INPUT_PROP_DIRECT`, ABS_MT X 0-1079 / Y 0-2279, BTN_TOUCH), `gpio-keys` (event3, KEY 0x73) |
| Firmware at first boot | no `Direct firmware load` / `failed to load` for the touch blob (it is the only failure path that logs at 2 s); loaded from the ramdisk at 2.37 s, before first-stage init switches root at 4.96 s |
| Controller start | none of the driver's start errors (`firmware download failed`, `firmware did not start`, `failed to load`) in the kernel log from boot to ~420 s (`dmesg.txt`, `dmesg-late.txt`, `logcat -b kernel`); every failure path logs at error level |
| Blank/unblank | `input keyevent KEYCODE_SLEEP`, 10 s (Dozing, then Asleep), `KEYCODE_WAKEUP`; three cycles on `m4-176a` (one by hand, two by `test-boot.sh input`), two more on `m4-176b`: the LCDB regulators were `disabled` in every asleep snapshot but one (`m4-176b` cycle 1, taken ~30 s late with the screen already OFF, still `enabled`: not explained) and `enabled` after every wake (panel unprepare/prepare, #154), and each wake adds SPI controller interrupts (78-692: the firmware download and status polls) and 1-2 touch INT pulses (the controller signals its firmware start), with no error. A 4 s sleep only reaches Dozing and leaves the panel on |
| Android | `dumpsys input`: touchscreen `Sources: TOUCHSCREEN`, `DeviceType: TOUCH_SCREEN`, `Viewport INTERNAL: displayId=0 ... physicalFrame=[0, 0, 1080, 2280]`; the three key devices `Sources: KEYBOARD` with `Generic.kl` |
| Pstore after reboot | the pwrkey driver now sets the PS_HOLD reset type to hard reset on every reboot (`reboot=warm` would make it warm). After `adb reboot` from the mainline product, LineageOS's `console-ramoops-0` still had the whole mainline log up to `reboot: Restarting system with command 'shell'`, so the hard reset keeps the ramoops region |
| Reboot modes | `adb reboot bootloader` from the mainline product now reaches fastboot (12 s): PM6125's `mode-bootloader = <0x2>` matches what Motorola's bootloader reads. `test-boot.sh` uses that now and only goes through LineageOS for older images |

A synthetic touch (`input tap`) would only test InputDispatcher, not the
controller, so it isn't used as proof.

### init's fatal reboots

With reboot modes working, Android init's fatal reboots (init crash, a
critical service dying 4 times, first-stage failures), whose default
target is `bootloader`, would now go to fastboot, and a trip through
fastboot clears ramoops, the only log of a failed boot (BOOT6.md). The
product sets `androidboot.init_fatal_reboot_target=doha-init-fatal`
(matches no reboot mode, so a plain restart into the active slot,
LineageOS, as before #176). Other userspace reboots with reason
`bootloader` or `recovery` (vold, fs_mgr, apexd, RescueParty, a manual
`reboot bootloader`) now really go there: `test-boot.sh run` stops with
a message when a boot ends in fastboot (no log) and reboots one that
ends in LineageOS recovery into LineageOS to collect pstore. Verified on `m4-176b`: `kill -SEGV 1` as
root logged `init: InitFatalReboot: signal 11` and the phone came back
in LineageOS 36 s later with the whole log in `console-ramoops-0`
(`fatal-console-ramoops-0.txt`). The kernel saw the command
`reboot_target=doha-init-fatal`, not `doha-init-fatal`: AOSP's
`SetFatalRebootTarget()` skips `sizeof(std::string) - 1` (23) characters
of the command line instead of the length of
`androidboot.init_fatal_reboot_target=`. So any value set this way
arrives mangled (even `bootloader` wouldn't match the reboot mode); it
only matters that the parameter is there.

### Owner check (2026-12-05, passed)

Image `m4-176b`, setup wizard on the panel, `adb shell getevent -lt`
recording (`m4-176b-run1/getevent-owner.txt`). The owner's report, and
what the capture and logcat show:

| Step | Owner saw | Capture / logcat |
|---|---|---|
| 1. Tap 3-4 times, swipe once | the wizard reacted to the taps and the swipe | 14 `BTN_TOUCH DOWN/UP` pairs on event2 with `ABS_MT_POSITION_X/Y` across the whole panel (x 89-986, y 148-2137) |
| 2. Volume up, volume down | the volume panel showed | `KEY_VOLUMEUP` on event3 (`gpio-keys`), `KEY_VOLUMEDOWN` on event1 (`pm8941_resin`); `VolumeDialog` window, `volume_changed` |
| 3. Power, ~7 s, power, tap | screen off and back on, touch still worked | `KEY_POWER DOWN/UP` twice on event0 (`pm8941_pwrkey`); `Going to sleep due to power_button`, `DisplayPowerController ... state=OFF`, `screen_toggled: 0`, then `Waking up from Asleep (reason=WAKE_REASON_POWER_BUTTON)`, `screen_toggled: 1`; 3 touches after the wake, and the wizard moved on (`START ... WizardManager ... com.android.wizard.NEXT`, `LocaleActivity` displayed) |

To repeat it on a later image: `mainline/android/test-boot.sh run
<imagedir> <run> super`, wait for `sys.boot_completed=1` (~3-4 minutes),
`adb shell getevent -lt > getevent.txt`, then the three steps above. If
touch is dead only after step 3, the controller didn't restart after the
panel power cycle; if dead from the start, look for `focaltech` lines in
`dmesg`.

### Not done / next

- The Himax HX83112A path is in the product (blob, driver, variant
  selector) but untested: the only DS unit is a borrowed daily-use phone,
  which may only be used for `fastboot boot` with a go-ahead.
- SELinux enforcing: still permissive (the milestone table had "enforce
  SELinux begins" for M4; not needed for input and left for its own
  ticket).
- Touch noise while charging (the dropped charger-mode register,
  `TOUCH.md`), gesture wake: later if wanted.
- Other blobs Android asks for and doesn't find yet: ~~`qcom/a630_sqe.fw`
  (GPU, M5)~~ (in `/vendor/firmware` since M5, section 16), ADSP/CDSP `.mdt` (audio, sensors), `qca/cmbtfw12.tlv`
  (Bluetooth, M7), `regulatory.db` (Wi-Fi). `/vendor/firmware` with
  `firmware_class.path` is where they can go.

## 16. M5: Mesa freedreno on the Adreno 610 (#180)

**Reached on 2026-12-05** with build `m5-180b` (same kernel as M4,
`7.4.0-rc5-doha+`, `Image.gz` sha256 `f2f0ebde...`), test unit
<test-unit>, unattended: SurfaceFlinger's RenderEngine and HWUI render
with Mesa freedreno on the A610, `sys.boot_completed=1` at about 120 s
(M2 on SwiftShader: ~200 s), system_server, zygote64 and SurfaceFlinger
kept their pids from 129 s to 621 s, and the kernel log from boot to
832 s has no GPU fault, hang or recovery. Logs:
`~/doha/mainline/logs/m5-180b-run1/` (`dmesg-boot.txt` from 0 s,
`dmesg-follow.txt` 44-832 s from `dmesg -w`, `pids.txt`, `gpu.txt`,
`gfxinfo-settings-scroll.txt`, `screencap-settings.png`, logcat).

### What the product does now

- **Mesa** is built outside Soong by `mainline/android/mesa/build-mesa.sh`:
  meson + NDK r29 (API 35, the NDK's newest; `~/android/ndk/android-ndk-r29`,
  zip sha256 `4abbbcdc...`), in a small Debian container
  (`doha-mesa-build:2`: meson, mako, bison/flex, glslang for turnip),
  from the tree's `external/mesa3d` (26.1.0-devel, `875160ed32cc`)
  copied to `~/android/doha-mesa-out/src` plus `mesa/patches/`. Options:
  `-Dplatforms=android -Dandroid-stub=true -Dgallium-drivers=freedreno
  -Dvulkan-drivers=freedreno -Dfreedreno-kmds=msm -Degl-lib-suffix=_mesa
  -Dgles-lib-suffix=_mesa -Dopengl=false`, libdrm from Mesa's pinned wrap
  linked in statically, LLVM, xmlconfig, zstd off. A full build takes
  under a minute. Why not the alternatives: Soong has no freedreno
  recipes (the generated `Android.bp` files are gfxstream and lavapipe
  only), generating them with meson2hermetic is a project of its own,
  and Linaro's db845c prebuilts are years older than 26.1. Nothing is
  checked in: `build.sh sync` copies the libraries and
  `mesa/Android.bp` (`cc_prebuilt_library_shared`, `check_elf_files:
  false`) into `device/motorola/amogus_doha_mainline-mesa/`.
- **Installed:** `/vendor/lib64/egl/libEGL_mesa.so`,
  `libGLESv1_CM_mesa.so`, `libGLESv2_mesa.so`, `libgallium_dri.so`
  (21.6 MB, the whole driver; `egl/` is in the sphal linker namespace's
  search path and labelled `same_process_hal_file`), and turnip as
  `/vendor/lib64/hw/vulkan.freedreno.so`. 64-bit only (M0). Their
  runtime dependencies are the android_stub sonames: liblog, libsync,
  libnativewindow (LLNDK), libcutils, libhardware, libz.
- **Properties:** `ro.hardware.egl=mesa`, `ro.hardware.vulkan=freedreno`,
  `ro.opengles.version=196610` (GLES 3.2; without it apps are told
  `reqGlEsVersion` 0 and those that require GLES 2/3 refuse to run),
  `debug.renderengine.backend=skiaglthreaded`, and `TARGET_USES_VULKAN
  := false` (`ro.hwui.use_vulkan=false`): RenderEngine and HWUI stay on
  GLES whatever the Vulkan driver claims. `angle_default.mk` is gone: its
  `persist.graphics.egl=angle` would win over `ro.hardware.egl`.
- **Gralloc for Mesa:** `gralloc.minigbm` with `ro.hardware.gralloc=minigbm`.
  Mesa's Android EGL asks a gralloc0 module for each buffer's layout
  (`perform(CROS_GRALLOC_DRM_GET_BUFFER_INFO)`, "Using gralloc0 CrOS
  API" in logcat). It has to be `gralloc.minigbm` and not
  `gralloc.minigbm_msm`: `perform` only knows buffers that its own
  minigbm driver instance has imported, and the buffers are imported by
  `mapper.minigbm`, which links `libminigbm_gralloc.so` (the msm backend
  comes from the soong config); `gralloc.minigbm` links the same
  library, `gralloc.minigbm_msm` a second copy.
- **GPU firmware** in `/vendor/firmware` (`firmware_class.path`): the
  SQE microcode `qcom/a630_sqe.fw` (vendor tree) and the zap shader
  `qcom/sm6125/motorola/doha/a610_zap.mdt` + `.b00`-`.b02`, staged by
  `mainline/firmware/stage-firmware.sh` (no DSP/modem/BT files) from the
  modem image, by default the test unit's backup. msm loads both when the
  render node is first opened (45 s: `loaded qcom/a630_sqe.fw from new
  location`; no zap error, and the GPU runs, which it can't without the
  zap shader taking it out of secure mode), so the ramdisk needs no
  copy. Until M5 nothing shipped them and the GPU never started (M4 logs:
  `failed to load a630_sqe.fw` at every open). **Variant note:** every
  phone gets the test unit's zap image. It is Motorola-signed, so it
  should load on any doha's TZ (**guess**, untested on other units); once M7 mounts the modem partition, the files can come from
  each phone's own `/image` instead.
- **Don't publish these images:** since M5 `super_system.img` carries
  Qualcomm/Motorola firmware (SQE, and the zap shader from the test
  unit's modem backup), which `stage-firmware.sh` says must never be
  published. Fine for test boots; a release would need the files from
  each phone's own partitions at runtime.
- `vendor.minigbm.debug=nocompression` stays: buffers are linear. UBWC
  needs the DPU and the GPU to agree on the layout; untested.

### What failed first (run m5-180a)

Freedreno came up at once (`GLES: freedreno, FD610, OpenGL ES 3.2`), but
RenderEngine aborted in `primeShaderCache` on every start ("Failed to
create a valid texture ... [384,384] format:1"; skia: "Could not create
EGL image"), so SurfaceFlinger restarted every ~10 s. Found without a
rebuild: as root, `mount -o bind` of test files over `/vendor` files on
the running phone (a non-ELF file over `gralloc.minigbm_msm.so` to force
Mesa's fallback gralloc; a debug `libgallium_dri.so` with
`debug.mesa.fd.mesa.debug=layout`, i.e. `FD_MESA_DEBUG`):

1. With `gralloc.minigbm_msm`: "Invalid reference (resource_info() called
   on unregistered handle)", the second driver instance above.
2. With the fallback gralloc: "layout failed" for every import. The
   handle has no modifier, so freedreno asks the kernel for the BO's
   metadata; minigbm never sets any, `MSM_INFO_GET_METADATA` then
   succeeds with 0 bytes, and Mesa 26.1 used the uninitialised stack
   struct as the modifier (`ef732bbc2908` and the like) and refused the
   buffer. Upstream main already checks the returned length
   (`msm_common_get_metadata()`); `mesa/patches/0001` backports that.

With both fixed (`m5-180b`), Mesa gets `DRM_FORMAT_MOD_LINEAR` from
minigbm and the metadata query is not needed for gralloc buffers.

### Verified (unattended, m5-180b)

| Check | Result |
|---|---|
| SurfaceFlinger | `GLES: freedreno, FD610, OpenGL ES 3.2 Mesa 26.1.0-devel`, Skia GL RenderEngine (threaded), 97 shaders primed |
| HWUI | `dumpsys gfxinfo`: `Pipeline=Skia (OpenGL)`; Mesa EGL initialised ("Using gralloc0 CrOS API") in system_server, SystemUI, Launcher3, Settings, the setup wizard, gpuservice |
| Rendering | `screencap` of Settings (rendered by RenderEngine on the GPU) is correct: text, icons, cards |
| Frame times | Settings, 10 scroll swipes, screen on (`gfxinfo-settings-scroll.txt`): 384 frames, 4.7% janky, frame time 50th/90th/99th percentile 24/34/46 ms, GPU 15/18 ms (median/90th). Not 60 fps; no cpufreq tuning or UBWC yet |
| GPU clock | devfreq `simple_ondemand` moved between 320 and 950 MHz under the UI work (`trans_stat` in `gpu.txt`) |
| Stability | one pid each for system_server, zygote64, SurfaceFlinger from 129 s to 621 s (`pids.txt`); the only crash loop is `com.android.bluetooth` (no BT HAL, as in M2) |
| Kernel | no `gpu fault`, `hangcheck`, recovery or msm `*ERROR*` from 0 to 832 s; the one SMMU context fault (1.7 s, SID 0x400) is the display's splash mapping before the GPU starts (BOOT6.md, #149) |
| Turnip | `cmd gpu vkjson`: "Turnip Adreno (TM) 610", instance 1.4, **device API 1.0.346**: a6xx gen1 exposes Vulkan 1.0 only (as in Mesa #9453). Installed, but no `android.hardware.vulkan.*` feature is declared on purpose, so apps that check the feature (Chrome/WebView, most engines) stay on GLES; nothing in the system UI uses it |

The setup wizard blocks the notification shade and swipes did nothing
while the screen was off (the display had timed out: `svc power stayon
true` and `KEYCODE_WAKEUP` first). For the frame-time numbers the
wizard was skipped (`device_provisioned=1`, `user_setup_complete=1`,
`pm disable-user org.lineageos.setupwizard`).

How to repeat: `mainline/android/mesa/build-mesa.sh`, then `build.sh
sync` and `build` as before (sync now needs `$MESA_OUT` and the modem
image for the zap shader), `test-boot.sh run <imagedir> <run> super`,
`test-boot.sh watch <run> 8`, then `test-boot.sh gpu <run>` (properties,
SurfaceFlinger GLES line, firmware, devfreq, UI work, gfxinfo, vkjson,
kernel GPU lines, Mesa logcat). The kernel ring buffer only holds a few
minutes (SELinux avc lines), so for a fault check over a whole run keep
`adb shell dmesg -w` running from the start, as for `m5-180b-run1`.

`m5-180c` (review fixes: `ro.opengles.version`, zap path variable)
booted the same way (`m5-180c-run1`): `sys.boot_completed=1` by 129 s,
`ro.opengles.version=196610`, `GLES: freedreno, FD610`, SQE loaded at
43 s, no GPU fault or hang, no crash except Bluetooth's.

After the runs the phone went back to LineageOS on slot A
(`test-boot.sh back`); `system_b`/`vendor_b` hold `m5-180c`'s super
images, `boot_b` is untouched.

### Not done / next

- **Owner check:** how smooth the UI looks on the panel (taps, scrolling,
  the shade) compared with M4's SwiftShader build; nothing above looks
  at the panel itself.
- SELinux: permissive; labels and rules since #231 (section 24).
- UBWC (drop `nocompression`): faster, needs DPU/GPU layout agreement.
- HWUI logs "Device claims wide gamut support, cannot find matching
  config": no 10-bit EGL config; harmless, a property may silence it.
- 32-bit apps: none (64-bit only product); a 32-bit Mesa build would be
  needed if the product ever gets a 32-bit ABI back.

## 17. M7a: Bluetooth (#182)

**Reached on 2026-12-05** with builds `m7a-182a` and `m7a-182b` (review
fixes; kernel unchanged from
M5, `Image.gz` sha256 `f2f0ebde...`), test unit <test-unit>, unattended:
the `com.android.bluetooth` crash loop of M1-M5 is gone, Bluetooth comes
on at boot, `cmd bluetooth_manager enable`/`disable` work, the adapter
has the phone's own address and discovery finds LE devices. Details,
numbers and the reasons for each choice: `BLUETOOTH.md`, "Android
(M7a, #182)".

What the product adds:
- `android.hardware.bluetooth-service.default` (AOSP's generic
  `HCI_CHANNEL_USER` HAL) and `doha_btaddr` (`btaddr/`: sets the BD
  address from `ro.boot.btmacaddr` through the mgmt socket, so `hci0`
  is configured and the HAL can find it).
- The WCN3950 firmware `qca/cm*` in the ramdisk and `/vendor/firmware`
  (`build.sh sync` stages it with `FW_BT=1`; like the GPU firmware, it
  makes these images unpublishable).
- `/dev/rfkill` for the `bluetooth` user, the `bluetooth_le` feature.
- `container-build.sh` checks the HAL, the helper and both firmware
  copies are in the build.

How to repeat: `build.sh sync` and `build` as in section 16, then
`test-boot.sh run <imagedir> <run> super`, wait for
`sys.boot_completed`, then `test-boot.sh bt <run>`: logs of the helper,
the HAL and the kernel, two off/on cycles, the address check (prints
only whether it matches) and a 40 s discovery through Settings' pairing
page with an HCI snoop log, reduced to counts by
`mainline/android/btsnoop-count.py` (the log is deleted: it holds other
people's addresses).

After the runs the phone went back to LineageOS on slot A
(`test-boot.sh back`); `system_b`/`vendor_b` hold `m7a-182b`'s super
images, `boot_b` is untouched.

Profiles (#199, build `m7a-199c`, unattended check passed 2026-12-10, owner checks open): HID host,
A2DP source, AVRCP target, HFP AG (signalling only, no call audio),
OPP, PAN and BAS are on through `bluetooth.profile.*`
properties in `device.mk`; A2DP is software-encoded through the example
audio HAL's Bluetooth provider (already there since M8a). Unattended
check `bt-profile-check.sh` and the owner's checks: `BLUETOOTH.md`,
"Profiles (#199)".

Not done: the hardware run and owner checks of #199, Bluetooth call
audio, SELinux for `doha_btaddr`. See `BLUETOOTH.md`.

## 18. M7b: the modem under Android init (#184)

**Reached on 2026-12-05** with builds `m7b-184a` and `m7b-184b` (review
fixes; kernel unchanged from M5), test unit <test-unit>, unattended: rmtfs and tqftpserv run as init
services, the modem remoteproc is `running` 2 s after rmtfs starts
(~52 s after boot), the modem's ~40 QMI services (WLFW among them) are
on QRTR, and ath10k_snoc registers `wlan0`. Details, numbers and the
EFS safety argument: `MODEM.md`, "Android (M7b, #184)".

What the product adds:
- `rmtfs`, `tqftpserv`, `qrtr-lookup` (linux-msm at the pins in
  `mainline/userspace/pins.txt`), built by Soong from
  `mainline/android/modem/Android.bp`; `build.sh sync` puts that
  directory and the pinned sources into
  `device/motorola/amogus_doha_mainline-modem/` (Soong namespace, in
  `PRODUCT_SOONG_NAMESPACES`). Their stdout/stderr go to logcat (tags
  `rmtfs`, `tqftpserv`).
- `doha-modem.rc`: at `post-fs-data` tqftpserv and `doha-rmtfs-prep`
  (kernel read-only flag on the EFS partitions, boot slot), then
  `rmtfs -r -P -o /dev/block/by-name -S <slot> -s -v`, which starts the
  modem. **No EFS in the image**: rmtfs reads each phone's partitions,
  read only.
- Modem firmware (`modem.mdt`/`.bNN`, mcfg, `wlanmdsp.mbn`) and the
  ath10k files in `/vendor/firmware`, staged by `build.sh sync`
  (`FW_MODEM=1 FW_EFS=0 FW_WIFI=1`); `container-build.sh` checks they
  are there and that no EFS-like file is. `super_system.img` grew from
  1.36 GB (`m7a-182b`) to 1.40 GB (sparse; the modem firmware is 61 MB
  unpacked).

How to repeat: `build.sh sync` and `build` as in section 16, then
`test-boot.sh run <imagedir> <run> super` and right away
`test-boot.sh modem <run>` (logcat's buffer drops the boot's rmtfs lines
after 2-3 minutes).

After the run the phone went back to LineageOS on slot A
(`test-boot.sh back`); `system_b`/`vendor_b` hold `m7b-184b`'s super
images, `boot_b` is untouched.

Not done: the Wi-Fi HAL and supplicant (M7c, done in section 19), SELinux domains for the
three services (they run as root in `init`'s domain now: avc lines for
`qipcrtr_socket`, `/dev/qcom_rmtfs_mem1`, the remoteproc `state`), the
modem firmware from each phone's own `modem_<slot>` partition, and
anything that talks to the modem's QMI services (RIL, M9).

## 19. M7c: Wi-Fi (#186)

**Reached on 2026-12-05** with builds `m7c-186b` and `m7c-186c` (review
fixes; kernel unchanged from M5), test unit <test-unit>, unattended:
Wi-Fi comes on at boot and with `cmd wifi set-wifi-enabled enabled`
(~1.5 s), `dumpsys wifi` says
"Wi-Fi is enabled" on `wlan0`, framework scans list the same 3 BSSes
as LineageOS on this spot (2.4 GHz and a 5 GHz DFS channel), four
off/on cycles without a crash. Details, numbers and the reasons for
each choice: `WIFI.md`, "Android (M7c, #186)".

What the product adds:
- `android.hardware.wifi-service` (AOSP's AIDL HAL) with goldfish's
  nl80211 legacy HAL (`BOARD_WLAN_DEVICE := emulator`), started through
  `doha-wifi-hal` (`rootdir/wifi/`: waits for `wlan0`, the service is
  redefined with `override` in `doha-wifi.rc`), `wpa_supplicant`
  and `hostapd` on NL80211 (stub driver libraries; the supplicant's rc
  needs `WIFI_HIDL_UNIFIED_SUPPLICANT_SERVICE_RC_ENTRY := true`), AOSP's
  supplicant template plus `rootdir/wifi/wpa_supplicant_overlay.conf`,
  `/data/vendor/wifi/wpa` in `init.doha.rc`, the `android.hardware.wifi`
  feature (no Direct, no Passpoint).
- `regulatory.db(.p7s)` from upstream wireless-regdb
  (`mainline/firmware/fetch-regdb.sh`, pinned version and sha256, open
  data) in the ramdisk and `/vendor/firmware`.
- `container-build.sh` checks the HAL (with the goldfish code in
  `libwifi-hal.so`), supplicant, hostapd, their rc files, configs and
  regulatory.db.

How to repeat: `build.sh sync` and `build` as in section 16, then
`test-boot.sh run <imagedir> <run> super`, wait for
`sys.boot_completed`, then `test-boot.sh wifi <run> [cycles]`
(`wifi-check.sh` on the phone: counts and verdicts only, no SSIDs,
BSSIDs or MACs). `test-boot.sh` now drops the platform's
`PasspointManager: ANQP` lines from saved logcats: they name
neighbours' access points.

After the runs the phone went back to LineageOS on slot A
(`test-boot.sh back`); `system_b`/`vendor_b` hold `m7c-186c`'s super
images, `boot_b` is untouched.

Connecting works since patch 0058 (#190, 2026-12-11: the firmware
wants the BSS peer before the station vdev start; `WIFI.md`,
"Connecting (#190)"). The phone's own MAC address (#188, 2026-12-13):
patch 0059 makes ath10k take it from the bootloader's
`androidboot.wifimacaddr`, so the wiphy, wlan0 and the framework's
factory MAC equal it (`WIFI.md`, "MAC address"). Not done: hotspot,
Wi-Fi Direct, Passpoint, SELinux.

## 20. M8a: audio through the example HAL (#189)

**Reached on 2026-12-05** with build `m8a-189b` (kernel unchanged
from master), test unit <test-unit>, unattended: a tone played through
the framework (AAudio, AudioFlinger, AOSP's example AIDL HAL) reaches
the speaker amp, proven by the amp's own current and voltage monitors
(IMON/VMON) read back over MI2S TX: 94% of the energy at 1 kHz and the
exact beep pattern, amp and boost on, no error flags. A framework
recording of that readback returns the tone too (90% at 1 kHz), with
~85 ms dropouts every ~0.6 s from the example HAL's one-buffer capture
pipe (left for M8b). No audioserver or HAL restart; system_server,
zygote and SurfaceFlinger kept their pids from boot to 232 s. Not yet
heard by the owner. Details, numbers, the listening check and the
reasons for each choice: `AUDIO.md` section 9.

What the product adds:
- The example HAL's primary module on the real card ("Motorola-doha",
  #155): own `rootdir/audio/primary_audio_policy_configuration.xml`
  (Speaker on card 0 device 1 = MultiMedia2, Built-In Mic on device 0 =
  MultiMedia1, 48 kHz 16-bit stereo only); the stub-stream boot
  arguments from M2 (section 14) are gone. Two front ends because
  mainline q6routing keeps one back end per front end: with both
  directions on MultiMedia1, playback failed in the ADSP (`m8a-189a`).
- `patches/system/media/0001-alsa_utils-fixed-period-size-property.patch`:
  `ro.hardware.audio.tinyalsa.period_size` in libalsautils, set to 960
  frames (x 4) in `device.mk`, because q6asm only takes periods of a
  multiple of 480 frames. `build.sh sync` now applies
  `patches/<project>/*.patch` to the Android tree (skips ones already in;
  fails on one that applies neither way).
- `doha-audio-init` (`rootdir/audio/`, started on `post-fs`): starts the
  ADSP (its probe-time boot comes before `/vendor` is mounted), waits
  for the card (by name since #194), sets the speaker gain cap and reads
  it back, and only then the speaker route (#194; left off if the cap
  fails), plus the capture route. The amp's protection firmware isn't
  loaded, hence the cap. Since #194 it stays running and sets the mixer
  again when the card comes back after an ADSP restart. The ADSP image
  now comes from the modem partition image (`FW_DSP=1 FW_SENSORS=0`)
  into `/vendor/firmware`. The kernel command line keeps USB audio cards
  off card 0 (`snd_usb_audio.index=-2,...`), which the policy and the HAL
  need.
- `tinymix`, `tinyplay`, `tinycap`; `doha_audiotest` (userdebug only):
  tone and recording through AAudio from the shell.
- `container-build.sh` checks the policy, init script and rc, ADSP
  firmware, tinyalsa tools, `doha_audiotest`, the period property and a
  libalsautils built with the patch.
- `test-boot.sh audioinit <run>` (#194): runs `audio-init-check.sh`, silent
  checks of `doha-audio-init` (cap before route, forced cap failure,
  ADSP stop/start). Not yet run on the phone; sequence in `AUDIO.md`
  section 9, "#194".
- `test-boot.sh audio <run>`: runs `audio-check.sh` on the phone (card,
  mixer, policy, playback with AudioFlinger state, DAPM and amp
  registers, IMON/VMON loopback, framework recordings, crash check; sets
  the music volume to its maximum) and `audio-level.py` on the pulled
  WAV files.

How to repeat: `build.sh sync` and `build` as in section 16, then
`test-boot.sh run <imagedir> <run> super`, wait for
`sys.boot_completed`, then `test-boot.sh audio <run>`.

Owner listening check (not done yet; with `m8a-194b` or later, after
its `audioinit` checks pass, #194): after `test-boot.sh run <img>
<run> super` and boot, `adb shell cmd audio set-volume 3 15` (music
volume at its maximum) and `adb shell doha_audiotest play`: 3 quiet
1 kHz beeps, 0.8 s each, 0.4 s apart, from the bottom speaker. Then
music at a moderate volume (`cmd audio set-volume 3 8`, a pushed MP3 in
Twelve): it should play without breaks, quiet and thin. Steps in
`AUDIO.md` section 9.

`test-boot.sh run ... super` flashed `m8a-189b`'s super images to
`system_b`/`vendor_b`; `boot_b` is untouched (the kernel is
`fastboot boot`ed).

Not done (M8b, #87): built-in mics (they are recorded by the WCD937x
over SoundWire, only biased by the Cirrus codec: `AUDIO.md` 2.2),
earpiece, headset and jack detect, the amp protection firmware, a
forked HAL with per-device mixer paths and without the capture
dropouts, SELinux for audio. Call audio is M11.

## 21. WebView pages stay black: libcutils memfd check (#207)

**Symptom** (found 2026-12-11 with image `w190f`, test unit <test-unit>):
in Jelly (WebView), a page loads as far as the TLS lock but the page
area stays black. Reproduced without network by serving a local page
from the host through `adb reverse tcp:8207 tcp:8207` (Jelly refuses
`data:` URLs); logs `~/doha/mainline/logs/wv207-run1/`.

**Cause:** the mainline kernel has no ashmem, so the product sets
`sys.use_memfd=true` and Chromium's shared memory is memfd. libcutils'
`is_memfd_fd()` (24.0, with the size-seal check) recognises a memfd by
`readlink()` of `/proc/self/fd/N`. The renderer
(`com.android.webview:sandboxed_process0`, `isolated_app`, seccomp
filter) gets EPERM for `readlinkat`, so every memfd looked like an
ashmem fd and failed in the `ASHMEM_GET_SIZE` ioctl: ~16k pairs of
`E ashmem: readlink(/proc/self/fd/N) failed: Operation not permitted` /
`Unable to stat ashmem device`. No shared memory, no frame. Not GPU, not
network, not SELinux.

**Fix:** `patches/system/core/0001-libcutils-memfd-check-without-readlink.patch`
(applied by `build.sh sync`): when the readlink fails with EPERM/EACCES,
fall through to the existing seal check. Only a memfd created with
`MFD_ALLOW_SEALING` can carry `F_SEAL_GROW|F_SEAL_SHRINK`, so the size
guarantee is unchanged.

**Only the renderer showed it** in the logs that survive: the
`w190f` run kept only `verify.txt`, so the check used `wv207-run1`
(same product, pre-fix): all 16121 ashmem/readlink lines come from the
one sandboxed renderer (pid 2722, tid 2749). No other process logged
them (the other `ashmem` lines are the unrelated HIDL allocator
notice); `webview_zygote` never started in that run and no other
isolated process (media extractor etc.) appears.

**Verified** (2026-12-13) on a full image, `wv207b` (kernel build
`doha-mainline-kernel-out-201`, ADB_KEY, `CMDLINE_EXTRA="msm.separate_gpu_kms=1
androidboot.slot_suffix=_b androidboot.doha.timeout=900"`; the default
`CMDLINE_EXTRA` lacks the slot suffix, which `test-boot.sh` rejects),
`build.sh sync build` then `test-boot.sh run <img> wv207-fix super`. The
same local page as above (red background, "HELLO 207") through
`adb reverse`: Jelly's page area is red (92.6% of the screencap within
20% of the page colour, centre pixel 175,0,0; the page's own #f00
is dimmed by the panel), not black; `jelly-fixed.png`. Logcat of the
whole boot plus the page load: 0 `ashmem` readlink / "Unable to stat
ashmem device" lines (before: 16121). `build.sh sync` left the tree
as this branch's patch plus the doha-lineage patches already in the
base tree (fastboot `GetDeviceLockStatus`, init `SetSafetyNetProps`),
and the libcutils diff equals the patch. Logs
`~/doha/mainline/logs/wv207-fix/`. Not checked: `https://example.com`
over Wi-Fi (Wi-Fi connecting is broken without the fix of #205, which
isn't merged); the fix doesn't touch networking.

## 22. Navigation bar (#245)

AOSP's `config_showNavigationBar` defaults to false, so the mainline image
showed no navigation bar (the LineageOS build gets `true` from
`device/qcom/common`, which the mainline product doesn't inherit). The
device tree now has a static overlay, `overlay/frameworks/base/core/res/res/values/config.xml`,
wired in by `DEVICE_PACKAGE_OVERLAYS` in `device.mk`. Verified in image
`m9a-222b` (see #245).

## 23. USB modes: MTP, PTP, tethering, charging only (#254)

**Written, not built, not run.** Everything below comes from reading AOSP
and the kernel Kconfig; no image has been built and no phone was involved.

Why the USB notification did nothing: the framework's `UsbDeviceManager`
calls the gadget HAL's `setCurrentUsbFunctions(bitmask)` and does not set
`sys.usb.config` itself. Our `android.hardware.usb.gadget-service.example`
only logged, so adb (set up by `init.doha.rc` and AOSP's
`init.usb.configfs.rc`) was the only thing that ever worked.

What the change does:

- **Kernel** (`config-android.fragment`): `USB_CONFIGFS_RNDIS`, `_NCM`,
  `_ECM` (all `depends on USB_CONFIGFS && NET`, select `USB_U_ETHER` and
  their `USB_F_*`; checked in `drivers/usb/gadget/Kconfig` of the kernel
  tree). Mainline has no f_mtp/f_ptp.
- **HAL** (`patches/hardware/interfaces/0001-usb-gadget-...patch`, applied
  by `build.sh`'s `apply_patches`): `UsbGadget.cpp` maps the bitmask to a
  mode name and sets the vendor property `vendor.usb.config`: `none`,
  `adb`, `ffsmtp`, `ffsptp`, `rndis`, `ncm`, `midi`, each optionally with
  `,adb`. `tearDownGadget()` sets `none` first. It also stops returning a
  service-specific error on success (the stub did). Accessory and audio
  source answer `CONFIGURATION_NOT_SUPPORTED`. Names avoid AOSP's `mtp`
  and `ptp`, whose triggers link `mtp.gs0`/`ptp.gs1`.
- **init** (`init.doha.rc`): `ffs.mtp`, `ffs.ptp`, `ncm.gs6` function dirs
  and functionfs mounts at `/dev/usb-ffs/{mtp,ptp}` (uid/gid 1024) next to
  adb's. `vendor.usb.config` is copied to `sys.usb.config` with a distinct
  `idProduct` per mode (so hosts re-enumerate). Triggers for `ffsmtp`,
  `ffsptp`, `ncm`, each with an `,adb` form that starts adbd and waits for
  `sys.usb.ffs.ready` like AOSP's. `rndis`, `midi`, `adb`, `none` use
  AOSP's own triggers. adb stays in every mode while the framework
  asks for it (the framework adds ADB to the bitmask when adb is on).
- **Binding the UDC for MTP/PTP**: `doha_usb_bind.sh` (oneshot, started
  by the triggers) waits up to 5 s for `/dev/usb-ffs/<mtp|ptp>/ep3`,
  which MtpServer creates by writing the descriptors, then writes the UDC.
  On timeout it falls back to adb alone in every mode (starts adbd if
  needed, links ffs.adb, binds, sets `sys.usb.config` back to `adb`) and
  logs; p1215a left adb off for ~25 min before this. The HAL
  does not wait for it: MtpServer starts after the HAL call returns.
- **UsbService** (p1215a: `Can't find service: usb`, so MtpServer never
  ran): SystemServer starts it only if the package manager has
  FEATURE_USB_HOST or FEATURE_USB_ACCESSORY. device.mk now ships
  `android.hardware.usb.accessory.xml`. Host is not claimed: dwc3 has a
  role switch (#153) but host mode is untested; add
  `android.hardware.usb.host.xml` after testing an OTG cable. MtpService
  comes from handheld_system.mk.
- **sepolicy**: the property context file must be `property_contexts`
  (p1215a named it `vendor_property_contexts`, so
  `vendor.usb.config` stayed `vendor_default_prop` and the HAL's set was
  denied). `vendor.usb.config` property type and context, HAL
  `set_prop`. `/dev/usb-ffs/mtp` needs no label of our own in theory
  (functionfs files carry the `functionfs` genfs label, which
  `mediaprovider` may use); marked as a guess in `file_contexts`. The
  bring-up image is permissive anyway, so collect denials first.

Known gaps and guesses:

- A `persist.sys.usb.config` of `mtp,adb` from an old boot would hit
  AOSP's broken `mtp,adb` trigger (links `mtp.gs0`); the framework
  re-applies its mode through the HAL right after boot, so this should
  only show as a short glitch. Untested.
- The HAL answers `SUCCESS` as soon as the property is set; for `ffs*`
  modes the bind happens later. If the framework times the call out,
  look at `UsbDeviceManager` logs.
- The tethering NCM regex (`config_tether_ncm_regexs`) is empty, so NCM
  would not be offered by the tethering UI; `rndis` matches `usb\d`
  already. Left for after the first test (ticket step E).
- `-Werror` C++ build of the patched HAL and the sepolicy build were not
  run. The patch applies cleanly to the 24.0 base (`git apply --check`).
- Unchecked: that `no_disable_ep` is not needed (left out on purpose),
  and whether MtpServer opens `/dev/usb-ffs/mtp` as `mediaprovider`.

### Test plan (phone plugged into a host; pick the mode in the notification or Settings > Connected devices > USB)

0. `adb shell dumpsys usb`, `ls /config/usb_gadget/g1/functions
   /config/usb_gadget/g1/configs/b.1`, `cat /config/usb_gadget/g1/UDC`
   before and after each switch, `adb logcat -s UsbDeviceManager
   UsbGadget doha_usb_bind MtpService`, `getprop vendor.usb.config
   sys.usb.config sys.usb.state`, avc denials in `dmesg`/logcat.
1. MTP (File transfer): `lsusb -v -d 18d1:4ee2` shows interface class
   0x06; `mtp-detect` or `gio mount -l` lists the phone and its storage;
   copy a file both ways and compare sha256. `adb devices` still lists
   the phone (mtp,adb composite).
2. PTP: same with `gphoto2 --auto-detect` or `gio`, id `18d1:4ee6`.
3. Tethering: select USB tethering (RNDIS). The host gets a new
   `usb0`/`enx...` interface (`rndis_host`), gets 192.168.42.x from the
   phone, and pings the phone and, with Wi-Fi as uplink, an internet host.
   No mobile data with a SIM where data costs money. Back to charging only: the
   interface disappears.
4. Charging only: `lsusb` shows only adb (or nothing with adb off) and
   `dumpsys battery` shows charging.
5. NCM by hand: `adb shell setprop vendor.usb.config ncm,adb`, host sees
   `cdc_ncm`.
6. Regression: reboot, adb still comes up; suspend/resume with the cable
   (#195, patch 0065) keeps USB in each mode.
Risk: bind before the descriptors (the reason for `doha_usb_bind.sh`),
and suspend with MTP active (untested).

### p1215b: host port wedged after boot (desk analysis 2026-12-15)

Full analysis: `~/doha/mainline/m5-orchestration/research/usb-254-p1215b.md`.
Likely trigger (already in p1215a, which survived it once): init binds
the UDC for adb at about 64 s, usbd asks the gadget HAL for the same
`adb` 300 ms later, and the HAL tore the gadget down and rebound it while
the host was enumerating. Changes made for it:

1. Gadget HAL: a request for the mode that is already `sys.usb.config`
   does nothing (no `none` step, no UDC yank).
2. Keyed test builds (`ro.vendor.doha.adbkey_build=1`) run `svc power
   stayon usb` at `sys.boot_completed=1` (`rootdir/test/doha-test.rc` since
   #231, formerly `doha-usb-boot.rc`); never in release images. Release builds still suspend with the link active
   (dwc3-qcom holds no wakeup source): a kernel task, not filed yet.
3. `doha-usb-dmesg.sh` (keyed builds only since #231) copies at most 60 early dwc3/udc/gadget/ffs/
   configfs lines to kmsg at `sys.boot_completed=1` (prefix `early-usb:`),
   so the bring-up window survives in pstore.
4. `doha_usb_bind.sh`: the adb fallback only sets `vendor.usb.config=adb`
   (one owner of the UDC).

Left for later (fix 3 of the analysis): a clean unbind. AOSP's `write UDC
"none"` fails with EBUSY on mainline (only an empty string unbinds,
`configfs.c`); try `write /config/usb_gadget/g1/UDC "\n"`, or unbind in
the HAL's `tearDownGadget` (needs a sepolicy rule). Untested.

Test order (each step one image, the 25-min doha_return timer is the net;
if the host port wedges: `doha83-usb-port reset` or replug, read pstore
after the return to LineageOS):

1. Image with fixes 1-3. Expect one UDC bind at about 64 s, no
   `vendor.usb.config=none` at boot, adb up. Check `service check usb`,
   `dumpsys usb`, `getprop | grep usb`, `ls /dev/usb-ffs/mtp`. If it still
   wedges with no teardown at boot, the cause is in the kernel (dwc3):
   rebuild a387c74 with the same fixes to compare.
2. MTP over adb: `svc usb setFunctions mtp` (keeps adb); host sees
   18d1:4ee2, `mtp-detect` works, adb comes back.
3. PTP the same way, then `svc usb setFunctions` (empty) back to adb.
4. Only then the clean-unbind fix, and anything else, each in its own image.
The host-side wedge on a deliberate UDC unbind about 100 ms after bind
may be a dwc3 bug: separate kernel ticket.

## 24. SELinux policy for enforcing (#231)

The image boots permissive by default (`androidboot.selinux=permissive`);
`SELINUX=enforcing` builds one that enforces, see "Building an enforcing
image" below. The policy in `sepolicy/vendor` and `sepolicy/system_ext/private` was written
from the denials of image p1217a and checked without the phone: it
compiles with the tree's tools, passes the platform's neverallows (user
variant) and `sepolicy_tests`, and allows the recorded denials except
harmless ones. **No image had booted enforcing yet when this was written;** image p1219c did on 2026-12-16 (modem, Wi-Fi, hotspot, sensors, video: 0 denials of ours), with the bring-up helpers still in `su`.

First image with it: `p1218a-adbkey` (2026-12-16, branch combo-1218), still
permissive. The build's neverallow check passed and only `su` and Lineage's
`backuptool` are permissive domains. It booted permissive and then ran with
`setenforce 1`. What that found is fixed in the policy, compiled and replayed
offline, **not yet in an image**:

- An enforcing boot would have had no modem and no Wi-Fi: `doha-partition-ro`
  and `doha-rmtfs-prep` may not use the read-only ioctls (BLKROSET,
  BLKROGET), and `rmtfs` may not bind QRTR port 14, which needs
  CAP_NET_ADMIN. `setenforce` after boot can't show either.
- The hardware decoder may not map the message queues of apps (memfd), so
  video stalled. The platform has that rule for its software codecs only.
- `iw` may not look up `wlan0`, so there would be no `wlan1` (hotspot).
- Smaller: KeyMint reads the serial number, the USB HAL looks for a power
  supply, SurfaceFlinger reads `vendor.display.vds_allow_hwc`, installd asks
  fsg for quotas (silenced).
- Found by reading, never seen: the radio HAL may not open the rtnetlink
  socket that makes the `rmnet_data*` links of mobile data.

The boot log has every audit number from the first on, so it holds all
denials of that boot (which formatted and checked `/data`), except a few lost
around 70 s after boot and in states it didn't reach.

- Labels do most of the work: `/dev/dri`, the block devices by name, the
  sysfs paths of this DT, Mesa and minigbm as same-process libraries,
  firmware, properties. AOSP's own rules then apply.
- `policy_capabilities` declares `memfd_class`, as Cuttlefish does. The
  kernel supports it; without it every memfd counts as a `tmpfs` file and
  the HALs' message queues (audio, sensors, power, codecs) are denied.
- init refuses to start a service without a domain once enforcing, so
  each of our services has one. The platform forbids vendor services to
  mount or to override file modes, so the rc files mount persist and
  fsg, and the scripts run as the files' owner. The owners in `/data`
  changed: **wipe `/data`** when coming from an older image.
- The bring-up helpers are split, see "Test-only helpers" below.

Order of tests: (1) boot this build permissive with the timer, check
`ps -AZ` (nothing of ours in `u:r:init:s0`), `ls -Z` and the avc lines;
(2) `setenforce 1` at runtime, timer running, and use everything (undo:
`setenforce 0` from root adb, or the timer); restart HALs one at a time;
(3) only then `fastboot boot` an image built with `SELINUX=enforcing`. (2)
doesn't cover what happens early in boot: labels of userdata, misc and
metadata, the boot HAL, KeyMint, the allocator, SurfaceFlinger.

### Building an enforcing image

`SELINUX=enforcing mainline/android/build.sh sync`, then `build` with the
same variables. `sync` writes the mode to `kernel.mk`, `BoardConfig.mk` puts it
on the kernel command line, and the output name gets `-enforcing`. `build`
refuses a tree that was synced in the other mode, and `container-build.sh`
checks the command line in `boot.img`.

An enforcing boot that hangs has one automatic way back: the bring-up timer.
The hardware watchdog doesn't help, since `watchdogd` goes on feeding it while
Android is stuck. (A crash of init or a kernel panic does reset the phone by
itself.) So `SELINUX=enforcing` stops unless `ADB_KEY` is given and
`CMDLINE_EXTRA` has both `androidboot.doha.timeout=<s>` and
`androidboot.slot_suffix=_b` (elsewhere than on slot B `doha_return.sh`
refuses to wipe). `SELINUX_NO_RETURN=1` skips this, for a release: **such an
image can hang until someone holds the power key; never boot it
unattended.**

Why the timer works while enforcing:

- It runs in `su`. We build the `userdebug` variant, whose policy has `su` as a
  permissive domain (with `ro.debuggable=0`, which is something else).
  `container-build.sh` reads the built policy: a keyed build must have a
  permissive `su`, and no domain but `su` and Lineage's `backuptool` may be
  permissive in any build. A `user` build has neither.
- init itself is not permissive. The policy lets it start `su` services
  and lets the vendor rc files read `ro.boot.doha.timeout` and
  `debug.doha.*`, or init would drop those triggers. On p1219c, enforcing,
  the timer ran and waited for its alarm.
- The wipe and the reboot ran while enforcing on p1221a. Both go out
  from `su`; the reboot is then init's work. If the phone is still up 180 s
  after the deadline, `doha_timeout.sh` now resets it through
  `/proc/sysrq-trigger`, without init.

What is left: init not getting as far as `early-init`, without crashing.
Then there is no timer and no watchdog either.

### Phone runs of p1221a, enforcing (2026-12-17)

Test unit (FocalTech), runs `p1221a-t600`, `p1221a-full` and `p1221a-full2`
in `~/doha/mainline/logs/`.

- **The way back works while enforcing.** Left alone, the timer wiped
  userdata and rebooted to LineageOS through `doha_return.sh` (600 s and
  1800 s). The sysrq fallback was never needed, so it is untested.
- The first boot formatted `/data`; adb after 79 s. No crashes.
- Passed: MTP, PTP and NCM and back, Wi-Fi scan, Bluetooth off and on, a
  tone, vibration, sensors, the GNSS HAL starting, brightness, screen off
  and on, `test-boot.sh restart` with `/data` kept.
- One denial of ours: `doha_usb_bind` `write` on the gadget directory, once
  per MTP or PTP switch. The bind worked: the shell opens `UDC` with
  O_CREAT, and the kernel falls back to a plain open. Now a `dontaudit`,
  built after p1221a.
- Switch modes with `svc usb setFunctions`. Setting `vendor.usb.config` by
  hand fails, and `none` stops adbd.
- Not tested: suspend, SIM, calls, mobile data, a GNSS fix, OTA, camera (the
  image has no camera device), and other hardware variants.

### Desk audit (2026-12-17, branch enforcing-231)

Our services, scripts and HALs, and the HALs we patch, were compared with the
compiled policy by reading their source: files, devices, properties, sockets,
capabilities and the user they run as. For AOSP's unpatched HALs the evidence
is the recorded denials, replayed against the policy. Nothing ran on the
phone.

- **`doha_usb_bind` would have failed while enforcing, but not for the
  reasons expected.** It may read `sys.usb.config` and run `/vendor/bin/sh`
  (the platform allows both to every vendor domain). But it ran as root with
  only group root, and the gadget's directories are 0770 shell, the ffs mounts
  0770 mtp. Root passes those modes only with CAP_DAC_OVERRIDE, which its
  domain doesn't have: no MTP, PTP or USB network (NCM). It now has the
  groups `shell` and `mtp`, so the capability isn't needed.
- `doha_rtc.sh` could read `ro.build.date.utc` as well; it now uses
  `ro.vendor.build.date.utc`.
- The USB gadget HAL looks for a power supply after each mode switch:
  allowed, it finds nothing.
- The radio HAL has what mobile data needs (the rtnetlink socket, its
  message types, NET_ADMIN), and the audio HAL what calls need.
- All denials in the logs of p1218a to p1220c that aren't from `shell` are now
  allowed or silenced on purpose. Older logs leave only labels that have
  changed since.
- `dontaudit` rules that cover our domains hide nothing they need, so a clean
  permissive run is good evidence for the paths it took.

The policy passes the neverallows for `user` and `userdebug` and the
`sepolicy_tests`; `host_init_verifier` accepts both rc files.

Not covered by any run in the domains of today: the USB modes other than
adb, setting the clock from a saved offset (p1220b only saved one), and,
while enforcing, the first boot that formats `/data`, suspend, SIM, calls,
mobile data, GNSS and an OTA update.

### Test-only helpers

Some helpers exist only to run tests on the phone. They are in a test
package that only keyed builds (`ADB_KEY` given to `build.sh`, the output
name ends in `-adbkey`) contain:

- `doha_timeout`: the bring-up timer. With `androidboot.doha.timeout=<s>` on
  the kernel command line it wipes userdata and reboots after that long.
- `doha_return` (`debug.doha.return=1`, or `/vendor/bin/doha_return.sh`): the
  wipe and reboot back to LineageOS on slot A.
  Since p1221w it stops zygote, tries `umount /data`, wipes, then re-reads
  blocks 0-1 with O_DIRECT and logs/reboots `-nowipe` if they are not zero.
- `doha_adbwifi`: adb over Wi-Fi that wakes the phone.
- `doha_stayon`: keeps the phone awake while a cable is plugged in.
- `doha_usb_dmesg`: copies the early USB log lines to the kernel log.

Why they are not in every image: `debug.doha.return` lets any shell user
wipe the phone, and all of them run as `u:r:su:s0`, a domain that only
userdebug policy has (and permissive). A `user` variant build has no `su`,
so these could not start there at all. Our builds are the `userdebug`
variant (`breakfast ... userdebug`), keyed or not. `getprop ro.build.type`
still says `user` and `ro.debuggable` is 0, because LineageOS's init
overrides those properties at boot: don't judge the variant by them, use
`ro.build.flavor`. They have no domain of their own on purpose:
they are test aids, not part of the product.

The files are `rootdir/test/*` and `rootdir/test/doha-test.rc` (installed as
`/vendor/etc/init/doha-test.rc`), listed in `device-test.mk`. `build.sh`
adds `device-test.mk` to the product exactly when `ADB_KEY` is given, in the
same generated file that installs the adb key and sets
`ro.vendor.doha.adbkey_build=1`. `build.sh sync` also deletes the old
copies of these files from `out/`, which a plain build would keep.
`container-build.sh` then checks the image: the five files must exist in a
keyed build and be absent in an unkeyed one, and an unkeyed build must have
no `debug.doha.return`, `doha_timeout` or `u:r:su:s0` in `/vendor/etc/init`.

How to tell which kind an image is: `getprop ro.vendor.doha.adbkey_build`
prints 1 and the build number starts with `adbkey.`; `ls
/vendor/etc/init/doha-test.rc` exists; `-adbkey` is in the image folder's
name. Never publish or hand out a keyed image.

Two helpers a release does need have their own domains
(`sepolicy/vendor/doha_helpers.te`):

- `doha_rtc` (`doha_rtc.sh`): the wall clock across reboots (#201). It may
  set the time (CAP_SYS_TIME), read the RTC's sysfs files and use its own
  directory `/data/vendor/doha` (label `doha_rtc_data_file`), nothing else.
- `doha_usb_bind` (`doha_usb_bind.sh`): binds the USB gadget for MTP and PTP
  (#254). It may use the gadget's configfs and the FunctionFS endpoints.
  Only init may set `sys.usb.state` (platform neverallow), so the script
  now sets `vendor.doha.usb.bound` and `init.doha.rc` copies it.

Both scripts start with `#!/vendor/bin/sh` and the services have no
`seclabel`: init puts them in their domain because of the script's file
label (`file_contexts`). `host_init_verifier` accepts both rc files.

The bring-up timer's chain in a keyed build (it armed on p1220b, permissive;
`debug.doha.return` wiped and returned there too): `androidboot.doha.timeout=N` on the command line,
which the kernel exports as `ro.boot.doha.timeout`; `/vendor` is mounted in
first stage, so init has read `doha-test.rc` before `early-init`; `on
early-init && property:ro.boot.doha.timeout=*` starts service `doha_timeout`
(`u:r:su:s0`), which runs `/vendor/bin/doha_timeout.sh N`; the script arms
`/sys/class/rtc/rtc0/wakealarm`, waits on `/dev/rtc0`, and at the deadline
runs `/vendor/bin/doha_return.sh doha-timeout`, which refuses on slot A,
zeroes the first 64 MiB of userdata and sets `sys.powerctl`
`reboot,doha-timeout`. If that doesn't take the phone down in 180 s, the timer
resets it with sysrq. An unkeyed build has none of these files, so the
command-line property does nothing there.

## 25. Battery level (#302)

The health HAL (`android.hardware.health-service.example`) needs no setup: it
takes the first supply of type Battery, `pmi632-battery`. What it reports,
what the driver may and may not write, and how to switch charging on:
`PMI632-CHARGER.md`, "State after #302". Built 2026-12-17, not run yet.

- SELinux: `genfs_contexts` labels the charger's `power_supply` folder
  `sysfs_batteryinfo` and the wakeup sources of both supplies `sysfs_wakeup`.
- The HAL wakes the phone every 10 minutes on battery and every minute with a
  cable in, which it didn't do without a battery. Compare drain runs (#232)
  only with runs that have the driver too.
- Expected in Settings and `dumpsys battery`: plugged in, status "not
  charging" (4), a level that drops under load, no current.
- TEMPORARY: keyed test builds don't shut down at 0 %
  (`overlay-temp-302-no-battery-shutdown`). `container-build.sh` fails a build
  without `ADB_KEY` that has it.

## 26. Mobile data: the switch in Settings (#229)

Mobile data works (p1221a, 2026-12-17, IPv4 on LTE), but until now only after
setting a property of the radio service by hand at every boot, because data
costs money on some SIMs. Now the switch in Settings decides, and a freshly
wiped image uses no mobile data until someone turns it on. Written at the
desk; **not run on the phone yet**.

Android's side (paths under `frameworks/opt/telephony/.../telephony/`):

| What | Where | Our image |
|---|---|---|
| The switch, when never touched | `data/DataSettingsManager.java` `isUserDataEnabled`, and `DatabaseHelper.java` at the first boot: `ro.com.android.mobiledata` (unset: on) | `false` (vendor/lineage, repeated in `device.mk`) |
| Before setup is finished (`device_provisioned=0`) | `isProvisioningDataEnabled`: `device_provisioning_mobile_data`, else `ro.com.android.prov_mobiledata` (unset: off); the switch is ignored | `false` in `device.mk`. LineageOS' setup wizard doesn't touch data |
| A new SIM | `GlobalSettingsHelper.java`: one slot means **one switch for all SIMs**, so a new SIM inherits "on" | the radio service refuses it |
| With the switch off | `data/DataNetworkController.java` `evaluateNetworkRequest` still allows emergency APNs, SUPL in an emergency call, restricted requests, types the carrier doesn't meter (IMS, XCAP, CBS, FOTA, ...), and MMS with "MMS messages" on | the radio service refuses all of them |

`container-build.sh` checks both properties in the built image. Mobile data
on the 4.14 builds after a wipe came from data before setup being on there
(`DSMGR` logs `getDataEnabled during provisioning retVal=true`); the mainline
logs show the property as `false`.

The radio service (qcom-open-daemons `daemons/radio-hal`, README "Mobile
data") makes a data call only if all of these hold:

1. `persist.vendor.radio.open.data` is `1` (`device.mk`). To force data off,
   also across reboots: `adb root`, then
   `setprop persist.vendor.radio.open.data 0`. Unset or unreadable is off.
   The old `vendor.radio.open.data` does nothing any more.
2. Android reported the switch as on (`setUserDataEnabled`).
3. It was turned on with this SIM in (a short hash of the ICCID in
   `persist.vendor.radio.open.data_sim`). For a new SIM the service must see
   the switch **on, off and on**, all with that SIM in. If it shows on, turn it
   off and on. If it was off, also after a wipe, turning it on isn't enough:
   turn it off and on once more. If it was already on when setup ended, that
   on may have been reported too early to count: then it takes off, on, off,
   on. A SIM allowed before needs nothing. Only
   what Android reports after setup is finished counts
   (`vendor.radio.open.setup_finished`, which `radio-hal-open.rc` copies from
   system_server's `persist.sys.device_provisioned`: a platform neverallow
   keeps vendor services from reading that one).

   Why not off then on: Android reports that without anyone touching the switch
   (next table), and the report doesn't say who changed it. Refusing too often
   costs a tap, allowing too often costs money on some SIMs.

   **Before sharing a bug report, remove the value of
   `persist.vendor.radio.open.data_sim`** (it is in the `getprop` output). The
   hash isn't a secret: ICCIDs have few unknown digits once the issuer is known,
   so trying them all leaves a short list, and equal values show the same SIM.

| Android reports the switch (`setUserDataEnabled`) | What it sends, one slot | Counts as a choice |
|---|---|---|
| Boot, phone process start: `onInitialize`, `onDataServiceBound`, then SIM_LOADED | the setting each time (before setup is finished: the provisioning value, off) | no |
| SIM insert or swap, modem or radio service restart: SIM_LOADED | the setting, once | no |
| Setup finished (`EVENT_PROVISIONED_CHANGED`) | off before, then the setting: **off, on** if an earlier SIM left it on | no |
| `svc data enable` before setup is finished | on (the new setting), off at the next report (the provisioning value, e.g. at SIM_LOADED), on when setup ends: **on, off, on** | no: what comes before the end of setup is ignored |
| More than one slot: one setting per SIM | the default or the old SIM's value until the subscription is known, then the new one: can be **off, on** | no |
| Someone changes the switch (`setUserDataEnabled`) | the new value, once | at on, off, on |

   The service forgets what it saw when the SIM is removed, replaced,
   unreadable or loaded again, at a modem restart, and when the phone process or
   the service itself restarts. It can't tell a person from `svc data`, an app
   that may set the switch, or from `device_provisioned` and
   `device_provisioning_mobile_data` being changed back and forth over adb
   after setup was finished once. An earlier version of this section said that
   Android never makes on, off, on by itself; before setup is finished it does
   (table).

   SELinux lets the service write only `data_sim`; the gate `data` it can read.
4. The modem confirmed that it reports card events, and the card status was
   read after that. If not (refused, timeout, smaller mask), data stays off and
   the service asks again after 1, 2, 4, 8, 16 and then every 30 s, ten times,
   and then every 10 minutes. A card status indication then starts the quick
   retries again.

The service reads the ICCID at every card status and again at the start of
each data call; while a read is under way no network is started. If the
ICCID can't be read, data goes off (also a call that is up) and the read is
repeated at the same intervals, ten times, then at the next card status and once
at each data call request that lacks only the ICCID. An allowed SIM comes back by itself. These waits don't wake the phone.

It logs `setupDataCall refused: <reason>` (tag `radio-hal-open`) and answers
with a failure Android retries, so the APN isn't marked as permanently failed
any more.

Consequences: no MMS while the switch is off, even if Settings allows it, and
IMS (VoLTE) would need an exception. Still possible with the switch off: the
modem's own LTE attach and signalling, which carry none of Android's
traffic. The switch can be turned on without Settings by the quick settings
tile, `svc data enable`, a LineageOS profile with a mobile data action, or
enterprise enrolment. Roaming is on by default once the switch is on
(`ro.com.android.dataroaming=true`).

Phone checks, first without a SIM, on wiped userdata and before any
`svc data` or `settings put`:

1. `getprop` (as root) shows `ro.com.android.mobiledata` and
   `ro.com.android.prov_mobiledata` `false`, `persist.vendor.radio.open.data`
   `1`, `persist.vendor.radio.open.data_sim` empty.
2. `settings get global mobile_data` is 0, `device_provisioning_mobile_data`
   null, also after finishing the setup wizard.
3. Labels: `getprop -Z persist.vendor.radio.open.data` and
   `vendor.radio.open.setup_finished` are `vendor_radio_open_prop`,
   `..._sim` is `vendor_radio_open_sim_prop`. `setup_finished` is empty before
   setup is finished, `1` after it and after each later boot.
4. Radio log: `SET_USER_DATA_ENABLED enabled=false` without an error;
   `radio-hal-open`: `mobile data switch: off`. No denial for
   `hal_radio_open`, and no `UIM Register Events:` warning.
5. `svc data enable`, `disable`, `enable`: the log shows the switch on, off and
   on, and never `mobile data switched on for this SIM`; `data_sim` stays empty
   without a SIM. `svc data disable` again.

Then with a SIM on which data is allowed, switch still off, setup finished,
Wi-Fi off: for five minutes no `rmnet_data*` in `ip addr` and no
`ni{MOBILE ... CONNECTED` in `dumpsys connectivity`. Switch on: address and
ping within seconds (a new SIM: on, off, on, with setup finished:
`setup_finished` is `1`), `data_sim` is 8 hex digits. Switch off: gone within 5 s.
On, reboot: data comes back by itself. `setprop persist.vendor.radio.open.data
0`: gone within 5 s, log says why, APN not "permanently failed"; `1`: back
within about 15 s without touching the switch. Restart the radio service
with data on: data comes back. Another SIM can be simulated with this one:
switch on, `setprop persist.vendor.radio.open.data_sim 00000000`, restart the
radio service: no data, the log asks to turn the switch off and on, and doing
that (twice, if Android hasn't reported it on since) brings data back.

### Friendlier approval of a new SIM (#306, desk only)

Owner, 2026-12-17: off, on, off, on for a new SIM is not wanted in the long
run (low priority), but a SIM that costs money must not get data without a
person's action. Design:

- Android has no signal "a person approved this SIM"; `setUserDataEnabled`
  can't say who changed the switch (table above). So the approval is a
  separate, explicit channel to the radio service, which stays the only
  gate. qcom-open-daemons branch `sim-approve-306b` (pinned in
  `mainline/userspace/pins.txt`): the service publishes
  `vendor.radio.open.approval_needed` = id of the SIM that waits (set when a
  setup is refused as "other SIM", empty otherwise), and takes
  `vendor.radio.open.approve_sim` = that id.
- Safety kept: the approval counts only if setup is finished, the value is
  the id of the SIM that is in, and Android's switch is on (it never turns
  data on, default off stays). It is cleared when it counts and at every SIM
  change or removal, so no old approval allows a SIM later (A, B, A needs a
  new approval). Nothing approves by itself; the service has no rule to
  write it, and the property type has no writer but the service's clear and
  root over adb. The toggle route still works.
- Review fixes (306b): (a) the result of clearing `approve_sim` is checked:
  if the clear fails the approval is refused, and no approval counts until a
  clear works. (b) An approval written while the switch is off or setup
  unfinished is void: the service clears `approve_sim` whenever Android
  reports the switch off or turning on (and when setup is unfinished at the
  time it looks), so only a write made while the switch is already on
  counts. This is why the writer procedure changed (below).
- `sim_id` is a 32-bit hash of the ICCID: an approval proves the same hash;
  a collision between two SIMs is negligible.
- It is looked at at `setUserDataEnabled` and `setupDataCall`. Android gets
  no retry time for "other SIM", so the writer procedure is: (1) switch
  on (`svc data enable`): data stays refused and `approval_needed` is
  published; (2) re-read `approval_needed` (the first ICCID read after a SIM
  change clears an approval written earlier, so don't reuse an old value)
  and write it to `approve_sim`; (3) make Android try again WITHOUT turning
  the switch off: a second `svc data enable` (a dialog:
  `TelephonyManager.setDataEnabled(true)`), which should make Android repeat
  its report and retry. Switching off after the write voids the approval.
  Whether Android repeats the report for an enable while already on is to
  be checked on the phone (check 4); if not, a person's off, on, off, on
  still works.
- Not done: the dialog itself. Plan: a small platform-signed system app
  that on SIM_STATE_CHANGED/LOADED reads `approval_needed`, shows a
  notification "Allow mobile data for <carrier>? This may cost money",
  and on "Allow" turns the switch on, writes `approve_sim` and re-requests. It
  needs sepolicy (read `approval_needed`, set `approve_sim`; check the
  neverallows for platform domains on vendor-internal properties, a
  `vendor_public_prop` type may be needed) and an image build, so it's a
  separate step. Until then the approver is root over adb.
- Host tests (`cargo test` in `daemons/radio-hal`, 6 new): approval allows
  the new SIM without off/on; does not count for another SIM, garbage, empty,
  switch off (and is void then), setup not finished, data property 0,
  no SIM; doesn't survive a SIM change; written while the switch is off (or
  setup unfinished) it is void when switched on later; the writer procedure
  works; a failed clear refuses the approval and none survives a SIM swap.

Phone checks for the next image (no SIM, or a SIM with a data plan only; never
a SIM where data costs money; `adb root`; turn data off after each check):

1. `ls -Z`/`getprop -Z vendor.radio.open.approve_sim` and
   `approval_needed` are `vendor_radio_open_approval_prop`; no denial for
   `hal_radio_open` in the log; setting both props as root works.
2. SIM with a data plan, wiped image, setup finished, switch off: both props empty.
   Switch on (`svc data enable`): `approval_needed` becomes the SIM id after
   the first refused setup, `data_sim` stays empty, no `rmnet_data*`.
3. A wrong id in `approve_sim` (`00000000`), then `svc data disable; enable`:
   still no data, the log has no `approved`.
4. With the switch on and `approval_needed` set: `setprop
   vendor.radio.open.approve_sim <approval_needed value>`, then a second
   `svc data enable` (no off): log `mobile data approved for this SIM`, data
   within seconds, `data_sim` set, `approval_needed` and `approve_sim` empty.
   If Android doesn't retry, note it. `svc data disable` afterwards.
5. Switch off, write the approval, check data stays off and `approve_sim`
   is empty (void); switch on: still no data, the value stays empty. Also:
   write with the switch on, then `svc data disable`: `approve_sim` empty.
   Reboot after a good approval: data comes back (same as before).
6. SIM removed (if a tray swap is possible) with a pending approval written:
   `approve_sim` is empty after the card event.
Result of image p1221w (2026-12-18, tested the earlier version, before
the 306b fixes; test unit, no SIM; logs
`~/doha/mainline/logs/p1221w/phone/C-props*.txt`): check 1 passes. Both props
carry `vendor_radio_open_approval_prop`, they stay empty without a SIM, and
there are no `hal_radio_open` denials. Checks 2 to 6 need a SIM with a data plan and
are still to do.

## Sources

- [Linaro: Dragonboard 845c in AOSP](https://old.linaro.org/blog/dragonboard-845c-in-aosp)
- [device/linaro/dragonboard](https://android.googlesource.com/device/linaro/dragonboard/)
- [Linaro: AOSP on Pixel3/PocoF1](https://old.linaro.org/blog/aosp-on-pixel3-pocof1-running-aosp-with-mainline-kernel-on-form-factor-devices)
- [Linaro: Mesa prebuilts README](https://source.devboardsforandroid.linaro.org/plugins/gitiles/linaro-vendor-package/+/fbe06e33f4c4081ed91d6b54e796c1a0872aacd1/src/db845c/mesa_prebuilt/README_UpdateMesaPrebuilts)
- [drm-hwcomposer issue 76 (db845c, v6.4)](https://gitlab.freedesktop.org/drm-hwcomposer/drm-hwcomposer/-/issues/76)
- [aospm on GitHub](https://github.com/aospm)
- [Collabora: Mesa on Android CI](https://www.collabora.com/news-and-blog/news-and-events/mesa-on-android-how-we-brought-turnip,-skiavk,-and-cuttlefish-to-ci.html)
- [Collabora: Android, enabling mainline graphics](https://collabora.com/news-and-blog/blog/2017/03/29/android-enabling-mainline-graphics)
- [Mesa issue 9453: turnip on Adreno 610](https://gitlab.freedesktop.org/mesa/mesa/-/issues/9453)
- [Mesa MR 20966: freedreno A610 support](https://gitlab.freedesktop.org/mesa/mesa/-/merge_requests/20966)
- [Mesa freedreno docs](https://docs.mesa3d.org/drivers/freedreno.html)
- [linux-msm (rmtfs, tqftpserv, qrtr, pd-mapper)](https://github.com/linux-msm)
- Local: `~/android/doha-24.0/{external/drm_hwcomposer,external/minigbm,external/mesa3d,hardware/interfaces,device/google/cuttlefish,device/motorola/amogus}`, `~/qcom-open-daemons`

### USB: why UsbDeviceManager was missing (p1215c, #254)

`dumpsys usb` showed only alsa_manager and settings_manager and `svc usb
setFunctions` threw at UsbService.setCurrentFunctions
(`Preconditions.checkState(mDeviceManager != null)`). Cause, from
UsbService's constructor: `mDeviceManager` is created only if
`/sys/class/android_usb` exists. That directory comes from the
Android-common kernel's gadget glue; the mainline kernel has only
`/sys/class/udc` (ConfigFS). The feature flag, the gadget HAL
(`android.hardware.usb.gadget.IUsbGadget/default`, found in the VINTF
manifest by usbd and the HAL in the p1215c logcat) and the properties
were all fine, and UsbPortManager is created only when a host or device
manager exists. Fix: `patches/frameworks/base/0001-usb-service-create-
UsbDeviceManager-with-a-udc.patch` also accepts `/sys/class/udc`, and the
overlay sets `config_enableUdcSysfsUsbStateUpdate=true` so connect/
configure state comes from the udc subsystem (the android_usb uevents
never arrive here). Untested on hardware: check `dumpsys usb` lists
"USB Device Manager", `svc usb getFunctions` answers, and the "USB state"
broadcasts follow the cable. The early-usb kmsg copy now drops `audit:`/
`avc:` lines (they filled its 60-line cap) and also runs at
`sys.usb.configfs=1`, not only at boot_completed.

### Follow-ups (usb-254-followup)

Written from the PR #271 review, not built or tested yet:
- Gadget HAL: for non-ffs modes (rndis, ncm, midi, adb) `setUsbConfig`
  now returns false when `sys.usb.state` has not reached the config after
  1 s, and the callback gets FUNCTIONS_NOT_APPLIED instead of SUCCESS. The
  ffs modes are still not waited for (doha_usb_bind binds them later).
  The teardown ("none") stays lenient.
- The "already in that mode" shortcut needs `sys.usb.state` to equal the
  request as well as `sys.usb.config`.
- `doha_usb_bind.sh` reads `g1/UDC` back after writing it and logs a
  failure to logcat and kmsg (and no longer sets `sys.usb.state` then);
  the two ncm actions in init.doha.rc call the script in `verify` mode
  for the same check (init's `write` reports nothing).
- Re-setting `vendor.usb.config` to the same value: only a comment in
  init.doha.rc, no change. Still open: seclabels `u:r:su:s0` and the
  hal_usb_gadget_default sysfs reads (later ticket).

#### p1215e results (2026-12-15, #254, commit bc9058c)

Image `p1215e-adbkey`, logs `~/doha/mainline/logs/p1215e/`. Boot: adb up,
`sys.usb.config/state/vendor.usb.config` all `adb`, dumpsys usb has device_manager.
`svc usb setFunctions mtp|ptp|rndis`: each applied (HAL "setCurrentUsbFunctions
0x5 -> ffsmtp,adb" etc., "called successfully", teardown completed every time,
`sys.usb.state` = the config, host ids 4ee2 / 4ee6 / 4ee4, adb stayed up). No
FUNCTIONS_NOT_APPLIED seen. Plain `setFunctions adb` is a no-op (stays rndis);
`setFunctions none` returns to 4ee7 (adb only). MTP: with keyguard dismissed,
mtp-detect lists "Internal shared storage"; mtp-getfile of a 1 MB file matches
sha256 (0199d4e0...). mtp-sendfile fails ("Invalid Object Handle", root or
Download/ as parent; not analysed). After every MTP session ends the gadget
falls back to adb-only (4ee7), so each libmtp tool needs its own
`setFunctions mtp`; once adb vanished from the host for ~70 s after a failed
send (4ee2 still enumerated), then came back. RNDIS: host gets
enx<mac> (DOWN), phone usb0 UP with 10.120.188.142/24; the host side
needs root (not available), so no ping.

#### p1215e MTP upload (2026-12-15, #254)

Image `p1215e-adbkey`, run `p1215e-2`, logs `~/doha/mainline/logs/p1215e-2/`.
The earlier "Invalid Object Handle" on `mtp-sendfile` was a libmtp client
problem, not the gadget or MtpServer: with the real parent id it works.
`mtp-sendfile up.bin 9` (9 = Download from `mtp-folders`) and
`mtp-sendfile up3.bin /Download` both uploaded 1 MB; on the phone both files
in /sdcard/Download match the host sha256 (715f5616...). `mtp-sendfile
up2.bin 4294967295` never reached the phone: libmtp looks the parent up in
its own folder list and prints "Parent folder could not be found" (root
needs a different libmtp invocation, not worth more time). MtpServer logged
"handle: 30, parent: 9". Fallback to adb-only after each session: the host
closes the session, `MtpServer: request read returned -1, errno: 108`
(ESHUTDOWN), UsbDeviceManager goes CONNECTED, DISCONNECTED, and 3 s later
"Setting USB config to (empty)", i.e. stock AOSP resets to the default
function after a disconnect; not a bug. A tool run straight after
`adb root` once saw 4ee1 (MTP without adb) and failed to open a session;
waiting for 4ee2 after `setFunctions mtp` avoids it.

### p1215f: bind race and ncm state (review follow-ups of #272)

1. **doha_usb_bind race**: init ignores `start` of a running oneshot
   service. A quick `ffsmtp` -> `ffsptp` switch while the first instance
   polled ep3 made it drop the stale bind and exit, and the second
   `start` was a no-op, so the UDC stayed unbound. The script is now a
   loop: after each wait it re-reads `sys.usb.config`, follows a change
   (up to 10 rounds), exits when the config is no longer an ffs mode,
   and checks once more after binding for a switch that arrived late.
2. **ncm state on a failed bind**: the ncm actions in `init.doha.rc` set
   `sys.usb.state` after the verify exec whatever it found. The verify
   mode now sets the state itself, only when the UDC reads back as the
   controller. A failed bind leaves the state alone, so the HAL's 1 s
   wait fails and the framework gets `FUNCTIONS_NOT_APPLIED`.
3. **Not changed, documented**: ffs modes still answer SUCCESS before the
   bind (MtpServer only starts after the HAL call returns, so the HAL
   can't wait; the framework never sees the 5 s fallback to adb, it only
   sees the phone stay reachable on adb). Fixing it needs the bind result
   reported back asynchronously, not a small change.
4. **Not changed, documented**: the "already in that mode" check reads
   `sys.usb.config` and `sys.usb.state` separately. A switch between the
   two reads can make it skip a teardown it needed. The window is
   microseconds and the HAL calls come from one framework thread; a
   proper fix needs a single property that carries both.
