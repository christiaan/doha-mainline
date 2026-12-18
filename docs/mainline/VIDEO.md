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
- Android's Codec2 HAL on top of the V4L2 devices (#238, below): H.264 decode and encode.
- `gcc_video_axi0_clk` has no consumer in the Venus node (the codec works
  without it; the downstream driver may use it for bus scaling).
- Only H.264 was run; HEVC and VP9 are untested.

## Codec2 hardware decode (#238)
Base: `external/v4l2_codec2` from the Android tree, H.264 decode first.
The overlay change is in `mainline/android/device/.../device.mk` ("Hardware
video decode"), `rootdir/media/`, `ueventd.doha.rc` and
`sepolicy/vendor/file_contexts`. The Codec2 HAL needs dma-buf import on
both Venus queues (V4L2Decoder.cpp uses `V4L2_MEMORY_DMABUF` for input and
capture), which #223 never tried (v4l2-ctl used MMAP). Test that first:
`mainline/android/vdec-dmabuf/` (`build.sh`, then `run.sh gen` on the host
and `run.sh phone SERIAL`) decodes 640x480 and 1280x720 clips into
dma-heap buffers and compares the sha256 of the NV12 output with ffmpeg's.

On p1217a the tool passes for both sizes, with dma-buf on both queues
(7 capture buffers; Venus asks for at least 5). Two lessons from it: the
capture format may only be read on the source change (S_FMT with size 0x0
gives 96x96 buffers, p1216c), and any S_FMT resets the crop to the aligned
height (720 becomes 736).

### What broke on p1217a, fixed in p1217b (not yet tested on the phone)
- **screenrecord crashed** (null input surface in
  `CCodec::createInputSurface`): without an OMX HAL,
  `debug.stagefright.c2inputsurface` must be -1. device.mk sets it in the
  vendor build.prop; init may set `debug.*` from there
  (`set_prop(vendor_init, debug_prop)`). Setting it by hand on p1217a made
  screenrecord work.
- **No app could play H.264**: `c2.v4l2.avc.decoder` starts its capture
  queue before any input, and Venus answers `VIDIOC_G_FMT` there with
  EINVAL until the first SOURCE_CHANGE (`vdec_check_src_change()`), as the
  stateful decoder API allows. Fixed by
  `mainline/android/patches/external/v4l2_codec2/0001-*`; its header
  explains the drain, flush, polling and crop handling. Upstream has no
  fix (history up to 2026-06-17 checked).

Checked in code, not on hardware:
- Layout: the pool allocates the coded size (1280x736) as
  `YCBCR_420_888`, which minigbm's msm backend makes linear NV12 with
  stride 128-aligned and 32-line-aligned luma, the same as Venus
  (`get_framesize_raw_nv12`), 12 KiB larger than Venus needs. Apps get the
  1280x720 crop.
- Buffers: max(Venus' minimum + 4, the component's own count) = 25 for
  H.264, below the V4L2 limit of 32.
- Input buffers are 16 MiB each (`kInputBufferSizeFor1080p`); Venus caps
  its own size at 8 MiB and takes larger ones.

Open risks: a Venus session error (corrupt stream) isn't noticed, because
the poll thread ignores POLLERR; playback then hangs until the app closes
the codec. A drain while a mid-stream resolution change is pending is
untested.

### Switch back to software decode
Apps don't fall back when the hardware decoder fails, so a broken one
takes all H.264 playback down. To leave it out, set
`DOHA_HW_VIDEO_DECODE := false` in device.mk and rebuild: the component
store then doesn't offer `c2.v4l2.avc.decoder` (its XML entry alone
does nothing) and apps get `c2.android.avc.decoder`.

