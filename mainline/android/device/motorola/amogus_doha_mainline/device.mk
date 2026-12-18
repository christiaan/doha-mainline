# doha on a mainline kernel, M0 product skeleton (doha_android#158).
# AOSP generic HALs, Mesa freedreno (M5), blobs only as firmware files.

LOCAL_PATH := device/motorola/amogus_doha_mainline

# doha launched with Android 9 (API 28). It must stay below 29 for
# retrofit dynamic partitions (build/make/core/config.mk refuses them
# from 29 on), and 28 is the true launch level anyway.
PRODUCT_SHIPPING_API_LEVEL := 28

# Dynamic partitions on the physical system + vendor (BoardConfig.mk)
PRODUCT_USE_DYNAMIC_PARTITIONS := true
PRODUCT_RETROFIT_DYNAMIC_PARTITIONS := true

# A/B
AB_OTA_UPDATER := true
AB_OTA_PARTITIONS := \
    boot \
    system \
    system_ext \
    product \
    vendor
PRODUCT_PACKAGES += \
    update_engine \
    update_engine_sideload \
    update_verifier

# Boot control. Motorola's bootloader keeps the slot state in the GPT
# partition attributes (Qualcomm layout), not in misc like AOSP's
# android.hardware.boot-service.default, so use the open-source qti HAL
# (hardware/qcom-caf/bootctrl, built from source, no blob).
PRODUCT_SOONG_NAMESPACES += hardware/qcom-caf/bootctrl
PRODUCT_PACKAGES += \
    android.hardware.boot-service.qti

# fstab: in the ramdisk for first-stage mount, and in /vendor for the
# rest (mount_all in init.doha.rc).
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/fstab.doha:$(TARGET_COPY_OUT_RAMDISK)/fstab.doha \
    $(LOCAL_PATH)/rootdir/fstab.doha:$(TARGET_COPY_OUT_VENDOR)/etc/fstab.doha

# Uncompressed APEXes. Android 17's apexd mounts every APEX in the
# bootstrap step when init runs with one mount namespace
# (ro.init.mnt_ns.count=1, "mount_before_data"), before /data exists to
# decompress .capex files into, and refuses compressed ones there: the
# tethering APEX (netbpfload) never came up and init rebooted with
# "netbpfload-missing" (M1 run m1-170d, #170). The 4.14 product turns
# compression off too (device/motorola/common, for other reasons).
OVERRIDE_PRODUCT_COMPRESSED_APEX := false

# Mainline has no ashmem. libcutils only uses memfd instead when
# sys.use_memfd is true or the vendor API level is >= 202604; ours is 28
# (first API level), so without it every ashmem_create_region() fails
# (docs/mainline/ANDROID-USERSPACE.md, section 13). A system property:
# sys.use_memfd is system_restricted_prop, which vendor_init may not set
# once SELinux enforces.
PRODUCT_SYSTEM_PROPERTIES += \
    sys.use_memfd=true

# cgroups: with first API level 28, libprocessgroup also loads
# /system/etc/task_profiles/cgroups_28.json, which mounts the schedtune
# cgroup as required. schedtune only exists in Android's 4.x kernels, so
# init's SetupCgroups failed and no service could start (M1, #170). The
# vendor cgroups.json overrides that entry with "Optional": true, as
# cgroups_30.json has it.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/cgroups.json:$(TARGET_COPY_OUT_VENDOR)/etc/cgroups.json

# Touch firmware for both doha variants (FocalTech FT8719 on Tianma
# panels, Himax HX83112A on DS panels; the kernel's variant selector
# enables one driver). Both controllers are zero flash: the driver writes
# the blob into the controller's RAM at every panel power-up and keeps it
# in memory after the first load (docs/mainline/TOUCH.md). Without it
# touch never started in Android (#176: -2 at 2 s, 50 s and on wake).
# - ramdisk /lib/firmware: the drivers are built in and the panel comes
#   up at ~2 s, before first-stage init runs; that first load is the one
#   that normally succeeds (the kernel looks in /lib/firmware, as with
#   the test-init initramfs of boot 6).
# - /vendor/firmware, with firmware_class.path=/vendor/firmware
#   (BoardConfig.mk): for a load after first-stage init has freed the
#   ramdisk, e.g. if the panel comes up later than now.
# Copied from the 4.14 build's vendor tree, never committed.
DOHA_TOUCH_FW_SRC := vendor/motorola/amogus_doha/proprietary/vendor/firmware
DOHA_TOUCH_FW_DST := qcom/sm6125/motorola/doha
DOHA_TOUCH_FW := focaltech-ft8719-a0-0000-doha.bin ds_Himax_firmware.bin
PRODUCT_COPY_FILES += \
    $(foreach f,$(DOHA_TOUCH_FW),$(DOHA_TOUCH_FW_SRC)/$(f):$(TARGET_COPY_OUT_RAMDISK)/lib/firmware/$(DOHA_TOUCH_FW_DST)/$(f)) \
    $(foreach f,$(DOHA_TOUCH_FW),$(DOHA_TOUCH_FW_SRC)/$(f):$(TARGET_COPY_OUT_VENDOR)/firmware/$(DOHA_TOUCH_FW_DST)/$(f))

