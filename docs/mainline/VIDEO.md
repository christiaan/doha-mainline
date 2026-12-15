# doha on mainline Linux: Venus video decode and encode

Ticket #223, part of #87 (`SM6125-STATUS.md`). Research: section 7 of
`CAMERA.md` (#221). Result: hardware H.264 decode and encode work through
the mainline `venus` driver (`/dev/video0` encoder, `/dev/video1` decoder).

## Kernel patches (mainline/patches)
| Patch | What |
|---|---|
| 0067 | binding and header for `qcom,sm6125-videocc` |
| 0068 | `videocc-sm6125.c`: videocc driver (PLL, venus RCG, clocks, venus and vcodec0 GDSCs) |
| 0069 | `qcom,sm6125-venus` added to `qcom,sc7180-venus.yaml` with the `qcom,sc7180-venus` fallback |
| 0070 | `sm6125.dtsi`: `videocc` and `venus` nodes |
| 0071 | doha DT: enable Venus, `firmware-name` |

Config: `CONFIG_SM_VIDEOCC_6125=y` plus the media and Venus options in
`mainline/config-doha.fragment`.

## Why the sc7180 fallback and not qcm2290
SM6115 uses `qcm2290-venus` (AR50_LITE, firmware 6.0.55 or newer,
`venus-6.0`). SM6125's Venus is AR50 (downstream `VPU_VERSION_4`, like
sdm845 and sm6150) and the stock firmware is VIDEO.VE.5.4, the same
family as sc7180's `venus-5.4`. QCS615 already uses the sc7180 fallback
with the same clocks and power domains. The qcm2290 entry would have the
wrong VPU and its `min_fw` would reject the 5.4 firmware.

## DT values and their sources
Downstream `trinket.dtsi` and `trinket-vidc.dtsi`, with mainline's
`videocc-qcs615.c` as the driver template:
- Venus at 0x5a00000, IRQ SPI 225. Window 1 MiB (downstream says 2 MiB,
  which would overlap the videocc at 0x5b00000).
- videocc at 0x5b00000: PLL 600 MHz (L 0x1f, alpha 0x40) and the venus RCG
  table are the same in downstream `videocc-trinket.c` and `videocc-qcs615.c`.
  Trinket differences: TEST_CTL_U bit 0 cleared, the APB clock, XO critical.
  GDSC wait values and resets come from QCS615.
- IOMMU: `venus_ns` stream IDs 0x840/0x20 on `apps_smmu` (secure context
  banks left to TZ).
- Interconnect: `video-mem` qxm_venus0 (mmnrt) to EBI, `cpu-cfg` to
  qhs_venus_cfg.
- OPPs from the downstream clock plan: 133/240/300/380/410 MHz at
  low_svs, svs, svs_plus, nom, nom_plus.
- `venus_mem` (0x52e00000, 5 MiB) was already reserved.

## Firmware
`venus.mdt` and `venus.b00`-`venus.b04` from the stock modem partition
(`/image`), version VIDEO.VE.5.4-00032. Loaded by the AP through PAS 9
into `venus_mem`, `firmware-name = "qcom/sm6125/motorola/doha/venus.mdt"`.
`mainline/firmware/stage-firmware.sh` stages them with the modem firmware
(`FW_MODEM=1`). Never committed.

## Test results (hardware, 2026-12-13)
Logs: `~/doha/mainline/logs/v223a-run1`, `-run2`.
- Probe: firmware boots, `/dev/video0` (qcom-venus-encoder) and
  `/dev/video1` (qcom-venus-decoder) appear.
- Decode: 90 frames of 640x480 H.264 (Constrained Baseline) to NV12 in
  1.34 s, 90 x 460800 bytes of output.
- Encode: 30 frames NV12 to H.264 (`enc.h264`, 38032 bytes).

## Tools
`~/doha/mainline/tools/v4l2/` (README there): static aarch64 `v4l2-ctl`
1.32.0, `clip.h264` test clip, `build.sh`. On the phone:

    adb push v4l2-ctl clip.h264 /data/local/tmp/
    ./v4l2-ctl -d /dev/video1 --set-fmt-video-out=pixelformat=H264 \
      --stream-mmap --stream-out-mmap --stream-from=clip.h264 \
      --stream-to=out.nv12 --stream-count=90
    ./v4l2-ctl -d /dev/video0 --set-fmt-video-out=width=640,height=480,pixelformat=NV12 \
      --set-fmt-video=pixelformat=H264 --stream-mmap --stream-out-mmap \
      --stream-from=out.nv12 --stream-to=enc.h264 --stream-count=30

## Left
- Android's Codec2 HAL on top of the V4L2 devices (#238).
- `gcc_video_axi0_clk` has no consumer in the Venus node (the codec works
  without it; the downstream driver may use it for bus scaling).
- Only H.264 was run; HEVC and VP9 are untested.