## Codec2 hardware encode (#238)
Owner's decision (2026-12-18): no 720p cap for camera video; the software
`c2.android.avc.encoder` manages only ~26 fps at 1080p (trace on #239), so
`c2.v4l2.avc.encoder` (Venus `/dev/video0`) is enabled next to the
decoder. Branch `video-enc-238`. Run on the phone on p1221u (below).

What it took:
- Nothing blocked it but the switch: the component store offers an
  encoder only if `ro.vendor.v4l2_codec2.encoder.supported.h264` is true
  and `media_codecs_c2.xml` lists it, and neither was set. device.mk now
  has `DOHA_HW_VIDEO_ENCODE := true` (property plus
  `encode_concurrent_instances=1`); the XML entry allows 96x96 to
  1920x1088, 30 fps (244800 blocks/s), up to 40 Mbit/s, VBR and CBR, one
  instance. The software encoders stay listed after it as the fallback.
- Same service binary, SELinux domain (`mediacodec`, allowed
  `video_device` already), seccomp file and ueventd rule (`/dev/video0`
  is `media:media` since the decoder work) as the decoder. Nothing new
  there; the extra ioctl and `lseek` are in the default policy.
- `patches/external/v4l2_codec2/0003-*` (read against `venc.c` and
  videobuf2; its header has the details):
  - Bitstream buffers: Venus' `G_FMT` reports 1.5 MiB for 1920x1088
    while its `REQBUFS` keeps the 2 MiB set by `S_FMT` as the plane
    length; the HAL took the G_FMT size, so every capture `QBUF` would
    fail. Now the size only grows.
  - Frames: Venus wants a plane length of at least its NV12 size rounded
    to 4 KiB, more than the HAL passed at e.g. 640x480. The plane length
    is now the dma-buf size (minigbm pads NV12).
  - Cache: the bitstream comes back in cached system-heap blocks, and
    videobuf2 never syncs dma-bufs on `DQBUF` (same cause as the decode
    smear, 0002). `DMA_BUF_SYNC_START|READ` after `DQBUF`,
    `END` before `QBUF`; frames get `END` (a no-op for minigbm's
    write-combined msm buffers).
  - `container-build.sh` fails a build whose HAL lacks 0003.

How the frames get there: the camera writes `IMPLEMENTATION_DEFINED`
buffers with camera and video-encoder usage, which minigbm makes linear
NV12 with Venus' own layout (stride 128-aligned, luma height 32-aligned,
`msm.c`), so they go to Venus as dma-bufs without a copy. RGB input
(`screenrecord`) goes through the HAL's `FormatConverter` (libyuv, CPU)
first.

Driver controls (mainline `venc_ctrls.c`) against what the HAL sets:
- Set and supported: bitrate, peak bitrate, bitrate mode (VBR/CBR),
  H.264 profile and level (up to 5.1), B-frames 0, max QP, header mode
  joined (Venus then puts SPS/PPS before every sync frame), frame-rate
  through `S_PARM`, `FORCE_KEY_FRAME`, `ENC_CMD_STOP`/`START`, crop
  through `S_SELECTION`.
- Not supported: `PREPEND_SPSPPS_TO_IDR` (the HAL then adds SPS/PPS to
  key frames itself, one extra copy per key frame) and
  `MB_RC_ENABLE`. The latter goes in one `S_EXT_CTRLS` call with
  `GOP_SIZE`, so that call fails and Venus keeps its own GOP of 30: a
  non-IDR I-frame every 30 frames, which Venus flags as a key frame. The
  HAL still forces an IDR every key-frame interval (1 s at 30 fps for
  camera apps, the same frames). Harmless for playback; CTS-style checks
  that sync frames are IDR could notice.
- `FORCE_KEY_FRAME` before streaming is ignored by Venus; the first frame
  is an IDR anyway.

Risks: a Venus session error isn't noticed (the poll thread ignores
POLLERR, as for decode), so recording would hang rather than fail.
Venus' `data_offset` on bitstream buffers is ignored by the HAL (assumed
0). Sizes whose width isn't a multiple of 16 are untested. Venus' 1080p30
budget is shared: recording while something decodes may drop frames.

Phone checks for the next image (silent; no audio track needed):
1. `adb shell dumpsys media.codec | grep -i -A3 'c2.v4l2.avc.encoder'`
   lists it; `getprop ro.vendor.v4l2_codec2.encoder.supported.h264` is
   `true`; logcat has no `SECCOMP` or `avc: denied` for the service.
2. `adb shell screenrecord --time-limit 10 /sdcard/rec.mp4`, then
   `logcat -d | grep -i -E 'V4L2Encoder|c2.v4l2.avc.encoder'` shows the
   hardware encoder in use and no `Failed to queue`; pull the file and
   `ffprobe` it (H.264, ~10 s, plays in a player).
3. Aperture, 1080p video, 30 s: `dumpsys media.codec` names
   `c2.v4l2.avc.encoder` while recording; `top -b -n 5 -d 2` shows the
   camera and codec processes well under the software encoder's load;
   `ffprobe -show_streams` on the file gives 1920x1080 and an average of
   ~30 fps (`nb_frames / duration`); the file plays without smear (check
   moving parts: the cache sync).
4. A 640x480 and a 1280x720 recording (or `screenrecord --size`) to cover
   the plane-length fix.
5. If it fails: `DOHA_HW_VIDEO_ENCODE := false` in device.mk and rebuild
   brings back the software encoder.