# AW8695 haptic driver (#234): request_firmware("aw8695_haptic_doha.bin")
# directly under /vendor/firmware (the DT's firmware-name has no
# directory). Motorola's RAM waveform image, copied from the 4.14
# build's vendor tree, never committed.
PRODUCT_COPY_FILES += \
    $(DOHA_TOUCH_FW_SRC)/aw8695_haptic_doha.bin:$(TARGET_COPY_OUT_VENDOR)/firmware/aw8695_haptic_doha.bin

# init and ueventd
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/init.doha.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/hw/init.doha.rc \
    $(LOCAL_PATH)/rootdir/doha_rtc.sh:$(TARGET_COPY_OUT_VENDOR)/bin/doha_rtc.sh \
    $(LOCAL_PATH)/rootdir/doha_usb_bind.sh:$(TARGET_COPY_OUT_VENDOR)/bin/doha_usb_bind.sh \
    $(LOCAL_PATH)/rootdir/ueventd.doha.rc:$(TARGET_COPY_OUT_VENDOR)/etc/ueventd.rc

# Graphics (M5, #180): Mesa freedreno for EGL/GLES on the Adreno 610,
# prebuilt by mainline/android/mesa/build-mesa.sh (meson + NDK; Soong has
# no freedreno recipes) into $(LOCAL_PATH)-mesa by build.sh sync. Until
# M4 this was ANGLE on SwiftShader Vulkan, as Cuttlefish does: correct
# but very slow. angle_default.mk is no longer inherited: its
# persist.graphics.egl=angle would make libEGL pick ANGLE over
# ro.hardware.egl.
PRODUCT_PACKAGES += \
    libEGL_mesa \
    libGLESv1_CM_mesa \
    libGLESv2_mesa \
    vulkan.freedreno
# ro.opengles.version: GLES 3.2 (0x30002), what freedreno reports on A610;
# without it ActivityManager tells apps reqGlEsVersion 0 and apps that
# require GLES 2/3 refuse to run. No android.hardware.vulkan.* feature is
# declared on purpose: turnip only exposes Vulkan 1.0 on A610, so apps
# that check the feature stay on GLES.
PRODUCT_VENDOR_PROPERTIES += \
    ro.hardware.egl=mesa \
    ro.hardware.vulkan=freedreno \
    ro.opengles.version=196610
# SurfaceFlinger's RenderEngine on GLES (HWUI too: TARGET_USES_VULKAN
# in BoardConfig.mk sets ro.hwui.use_vulkan). Turnip (Vulkan) is
# installed for apps, but A610 is "a6xx gen1" with an old Vulkan level
# (ANDROID-USERSPACE.md section 4), so the system UI doesn't depend on
# it: without the property RenderEngine would take Vulkan when the
# vulkan_renderengine flag is on and the driver can do it.
PRODUCT_VENDOR_PROPERTIES += \
    debug.renderengine.backend=skiaglthreaded
# Mesa's Android EGL gets each buffer's layout (fds, strides, offsets,
# modifier) from minigbm through its gralloc0 "perform" call (Mesa's
# cros_api u_gralloc); hw_get_module("gralloc") finds
# hw/gralloc.<ro.hardware.gralloc>.so. It must be gralloc.minigbm, not
# gralloc.minigbm_msm: perform only knows buffers that its own minigbm
# driver instance has imported, and the buffers are imported by
# mapper.minigbm, which links libminigbm_gralloc.so (msm backend through
# the soong config); gralloc.minigbm links the same library, so both
# share one driver instance in the process. With gralloc.minigbm_msm
# (libminigbm_gralloc_msm.so, a second instance) every lookup failed
# ("resource_info() called on unregistered handle", run m5-180a-run1).
# Without a gralloc module Mesa falls back to guessing the layout from
# the handle (single-plane RGB only, no modifier).
PRODUCT_PACKAGES += \
    gralloc.minigbm
PRODUCT_VENDOR_PROPERTIES += \
    ro.hardware.gralloc=minigbm

