# 64-bit only (docs/mainline/ANDROID-USERSPACE.md, "M0"). It has to come
# first: core_64_bit_only.mk sets TARGET_SUPPORTS_32_BIT_APPS, which the
# makefiles inherited after it read.
$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)
# No HIDL CAS HAL: base_vendor.mk adds android.hardware.cas@1.2-service for
# shipping API <= 33, but there is no hwservicemanager here, so it aborts
# ("Error while registering cas service") and restarts every few seconds
# (M2, #172). Has to be set before base_vendor.mk is read.
TARGET_REQUIRES_HIDL_CAS_HAL := false
$(call inherit-product, $(SRC_TARGET_DIR)/product/aosp_base_telephony.mk)

$(call inherit-product, device/motorola/amogus_doha_mainline/device.mk)

$(call inherit-product, vendor/lineage/config/common_full_phone.mk)

TARGET_BOOT_ANIMATION_RES := 1080

PRODUCT_NAME := lineage_amogus_doha_mainline
PRODUCT_DEVICE := amogus_doha_mainline
PRODUCT_BRAND := motorola
PRODUCT_MANUFACTURER := motorola
PRODUCT_MODEL := moto g(8) plus (mainline kernel)