### Phone results (p1221s, p1221t, p1221u; 2026-12-18)
Silent, no SIM; logs in `~/doha/mainline/logs/p1221s/`, `p1221t/`, `p1221u/`.
- p1221s: the encoder was listed and Venus' queues set up, but screenrecord's
  RGBA frames failed in `FormatConverter::lock()` ("not allocated with a
  CPU usage"; encoder error 0xe, empty mp4). The interface asked for
  `VIDEO_ENCODER` usage only. Patch 0004 adds CPU read.
- p1221t: first try used `BufferUsage::CPU_READ_OFTEN`. In a C2 usage word
  that is `CPU_READ|CPU_WRITE`, and minigbm refused every RGBA allocation
  ("Unsupported combination", 0x14303), so the mp4 stayed empty with no
  error from the HAL. Lesson: C2 usage words use `C2MemoryUsage` bits.
- p1221u (0004 with `C2MemoryUsage::CPU_READ`), all checks pass:
  1. `c2.v4l2.avc.encoder` is in `dumpsys media.player` (the
     `media.codec` service doesn't exist here); the vendor properties are
     `true`; no SECCOMP, no `avc: denied` for the service, no venus
     errors in dmesg. The HAL process kept its pid through all runs.
  2. screenrecord 1280x720, 10 s (screen scrolling): `V4L2Device` queues
     set up, no "Failed to queue"; H.264 Baseline, 283 frames in 9.4 s
     (~30 fps), decodes cleanly with ffmpeg, frame looks right.
     Static screens give 0 frames (screenrecord only encodes changes).
     screenrecord's default 1080x2280 exceeds Venus' 1920 limit: use
     `--size`.
  3. Aperture video, 31.8 s: 1920x1080 H.264, 953 frames, 29.94 fps, one
     interval over 50 ms (66.7 ms), max 66.7 ms. `top` while recording:
     `android.hardware.media.c2-service-v4l2` 18 % (software encoder on
     p1221q: 272 %), camera provider 216 % (203 %), aperture 63 %,
     surfaceflinger 25 %, swcodec (AAC) 7 %. Frames at 3, 15 and 28 s
     decode clean, no smear (static scene).
  4. screenrecord 640x480: 242 frames in 9.4 s, 25.9 fps average (screen
     content), decodes. 720p: see 2. Aperture's video quality selector
     wasn't reachable by uiautomator, so only 1080p was run from Aperture.
     screenrecord 1080x1920 gave only 32 frames (static screen), decodes.
  5. No hang.
Not tested: moving camera scenes for smear, the front camera.

### Phone results, long, concurrent and start/stop (p1221u-long; 2026-12-18)
Same image as p1221u (slot B), silent, no SIM, fresh `/data`. Logs, scripts
and media in `~/doha/mainline/logs/p1221u-long/` (`tools/t1.sh` to `t3.sh`,
`tools/an.sh` for the mp4 analysis; videos stay local). The codec HAL
(pid 682) and the camera provider (pid 2421) kept their pids through all
three tests, no venus line in dmesg, no SECCOMP or `avc: denied`.
1. Aperture 1080p, 179 s (`media/long.mp4`, 267 MB, ~12 Mbit/s): H.264
   Baseline, 5243 frames, 29.3 fps average. Decodes completely in ffmpeg
   (5243 frames, no errors; the first run's "non monotonically increasing
   dts" lines came from ffmpeg's `null` muxer, not the decoder). Gaps over
   50 ms: 39, of which 36 are 67 ms (one frame missing each) and **three
   are 1.03 s** (at 79.8, 112.6 and 156.4 s). The encoder was fed without
   a pause then (logcat's input-buffer lines run every ~33 ms; 5247 frames
   in, 5243 in the file), so these look like jumps in the frame
   timestamps, not a stall of the encoder. Cause: CAMSS drops a whole frame drop period (CAMERA.md 6.1.4); the same
   ~1 s jump shows in one of ten 5 s recordings (test 3, rec 2), so it is
   not tied to length. `top` every 30 s was flat: camera provider
   206-215 %, Aperture 59-78 %, codec HAL 16-19 %, surfaceflinger 21-26 %.
   Temperatures start to end: cpu5 39.8 to 47.5 C, cpu6 38.5 to 46.9, cpu4
   41.7 to 45.6, gpu 35.6 to 39.8, battery 22.9 to 24.4; no throttling seen.
2. Concurrent: the 1080p test clip (looped 3x, 60 s, no audio) in Glimpse
   (`c2.v4l2.avc.decoder`, 1920x1088) while `screenrecord --size 1280x720`
   recorded 30 s (`c2.v4l2.avc.encoder`): both hardware, one instance each,
   no instance-limit error, no `reportError`. The file (`media/sr2.mp4`) has
   772 frames, 26.3 fps average (screenrecord's own pacing), longest gap
   under 100 ms, decodes without errors. The codec HAL used ~110 % CPU
   for both together, Glimpse 28 %. Smear check: luma SSIM of the
   recording against the source clip's frames, best match, 0.88 at four
   moments (the recording is also scaled and letterboxed); looking at a
   frame shows the sweeping line and the checkerboard intact. PSNR is
   useless here (19.8 dB): the display path shifts the colours (red
   255,58,0 instead of 255,0,0), and a `screencap` of the decoded
   playback has the same shift, so it comes with the decoder's output or
   SurfaceFlinger's colour handling, not the encoder (side finding; the
   clip has no colour tags, the encoder tags its output BT.709 limited).
3. Ten Aperture 1080p recordings of 5 s: all ten decode (0 errors), 107
   to 134 frames, 29.7 to 30 fps, no hang. Tap to first muxed frame was
   0.8 s in the six cycles whose logcat survived (the rest had rolled
   out of the buffer), and 2.0 s once (rec 10: 1.1 s from the start
   event to the first key frame, so that file is 3.6 s). Rec 2 has the
   1.03 s timestamp jump at 2.07 s; no other start has a gap over 67 ms.
   **`Can't dequeue next output buffer: Connection timed out`: zero
   occurrences** (the software encoder had it on every stop on p1221o,
   p1221p and p1221q). The preview produced ~90 frames per 3 s at 3 s and
   6 s after every stop.

### Colour shift of the 1080p test clip: the clip, not the decoder (2026-12-18)
Desk analysis of p1221u-long test 2 (the side finding above). Files and
new test clips: `~/doha/mainline/logs/color-238/`.
- The clip (`media/v1080x3.mp4`, ffmpeg `testsrc2`) has **no colour tags**
  (no VUI colour description), but its pixels were converted with
  **BT.601** limited: the red bar is Y 81, U 90, V 240.
- The decoder's output format in `t2-logcat.txt` (pid 4422,
  `c2.v4l2.avc.decoder`): `color-standard = 1` (BT.709), `color-range = 2`
  (limited), `color-transfer = 3` (SMPTE 170M), `android._dataspace = 260`
  (`HAL_DATASPACE_BT709`). That is the framework's default for an
  untagged stream of 720p or more; a tagged stream overrides it, because
  `DecodeComponent` parses the VUI from the SPS (`parseCodedColorAspects`)
  and merges it over the defaults, as the software decoder does.
- SurfaceFlinger's GPU composition then decodes with the BT.709 matrix,
  limited range, and converts the SMPTE 170M transfer to sRGB. Computed
  for the six bars of the source YUV, that gives exactly the
  `t2-screen.png` pixels (sum of errors 1 over 18 values): red 255,40,0,
  green 0,220,0, yellow 255,242,0, blue 0,30,255, magenta 255,55,255,
  cyan 0,233,255. BT.709 without the transfer step gives red 255,24,0;
  BT.601 limited (what the clip needs) gives 254,0,0. Range, plane swap or
  chroma siting don't fit. The 255,58,0 quoted above came from
  `screenrecord`'s re-encoded file, one more conversion.
- So no fix in v4l2_codec2: an untagged BT.601 clip at 1080p looks the same
  with the software decoder or on a stock phone. The 170M-to-sRGB step is
  stock SurfaceFlinger behaviour (`ro.surface_flinger.treat_170m_as_sRGB`
  turns it off; not worth changing).

Phone checks for the next session (desk step only, not run yet):
1. Play `color-238/v1080-709.mp4` and `v1080-601.mp4` (same `testsrc2`,
   converted and tagged BT.709 resp. SMPTE 170M, limited) in Glimpse with
   the hardware decoder; `screencap` the red and blue bars at
   x=340, y=1000 and x=1300, y=1000 (landscape, 2280x1080): expect about
   255,0,0 and 0,0,255 for both. The logcat output format should say
   `color-standard = 1` for the first and `4` (`COLOR_STANDARD_BT601_NTSC`,
   from the SMPTE 170M tags) for the second, i.e. not the default.
2. Play a camera recording (e.g. p1221u-long `media/long.mp4`, tagged
   BT.601 matrix, full range) and check its output format says full range
   (`color-range = 1`); colours should match the preview.