# GPU firmware: the A6xx SQE microcode (Motorola's a630_sqe.fw, which
# the A610 entry of a6xx_catalog.c asks for) and the A610 zap shader
# (qcom/sm6125/motorola/doha/a610_zap.mdt from the DT; Motorola-signed,
# it moves the GPU out of secure mode through TZ). msm loads both when
# the render node is first opened, long after first-stage init, so
# /vendor/firmware (firmware_class.path, BoardConfig.mk) is enough; until
# M5 the kernel kept asking for qcom/a630_sqe.fw and the GPU stayed off.
# build.sh sync stages them into $(LOCAL_PATH)-firmware with
# mainline/firmware/stage-firmware.sh (zap from the modem image).
# The zap path is the DT's firmware-name for the GPU.
DOHA_GPU_FW := $(LOCAL_PATH)-firmware/lib/firmware
DOHA_GPU_ZAP_DST := qcom/sm6125/motorola/doha
PRODUCT_COPY_FILES += \
    $(DOHA_GPU_FW)/qcom/a630_sqe.fw:$(TARGET_COPY_OUT_VENDOR)/firmware/qcom/a630_sqe.fw \
    $(foreach f,$(notdir $(wildcard $(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/a610_zap.*)),$(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/$(f):$(TARGET_COPY_OUT_VENDOR)/firmware/$(DOHA_GPU_ZAP_DST)/$(f))

# Bluetooth (M7a, #182): the WCN3950's Bluetooth core on uart9, driven by
# the kernel's hci_qca (docs/mainline/BLUETOOTH.md). AOSP's generic HAL
# hands the stack the controller through a raw HCI_CHANNEL_USER socket,
# as Linaro's db845c does; no Qualcomm HAL or vendor library. Until #182
# no IBluetoothHci was registered and com.android.bluetooth crash-looped
# in HciBackend::CreateHidl. doha_btaddr (btaddr/) gives hci0 the
# phone's own address from ro.boot.btmacaddr first: without an address
# hci0 is unconfigured and the HAL never sees it.
PRODUCT_PACKAGES += \
    android.hardware.bluetooth-service.default \
    doha_btaddr
# handheld_core_hardware.xml already declares android.hardware.bluetooth;
# Bluetooth LE needs its own feature (apps filter on it).
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.bluetooth_le.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.bluetooth_le.xml
# Bluetooth firmware: the WCN3950 patch and NVM files, qca/cmbtfw<rom>.tlv
# and qca/cmnv<rom>.bin, from the phone's bluetooth partition (Motorola's
# files; build.sh sync stages every cm* file with stage-firmware.sh, so a
# WCN3950 with another ROM revision finds its own). Both copies, as the
# touch firmware:
# - ramdisk /lib/firmware: hci_qca registers hci0 at 1.1 s and downloads
#   the firmware in its first setup, before first-stage init. If that
#   fails hci0 stays in setup and is never usable (M2-M5 logs: qca/cmbtfw12.tlv
#   missing).
# - /vendor/firmware: hci_qca downloads them again at every power-on
#   (configuring the address, each Bluetooth enable), after the ramdisk
#   is gone.
DOHA_BT_FW := $(LOCAL_PATH)-firmware/lib/firmware/qca
DOHA_BT_FW_FILES := $(notdir $(wildcard $(DOHA_BT_FW)/cm*))
PRODUCT_COPY_FILES += \
    $(foreach f,$(DOHA_BT_FW_FILES),$(DOHA_BT_FW)/$(f):$(TARGET_COPY_OUT_RAMDISK)/lib/firmware/qca/$(f)) \
    $(foreach f,$(DOHA_BT_FW_FILES),$(DOHA_BT_FW)/$(f):$(TARGET_COPY_OUT_VENDOR)/firmware/qca/$(f))
# IPA and Venus firmware (ipa_fws.mdt/.bNN, venus.mdt/.bNN; from the
# modem image, staged by build.sh sync with FW_MODEM=1; paths from the
# DT's firmware-name of the ipa and venus nodes). Kernel combo-1216 has
# both drivers built in, and they call request_firmware() at probe, long
# before /vendor is mounted: IPA once (ipa_firmware_load; no deferral on
# a missing file, the probe fails), Venus at probe and again at each
# later core power-up. Hence both copies, as for Bluetooth: the ramdisk
# /lib/firmware for the probe, /vendor/firmware (firmware_class.path) for
# the reloads after the ramdisk is gone. ~0.9 MB (venus.b02 is 853 KiB);
# no ramdisk copy is needed for the modem, ADSP or zap shader, which
# are loaded by user space or after /vendor is up.
DOHA_EARLY_FW_FILES := $(notdir $(wildcard \
    $(addprefix $(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/, \
        ipa_fws.mdt ipa_fws.b[0-9][0-9] venus.mdt venus.b[0-9][0-9])))
PRODUCT_COPY_FILES += \
    $(foreach f,$(DOHA_EARLY_FW_FILES),$(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/$(f):$(TARGET_COPY_OUT_RAMDISK)/lib/firmware/$(DOHA_GPU_ZAP_DST)/$(f)) \
    $(foreach f,$(DOHA_EARLY_FW_FILES),$(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/$(f):$(TARGET_COPY_OUT_VENDOR)/firmware/$(DOHA_GPU_ZAP_DST)/$(f))
# Bluetooth profiles (#199). The stack (com.android.btservices) starts a
# profile service only when its bluetooth.profile.*.enabled property is
# true (btservice/Config.java); until #199 only GATT and ASHA (hearing
# aids), both on by default, ran, so a speaker the owner paired bonded
# and then dropped at once: no classic profile was there to connect.
# The set is Cuttlefish's phone set minus what needs hardware or data we
# don't have yet (LE audio, MAP/PBAP, HID device); ASHA stays at its
# default. bluetooth_config_prop is a vendor config property, hence
# vendor/build.prop.
# - HID host: keyboards and mice, through /dev/uhid (CONFIG_UHID; core
#   ueventd.rc and platform.xml already give the stack the uhid group).
# - A2DP source, AVRCP target: music to headsets and speakers. Software
#   encoding in the stack; the PCM comes from the example audio HAL's
#   bluetooth module, whose process also serves
#   IBluetoothAudioProviderFactory (com.android.hardware.audio, M8a).
#   No ro.bluetooth.a2dp_offload.supported: there is no offload path,
#   and with it the stack would ask the HAL for an offload session.
# - HFP AG: the headset's call controls and volume (signalling over
#   RFCOMM). No call audio: the stack opens SCO on the controller's
#   PCM/slimbus port, which mainline doesn't drive. Not set on purpose:
#   bluetooth.hfp.software_datapath.enabled (SCO over HCI). The stack
#   reads it only when SCO is managed by audio (bta_ag_sco.cc:
#   bluetooth.sco.managed_by_audio plus the audio policy's BT SCO
#   devices, which we don't have), but btm_sco_hfp_hal.cc reads it
#   always and then offers super-wideband, which the PCM route can't
#   carry. See docs/mainline/BLUETOOTH.md, "Profiles (#199)".
# - OPP, PAN (user and NAP), BAS (LE battery levels): no audio, no extra
#   hardware.
# Class of device as Cuttlefish: smartphone, with the telephony, object
# transfer, capturing and networking service bits.
PRODUCT_VENDOR_PROPERTIES += \
    bluetooth.device.class_of_device=90,2,12 \
    bluetooth.profile.hid.host.enabled=true \
    bluetooth.profile.a2dp.source.enabled=true \
    bluetooth.profile.avrcp.target.enabled=true \
    bluetooth.profile.hfp.ag.enabled=true \
    bluetooth.profile.opp.enabled=true \
    bluetooth.profile.pan.panu.enabled=true \
    bluetooth.profile.pan.nap.enabled=true \
    bluetooth.profile.bas.client.enabled=true

# Modem (M7b, #184): the MPSS remoteproc with its helpers from linux-msm,
# as the test init of #150 runs it (docs/mainline/MODEM.md, "Android").
# Wi-Fi depends on it: the WLAN firmware runs on the modem, and ath10k_snoc
# registers wlan0 once its QMI service (WLFW) appears. build.sh sync puts
# modem/Android.bp and the pinned sources into $(LOCAL_PATH)-modem.
# - rmtfs (doha-modem.rc): read-only (-r) on each phone's own EFS
#   partitions, after doha-partition-ro has made them read-only in the
#   kernel; starts and stops the modem (-s).
# - tqftpserv: the modem's files from /vendor/firmware, scratch files in
#   /data/vendor/tmp/tqftpserv.
# - qrtr-lookup: lists QRTR services, for tests.
# The QRTR name server and the PD mapper are in the kernel.
PRODUCT_SOONG_NAMESPACES += $(LOCAL_PATH)-modem
PRODUCT_PACKAGES += \
    rmtfs \
    tqftpserv \
    qrtr-lookup \
    doha-partition-ro \
    doha-rmtfs-prep \
    doha-modem-rfs
# Modem firmware, from the modem partition (staged by build.sh sync, like
# the zap shader): modem.mdt and its .bNN segments where the DT's
# firmware-name points, and next to them what tqftpserv serves (it looks
# in modem.mdt's directory): the carrier configurations (mcfg_*.mbn,
# mbn_*) and Motorola's WLAN firmware wlanmdsp.mbn, which must match the
# modem firmware. The remoteproc loads modem.mdt after first-stage init,
# so no ramdisk copy. No EFS: rmtfs reads the phone's partitions.
DOHA_MODEM_FW_FILES := $(notdir $(wildcard \
    $(addprefix $(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/, \
        modem.* mcfg_*.mbn mbn_*.txt mbn_*.dig modemr.jsn modemuw.jsn wlanmdsp.mbn)))
PRODUCT_COPY_FILES += \
    $(foreach f,$(DOHA_MODEM_FW_FILES),$(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/$(f):$(TARGET_COPY_OUT_VENDOR)/firmware/$(DOHA_GPU_ZAP_DST)/$(f))
# ath10k's files for the WCN3950 (docs/mainline/WIFI.md): firmware-5.bin
# from linux-firmware (interface versions and feature flags only) and
# board-2.bin, Motorola's doha board data under the name ath10k asks for.
# ath10k asks once WLFW is up, long after first-stage init.
DOHA_ATH10K_FW := $(DOHA_GPU_FW)/ath10k/WCN3990/hw1.0
PRODUCT_COPY_FILES += \
    $(foreach f,firmware-5.bin board-2.bin,$(DOHA_ATH10K_FW)/$(f):$(TARGET_COPY_OUT_VENDOR)/firmware/ath10k/WCN3990/hw1.0/$(f))

# Sensors (#225, S3): hexagonrpcd, the FastRPC listener the ADSP's sensors
# PD (SSC) needs, with ssc-list and ssc-stream for debugging; build.sh sync
# puts sensors/Android.bp and the pinned hexagonrpc sources into
# $(LOCAL_PATH)-sensors. doha-sensors.rc builds the file tree it serves
# at boot from Motorola's sns_reg_config (below) and the phone's own
# persist registry (read only, never in the image) and starts it once the
# ADSP runs (docs/mainline/SENSORS.md, "Android"). Not built or run yet.
PRODUCT_SOONG_NAMESPACES += $(LOCAL_PATH)-sensors
PRODUCT_PACKAGES += \
    hexagonrpcd \
    ssc-list \
    ssc-stream \
    doha-sensors-prep \
    doha-sensors-run
# Sensors HAL (#225, S4): our AIDL ISensors over the SSC (accel, gyro,
# mag, light, proximity; calibrated gyro/mag from gyro_cal/mag_cal).
PRODUCT_PACKAGES += android.hardware.sensors-service.doha
PRODUCT_COPY_FILES += \
    $(foreach f,accelerometer gyroscope compass light proximity,frameworks/native/data/etc/android.hardware.sensor.$(f).xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.$(f).xml)
DOHA_SNS_REG := vendor/motorola/amogus/proprietary/vendor/etc/sensors/sns_reg_config
PRODUCT_COPY_FILES += \
    $(DOHA_SNS_REG):$(TARGET_COPY_OUT_VENDOR)/etc/hexagonrpcd/sensors/sns_reg.conf

# Wi-Fi in Android (M7c, #186): AOSP's AIDL Wi-Fi HAL, wpa_supplicant and
# hostapd, all on nl80211 (docs/mainline/WIFI.md, "Android"). The HAL's
# vendor part (legacy HAL) is the emulator's small nl80211 one
# (BOARD_WLAN_DEVICE := emulator in BoardConfig.mk, as Cuttlefish), since
# ath10k is a plain mac80211 driver; Qualcomm's qcwcn legacy HAL speaks
# qcacld's vendor commands. wificond (system) does the scans.
PRODUCT_PACKAGES += \
    android.hardware.wifi-service \
    wpa_supplicant \
    hostapd \
    iw_vendor \
    doha-wifi-hal
# iw_vendor installs /vendor/bin/iw (external/iw/Android.bp, stem iw) for
# doha-wifi-hal's wlan1 (#255); a vendor service shouldn't exec /system/bin/iw.
# The HAL is started through doha-wifi-hal, which waits for wlan0 first
# (goldfish's legacy HAL only sees the interfaces present when Wi-Fi
# starts, and wlan0 comes with the modem). doha-wifi.rc overrides the
# HAL's own service definition; it must sort after
# android.hardware.wifi-service.rc in /vendor/etc/init.
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/wifi/doha-wifi.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/doha-wifi.rc
# Station only for now: no wifi.direct (P2P untested on ath10k here) and
# no wifi.passpoint (needs a Passpoint network to test).
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.wifi.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.wifi.xml
# wpa_supplicant copies the vendor template to /data/vendor/wifi/wpa/ on
# first start and reads the overlay on top of it.
PRODUCT_COPY_FILES += \
    external/wpa_supplicant_8/wpa_supplicant/wpa_supplicant_template.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/wpa_supplicant.conf \
    $(LOCAL_PATH)/rootdir/wifi/wpa_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/wpa_supplicant_overlay.conf
# cfg80211's regulatory database (upstream wireless-regdb, staged by
# build.sh sync with fetch-regdb.sh; open data). cfg80211 asks for it
# once, at ~1 s (late_initcall), and keeps the world domain for good if
# it isn't there, so it goes into the ramdisk's /lib/firmware; the
# /vendor/firmware copy serves a later reload (iw reg reload).
DOHA_REGDB := regulatory.db regulatory.db.p7s
PRODUCT_COPY_FILES += \
    $(foreach f,$(DOHA_REGDB),$(DOHA_GPU_FW)/$(f):$(TARGET_COPY_OUT_RAMDISK)/lib/firmware/$(f)) \
    $(foreach f,$(DOHA_REGDB),$(DOHA_GPU_FW)/$(f):$(TARGET_COPY_OUT_VENDOR)/firmware/$(f))

# Composer and gralloc on the msm DRM driver: drm_hwcomposer (HWC3 AIDL)
# and minigbm with its msm backend. Nothing uses them until the display
# milestone (M3), but they build now.
PRODUCT_PACKAGES += \
    com.android.hardware.graphics.composer.drm_hwcomposer \
    android.hardware.graphics.allocator-service.minigbm \
    mapper.minigbm
$(call soong_config_set,minigbm,platform,msm)
# Linear buffers only: minigbm's msm backend picks UBWC-compressed
# layouts for GPU render/texture use, and those can't be mapped by the CPU
# (msm_bo_map refuses any modifier). Rendering was SwiftShader, which needs
# a CPU mapping of every buffer: on M1 SurfaceFlinger's RenderEngine
# aborted on "Mapping failed" / "Failed to create a valid texture" and
# zygote restarted with it (M2, #172). Kept with Mesa (M5): UBWC needs
# the DPU and the GPU to agree on the layout, untested on SM6125.
PRODUCT_VENDOR_PROPERTIES += \
    vendor.minigbm.debug=nocompression
# No vendor.hwc.drm.device: with msm.separate_gpu_kms=1 the GPU and the
# display are separate DRM devices and probe order decides which is
# card0, so let drm_hwcomposer pick the card that has KMS resources.

# Generic AOSP HALs. The software Gatekeeper is only installable as its
# APEX (the bare binary is installable: false).
PRODUCT_PACKAGES += \
    com.android.hardware.gatekeeper.nonsecure \
    android.hardware.health-service.example \
    android.hardware.power-service.example \
    android.hardware.security.keymint-service.nonsecure \
    android.hardware.usb-service.example \
    android.hardware.usb.gadget-service.example

# KeyMint's boot patch level (#230), as Cuttlefish sets it: kernel and
# ramdisk are built with the platform, so they share its level.
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.boot_security_patch=$(PLATFORM_SECURITY_PATCH)

# USB accessory feature (#254): SystemServer starts UsbService (the
# "usb" service MtpServer/UsbDeviceManager need for the MTP/PTP modes)
# only if the package manager has FEATURE_USB_HOST or
# FEATURE_USB_ACCESSORY. p1215a had neither: "Can't find service: usb".
# Accessory (device side) is what MTP needs. FEATURE_USB_HOST is not
# claimed: dwc3 has a role switch (#153) but host mode with a OTG cable
# is untested; add android.hardware.usb.host.xml once it is.
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.usb.accessory.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.usb.accessory.xml

# Audio (M8a, #189): AOSP's example AIDL HAL (primary, r_submix, usb,
# bluetooth modules) and its effects, as Cuttlefish ships them. Since
# #189 its primary module plays and records on the real card ("Motorola-doha",
# #155) through tinyalsa: playback on card 0 device 1 (MultiMedia2),
# capture on device 0 (MultiMedia1); docs/mainline/AUDIO.md, "Android".
# M2 ran it with stub streams.
# Without any audio HAL audioserver segfaults in AudioFlinger::onFirstRef()
# and restarts in a loop (M1 log); with a HAL but no modules, AudioService
# blocks system_server's main thread until the watchdog kills it (M2
# run m2-172a). audio_effects.mk adds
# /vendor/etc/audio_effects_config.xml for the effect HAL.
PRODUCT_PACKAGES += \
    com.android.hardware.audio
$(call inherit-product, hardware/interfaces/audio/aidl/default/audio_effects.mk)
# The HAL builds its modules from the policy XML (M2 run m2-172a: no XML,
# no IModule, audioserver and then system_server stuck). Copied, not
# installed as frameworks/av's prebuilt_etc modules: those sit in a Soong
# namespace, and ALLOW_MISSING_DEPENDENCIES silently dropped them (run
# m2-172b). The primary module is our own (rootdir/audio): 48 kHz 16-bit
# stereo only, Speaker and Built-In Mic, which is all the card does.
AUDIO_POLICY_DIR := frameworks/av/services/audiopolicy/config
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/audio/audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_configuration.xml \
    $(LOCAL_PATH)/rootdir/audio/primary_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/primary_audio_policy_configuration.xml \
    $(AUDIO_POLICY_DIR)/r_submix_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/r_submix_audio_policy_configuration.xml \
    $(AUDIO_POLICY_DIR)/bluetooth_audio_policy_configuration_7_0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/bluetooth_audio_policy_configuration_7_0.xml \
    $(AUDIO_POLICY_DIR)/audio_policy_volumes.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_volumes.xml \
    $(AUDIO_POLICY_DIR)/default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml
# ALSA period for the HAL's PCMs: q6asm only takes periods of a multiple
# of 480 frames (2-8 of them; capture at most 4096 bytes each, i.e. 1024
# frames of 16-bit stereo). The HAL derives the period from its stream
# buffer (4096 frames, a power of two), which no
# period_count/period_size_multiplier pair turns into one q6asm accepts,
# so patches/system/media adds a fixed period size: 4 x 960 frames
# (80 ms) for playback and capture.
PRODUCT_VENDOR_PROPERTIES += \
    ro.hardware.audio.tinyalsa.period_size=960 \
    ro.hardware.audio.tinyalsa.period_count=4
# Codec2 (#203): media.swcodec registers only the AIDL software store
# (the HIDL one is deprecated and not registered), but Codec2Client
# picks the HIDL HAL unless ro.vendor.api_level >= 202404 or this
# property says aidl (HalSelection.cpp). doha's vendor API level is 28
# (it launched on Pie), so without it the codec list held only the
# in-process AAC decoder and an MP3 played silently. Cuttlefish and
# goldfish set the same.
PRODUCT_VENDOR_PROPERTIES += \
    media.c2.hal.selection=aidl
# An encoder's input surface (screenrecord, screen casting, camera video)
# comes from the OMX HAL by default, which doesn't exist here: CCodec then
# uses a null surface and the app crashes. -1 selects CCodec's own one
# (#238); Cuttlefish and goldfish set the same.
PRODUCT_VENDOR_PROPERTIES += \
    debug.stagefright.c2inputsurface=-1
# Hardware video decode (#238): AOSP's external/v4l2_codec2 (Codec2 on
# V4L2 stateful devices) on top of the mainline Venus driver (#223,
# /dev/video1 = decoder), with patches/external/v4l2_codec2 for Venus.
# DOHA_HW_VIDEO_DECODE := false leaves c2.v4l2.avc.decoder out, and apps
# then use the software decoder: a broken hardware decoder takes all H.264
# playback down, apps don't fall back by themselves. The module has its own
# Soong namespace. H.264 decode and encode; add the other
# ro.vendor.v4l2_codec2.*.supported.* properties (hevc, vp8, vp9) and
# their XML entries one at a time after each passes.
# The software c2.android.* codecs stay registered as the fallback (#203).
# Hardware H.264 encode (c2.v4l2.avc.encoder, Venus /dev/video0) for camera
# recording: the software encoder manages only ~26 fps at 1080p (#239).
# Same service, sepolicy and seccomp file as the decoder; the HAL needs
# patches/external/v4l2_codec2/0003 (buffer sizes, cache sync).
# DOHA_HW_VIDEO_ENCODE := false leaves it out, and recording falls back to
# c2.android.avc.encoder: like decode, a broken hardware encoder isn't
# skipped by apps (an encoder that fails to configure takes recording down).
# Components are only offered if the XML lists them AND the property is
# true (V4L2ComponentStore.cpp:51). libv4l2_codec2_vendor_allocator is
# optional (dlopen in VendorAllocatorLoader.cpp:17, only logs if absent)
# and not in the tree, so it isn't added (the README still names it).
DOHA_HW_VIDEO_DECODE := true
DOHA_HW_VIDEO_ENCODE := true
PRODUCT_SOONG_NAMESPACES += external/v4l2_codec2
PRODUCT_PACKAGES += \
    android.hardware.media.c2-service-v4l2 \
    libc2plugin_store
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/media/media_codecs_c2.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_codecs_c2.xml \
    $(LOCAL_PATH)/rootdir/media/android.hardware.media.c2-extended-seccomp_policy:$(TARGET_COPY_OUT_VENDOR)/etc/seccomp_policy/android.hardware.media.c2-extended-seccomp_policy
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.v4l2_codec2.decoder.supported.h264=$(DOHA_HW_VIDEO_DECODE) \
    ro.vendor.v4l2_codec2.decode_concurrent_instances=2 \
    ro.vendor.v4l2_codec2.encoder.supported.h264=$(DOHA_HW_VIDEO_ENCODE) \
    ro.vendor.v4l2_codec2.encode_concurrent_instances=1
# Call volume (#224): start at the highest of the 5 steps, the level found good
# in a real call. Android's default, step 3, is 8 dB softer. The HAL maps the
# steps to the amplifier's gain (patches/hardware/interfaces/0006).
PRODUCT_PRODUCT_PROPERTIES += \
    ro.config.vc_call_vol_default=5
# The HAL does no routing: doha-audio-init (rootdir/audio) starts the
# ADSP and sets the speaker and capture mixer once at boot, with tinymix
# and a capped speaker gain (the amp's protection firmware is untried).
# Only call audio is routed by the HAL itself, while the audio mode is
# IN_CALL (#268, patches/hardware/interfaces/0002), and it selects the
# earpiece or the speaker in a call (#224, 0003).
# tinymix.vendor is the script's: SELinux allows no /system tools there
# (#231). tinymix, tinyplay and tinycap are for tests on the raw card.
PRODUCT_PACKAGES += \
    doha-audio-init \
    tinymix.vendor \
    tinymix \
    tinyplay \
    tinycap
PRODUCT_COPY_FILES += \
    $(LOCAL_PATH)/rootdir/audio/doha-audio.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/doha-audio.rc
# Tone and recording through the framework (AAudio), for unattended
# tests (mainline/android/audio-check.sh); test builds only.
PRODUCT_PACKAGES_DEBUG += \
    doha_audiotest
# ADSP firmware (adsp.mdt and its .bNN segments, from the modem image like
# the zap shader; staged by build.sh sync). The ADSP runs the audio
# services (APR); doha-audio-init boots it once /vendor is mounted, so no
# ramdisk copy. The CDSP's image is staged too but not installed: nothing
# uses the CDSP yet.
DOHA_ADSP_FW_FILES := $(notdir $(wildcard \
    $(addprefix $(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/, adsp.mdt adsp.b[0-9][0-9])))
PRODUCT_COPY_FILES += \
    $(foreach f,$(DOHA_ADSP_FW_FILES),$(DOHA_GPU_FW)/$(DOHA_GPU_ZAP_DST)/$(f):$(TARGET_COPY_OUT_VENDOR)/firmware/$(DOHA_GPU_ZAP_DST)/$(f))

# Dalvik heap for a 4 GB phone. Without it ART's default 16 MB growth
# limit applies and system_server and SystemUI died of OutOfMemoryError a
# minute after boot_completed (M2, #172). The 4.14 build gets the same
# values from the Motorola common tree.
$(call inherit-product, frameworks/native/build/phone-xhdpi-4096-dalvik-heap.mk)

# Screen: 1080x2280 (both doha panels), density as in the 4.14 build
# (amogus_doha/props/build_doha.prop)
PRODUCT_AAPT_CONFIG := normal
PRODUCT_AAPT_PREF_CONFIG := xhdpi
PRODUCT_VENDOR_PROPERTIES += \
    ro.sf.lcd_density=380

# Stay awake for 2 s after each resume (#256). system_suspend's default is
# 100 ms, and AlarmManager drops its wake lock before a service that gets
# an alarm (DeskClock) has taken its own: the phone slept again without
# ringing.
PRODUCT_VENDOR_PROPERTIES += \
    suspend.post_resume_min_stay_awake_time_millis=2000

# Radio (#222): clean-room radio AIDL HAL (qcom-open-daemons
# daemons/radio-hal, pinned in userspace/pins.txt, put into
# vendor/open/qcom-daemons by build.sh sync) over QMI on QRTR. It brings
# its own init service and VINTF fragment. AOSP's rild is not installed (there is
# no vendor RIL for it to load): patches/build/make removes it from
# telephony_vendor.mk, as an inherited makefile's entry can't be filtered here.
PRODUCT_PACKAGES += radio-hal-open
# Mobile data (#229) is off until someone turns on the switch in Settings,
# also right after a wipe: data costs money on some SIMs. vendor/lineage and
# AOSP have both of Android's defaults off already (the switch, and data
# before setup is finished); repeated here so that a change there fails the
# build instead of turning data on. The radio service makes no data call
# while the switch is off, or after a SIM swap until it is toggled again;
# persist.vendor.radio.open.data=1 lets it look at the switch at all, and
# "setprop persist.vendor.radio.open.data 0" keeps data off for good.
PRODUCT_PRODUCT_PROPERTIES += \
    ro.com.android.mobiledata=false \
    ro.com.android.prov_mobiledata=false
PRODUCT_VENDOR_PROPERTIES += \
    persist.vendor.radio.open.data=1
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.telephony.radio.access.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.telephony.radio.access.xml \
    frameworks/native/data/etc/android.hardware.telephony.subscription.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.telephony.subscription.xml \
    frameworks/native/data/etc/android.hardware.telephony.gsm.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.telephony.gsm.xml \
    frameworks/native/data/etc/android.hardware.telephony.data.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.telephony.data.xml \
    frameworks/native/data/etc/android.hardware.telephony.messaging.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.telephony.messaging.xml \
    frameworks/native/data/etc/android.hardware.telephony.calling.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.telephony.calling.xml

# Navigation bar: doha has no hardware keys (#245). Static overlay of
# frameworks/base's config.xml.
DEVICE_PACKAGE_OVERLAYS += $(LOCAL_PATH)/overlay

# GNSS (#227): clean-room GNSS AIDL HAL (daemons/gnss-hal, same pinned
# qcom-open-daemons as the radio HAL) over QMI LOC on QRTR; standalone
# fixes only, no SUPL/XTRA, so GNSS never uses mobile data. It brings its
# init service and VINTF fragment (android.hardware.gnss IGnss/default). No
# stock GNSS HAL is in this product (common-treble.mk's gnss@x.y is not
# inherited), so there is nothing to remove.
PRODUCT_PACKAGES += gnss-hal-open
PRODUCT_COPY_FILES += \
    frameworks/native/data/etc/android.hardware.location.gps.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.location.gps.xml

# Vibrator (#234): clean-room IVibrator V4 HAL (daemons/vibrator-hal, same
# pinned qcom-open-daemons) over the AW8695 driver's force-feedback input
# device. It brings its init service and VINTF fragment. AOSP's example
# vibrator service is not in this product, so nothing to remove.
PRODUCT_PACKAGES += vibrator-hal-open

# Front camera (#239, docs/mainline/CAMERA.md section 6): libcamera with its
# software ISP on the CPU, behind the AIDL camera provider. build.sh sync puts
# the pinned source with android/camera/patches into $(LOCAL_PATH)-camera.
# doha-camera loads the drivers after boot, unless
# persist.vendor.doha.camera is 0, and then init starts the provider.
# setprop persist.vendor.doha.camera.gpu_isp 1 (as root, then restart the
# provider) moves the software ISP to the GPU (#317, docs/mainline/GPU-ISP.md);
# unset or 0 keeps it on the CPU.
PRODUCT_PACKAGES += \
    android.hardware.camera.provider-V1-libcamera-service \
    camera.libcamera \
    ipa_softisp \
    libcamera-s5k2x5.yaml \
    doha-camera
PRODUCT_VENDOR_PROPERTIES += \
    ro.hardware.camera=libcamera \
    persist.vendor.doha.camera=0
# Public copy: off, the S5K2X5 driver needs patch 0158, which is not in this
# repository. Set it to 1 if you add the driver yourself.
# The drivers of this very kernel build, with its build ID (checked by
# doha-camera). Not in a modules.load: nothing else may load them.
DOHA_CAMERA_MODULES := $(notdir $(wildcard $(LOCAL_PATH)-kernel/camera-modules/*))
PRODUCT_COPY_FILES += \
    $(foreach f,$(DOHA_CAMERA_MODULES),$(LOCAL_PATH)-kernel/camera-modules/$(f):$(TARGET_COPY_OUT_VENDOR)/lib/modules/doha-camera/$(f)) \
    $(LOCAL_PATH)/rootdir/camera/doha-camera.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/doha-camera.rc \
    $(LOCAL_PATH)/rootdir/camera/configuration.yaml:$(TARGET_COPY_OUT_VENDOR)/etc/libcamera/configuration.yaml \
    $(LOCAL_PATH)/rootdir/camera/media_profiles_V1_0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_profiles_V1_0.xml \
    $(LOCAL_PATH)/rootdir/camera/doha-camera-features.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/doha-camera-features.xml
