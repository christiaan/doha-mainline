> This file is the #221 camera and video research (written before the
> Venus work). Its Venus section (7) predates #223's hardware result; see
> `VIDEO.md` for what was built and tested. The camera part is being built
> since #239: section 3.5 has what exists and corrects section 3, section
> 3.6 is how to try it on the phone, section 3.7 has the first run (the
> front camera gives good RAW frames at 30 fps), and section 3.8 the fixes
> after a review.

# Mainline camera and video (M12): what it would take (#221)

Research, 2026-12-13. Read-only: nothing flashed, no repo touched. Labels:
**observed** (seen on the device or in our own captures), **source** (read
in a file), **guess** (inference). Effort scale as in ANDROID-USERSPACE.md
section 9: S <= 2 days, M ~ 1 week, L several weeks, XL months.

Trees read: downstream `~/android/doha-kernel` (4.14 lts), mainline
`~/android/doha-mainline-kernel` (7.4-rc5, 2026-12-13), LineageOS
`~/android/doha-24.0` (`out/target/product/amogus_doha/vendor/...`).

## 1. Summary

| Layer | State on mainline | Effort |
|---|---|---|
| CAMSS for SM6125 | No binding/node. But SM6125's camera IP generation is identical to SDM660/630, which mainline already supports (`qcom,sdm660-camss`). | M (resources + DT), L to first good frame |
| Sensor drivers (4) | None of the four exists upstream. Actuator: DW9767 is close to the upstream dw9768 driver (guess). | L per sensor (S5K2X5 first, groundwork exists) |
| Image processing | libcamera software ISP exists and works on Qualcomm (slow-ish). Android: libcamera has a HAL3 adapter; nobody is known to run it on a Qualcomm phone. | L (integration) + XL if quality matters |
| Venus (video) | No SM6125 data. sm6115/qcm2290 is the closest; clock controller (videocc) is missing. | M |
| Total | | XL (months), almost all of it in sensors + HAL |

Recommendation: section 8. Short form: do Venus first (cheap, visible),
then CAMSS + front camera RAW as the first camera milestone; leave the
Android HAL and the other three sensors until that works.

## 2. Cameras and sensors (doha, checked on XT2019-1 only)

Variant note: only XT2019-1 units (our test unit `<test-unit>`, and the
Himax unit read-only) were available. Per `camera-stack.md`
("Sensors per variant"), the ROM ships ONE config for every board
revision: `camera_config_doha.xml`, selected by build prop
`persist.vendor.camera.customer.config` (source, camera-stack.md). The
config has no second-source entries for doha, so no other module is probed.
Whether an XT2019-2 or another SKU uses other sensors cannot be derived
from files (guess: same). Sibling Motorola devices (sofia, sofiar, sofiap,
rav) use other sensors (ov16e10, ov16a1q, ov02a, s5k4h7, ov8856); not doha.

Source of the table: `out/target/product/amogus_doha/vendor/etc/camera/camera_config_doha.xml`
(sensor/actuator/EEPROM/flash names, lens info), vendor libs under
`vendor/motorola/amogus/proprietary/vendor/lib/` (`libmmcamera_mot_*`,
`libactuator_mot_dw9767.so`), DT
`~/android/doha-kernel/arch/arm64/boot/dts/qcom/trinket-doha-camera-overlay.dtsi`
(lines 261-620). The four sensor subdevs are observed on a running unit
(camera-stack.md): `mot_s5kgm1sp_doha`, `mot_s5k2x5sp`, `mot_s5k5e9`,
`mot_ov16885`.

| Slot | Role | Sensor (lib name) | CSIPHY/CSID, CCI master, mount | Actuator | Flash | Mainline sensor driver |
|---|---|---|---|---|---|---|
| 0 | rear main | Samsung S5KGM1 (`mot_s5kgm1sp_doha`), 48 MP class, f/1.7 4.71 mm | 0/0, master 0, 90 deg, lanes 4 (mask 0x1f) | DW9767 (`mot_dw9767`) | PMI632 | none. Nearest: `s5kjn1.c`, `s5k3m5.c` (different sensors) |
| 1 | front | Samsung S5K2X5 (`mot_s5k2x5sp`), 25 MP class, f/2.0 3.81 mm | 2/2, master 1, 270 deg | none | none | none |
| 2 | rear depth (BACK_AUX) | Samsung S5K5E9 (`mot_s5k5e9`), 5 MP, f/2.2 1.98 mm | 1/1, master 1, 90 deg | none | none | none (`s5k5baf.c` is another part) |
| 3 | rear ultra-wide / video (BACK_AUX) | OmniVision OV16885 (`mot_ov16885`), 16 MP, f/2.2 2.24 mm | 2/2, master 0, 0 deg | none | PMI632 | none |
| - | laser AF | ST VL53L0 per DT (`stmvl53l0@29`), VL53L1 per blobs, AP I2C `0x29` on `qupv3_se3_i2c`, not CCI | | | | `drivers/iio/proximity/vl53l0x-i2c.c`, `vl53l1x-i2c.c` exist; see SENSORS.md |

Notes.
- source: The downstream DT names no sensor and no I2C address; the sensor
  libraries carry them (camera-stack.md "Kernel DT"). Front sensor: slave
  address 0x20 (8-bit), CCI custom I2C mode (camera-raw.md:212-215, observed
  via ioctl trace). Other sensors' addresses are not yet recorded; they
  have to come from the same ioctl-trace method (#127) or from `strings`
  on the sensor libs (no disassembly needed).
- source: Front and ultra-wide both use CSIPHY/CSID 2 (shared PHY; the
  front sensor sits behind a mux, GPIO `CAM_MIPI_SEL`, tlmm 27 in the DT
  `qcom,gpio-custom1`; lines 335-340 of the overlay). A mainline DT must
  model that mux (gpio-controlled), otherwise slot 1 and 3 cannot work.
- source: Per-sensor supplies are GPIO-switched LDO enables (AVDD, DVDD,
  AF) plus `cam_vio` = L12A 1.8 V; MCLK0..3 from GCC (24 MHz). On mainline
  these become `gpio-regulator`/fixed-regulator nodes. Exact GPIO numbers:
  rear 34/48/47/49/45, front 35/42/49/45/27, depth 36/46/132/84, video
  44/41/132/84/27 (overlay lines 273-600). Note tlmm 49, 45, 27 and 132/84
  are shared between slots (shared AVDD/DVDD rails): guess, needs a schematic.
- source: There is one DW9767 actuator (CCI master 0) and one flash (PMI632
  flash/torch/switch). There is no OIS node (camera-stack.md).
- observed: Per-module EEPROMs (4) hold calibration (lens shading, AF
  limits, dual-camera). The software ISP does not need them; they are
  optional quality data.
- Mainline drivers: `drivers/media/i2c` has dw9714, dw9719, dw9768
  (compatibles `dongwoon,dw9768`, `giantec,gt9769`: dw9768.c:531-532), ak7375.
  guess: the DW9767 differs only slightly from the DW9768 (same vendor
  family, VCM driver) and may work with the dw9768 driver plus a
  compatible/quirk; needs its datasheet or a register trace.
  Flash: `drivers/leds/flash/leds-qcom-flash.c` exists; PMI632 support in
  our tree is a separate item (PMI632-CHARGER.md:421 mentions the
  flash interlock).
- Marketing names (48 MP main, 16 MP ultra-wide, 5 MP depth, 25 MP front)
  come from outside the tree (camera-stack.md says so too).

## 3. CAMSS for SM6125

### 3.1 What exists upstream (source, `drivers/media/platform/qcom/camss/camss.c`)

Compatibles at camss.c:5813-5825: qcm2290, sa8775p, sc7280, sc8280xp,
**sdm660**, sdm670, sdm845, sm6150, sm6350, sm8250, sm8550, sm8650 (and more).
No sm6125, no sm6115 compatible of its own (sm6115 would use qcm2290).
`camss.c:5666-5675` is `sdm660_resources`: `CAMSS_660`, `csid_ops_4_7`
(CSID `csid-v5.0`/gen 4.7), ISPIF resource `ispif_res_660`, VFE
(`vfe_res_660`, VFE 4.8), CSIPHY 3-phase 1.0 (`camss-csiphy-3ph-1-0.c`).
Files: `camss-csid-4-7.c`, `camss-ispif.c`, `camss-vfe-4-8.c`,
`camss-csiphy-3ph-1-0.c`. The sdm630 DT node exists:
`arch/arm64/boot/dts/qcom/sdm630.dtsi:2026` (`qcom,sdm660-camss`) with
the CCI at `sdm630.dtsi:2175` (`qcom,msm8996-cci`).
Binding: `Documentation/devicetree/bindings/media/qcom,sdm660-camss.yaml`
(42 clocks).

### 3.2 Which upstream SoC is closest (source)

Downstream trinket (SM6125) camera DT `trinket-camera.dtsi`:
- CSIPHY `qcom,csiphy-v3.5` (lines 27, 58, 89), 3 PHYs at 0x1628000,
  0x1629000, 0x162a000.
- CSID `qcom,csid-v5.0` (lines 120-222), 4 CSIDs at 0x5c30000 + n*0x400.
- ISPIF `qcom,ispif-v3.0` (line 368), 0x5c31000.
- VFE `qcom,vfe48` x2 (lines 448, 526), 0x5c10000 and 0x5c14000.
- CCI `qcom,cci` 0x5c0c000, CPP, JPEG, JPEG DMA at 0x5c1c000/0x5ca0000.
Downstream SDM660 `sdm660-camera.dtsi` uses the same strings (csiphy-v3.5,
csid-v5.0, ispif-v3.0, vfe48). The SDM660 mainline cover letter (lore,
Angelo Del Regno 2020) names the hardware "3x CSI PHY 3-Phase v1.0, 4x CSID
v5.0, 2x ISPIF v3.0, 2x VFE 4.8"
(https://lore.kernel.org/lkml/20201018125237.16717-1-kholk11@gmail.com/).
So SM6125 is an **SDM660-generation CAMSS** (4 CSID, ISPIF, VFE 4.8),
not the QCM2290/SM6115 one.
Not SM6115/QCM2290: those use CSID 340/VFE 340 (Spectra 520 era, ticket
series by Loic Poulain, `camss-csid-340.c`, `camss-vfe-340.c`; and SM6115 has
no ISPIF). (https://lwn.net/Articles/1018052/ and lore series
"Add CAMSS support for qcm2290".) The task brief guessed SM6115/QCM2290;
that guess does not hold, SDM660 is the model.

### 3.3 What differs / what must be written (guess unless noted)

1. `sm6125_resources` in camss.c: copy of `sdm660_resources` with SM6125
   clock names and rates (rates from downstream `trinket-camera.dtsi`).
   Binding `qcom,sm6125-camss.yaml`. Effort S-M.
2. Base addresses differ (source): SDM660 camss at 0xca00020/0xca30000,
   CCI 0xca0c000; SM6125 at 0x5c00000 region (`msm-cam` reg `0x5c00000`,
   trinket-camera.dtsi:17), CSIPHY at 0x1628000-0x162a000 (SM6125 has the
   PHYs outside the camss block; check against sdm660's
   `0x0ca34000`..). The CSIPHY clock-mux and ISPIF reg-names have to be
   mapped to what camss.c expects.
3. Clocks: source: `drivers/clk/qcom/gcc-sm6125.c` already has the CAMSS
   clocks (81 `CAMSS` references, `GCC_CAMSS_CCI_*`, `CSI0..3`, `CPHY_CSID*`,
   `MCLK0` ..., `VFE0/1`, `TOP_AHB`) and GDSCs `camss_top/vfe0/vfe1`
   (gcc-sm6125.c:3784-3858). No camera clock controller is needed. That is a
   large saving over e.g. SM6350/SDM845 which need camcc.
4. IOMMU: SM6125 camera has SMMU context banks (`vfe`, `jpeg`, `cpp`...,
   trinket-camera.dtsi:255-280, `msm-arm-smmu-trinket.dtsi`). Stream IDs
   must go into `iommus` (SDM660 CAMSS node has none, since its VFE
   goes through its own mmss SMMU; SM6125's goes through apps_smmu). guess;
   this is the likeliest source of first-frame trouble (an SMMU fault
   instead of image data).
5. Interconnect: `INTERCONNECT.md:74,206` says VFE is "bypass" and there are
   no camera consumers yet. Mainline camss for sdm660 has no ICC; fine.
6. CSIPHY settle count / lane mapping: front sensor uses
   `settle_cnt` 14, lane assign 0x4320, mask 0x1f, 4 lanes (camera-raw.md:
   386-392, observed). The sdm660 csiphy driver computes settle from pixel
   rate; compare against these values.
7. DT: CCI node (`qcom,msm8996-cci`, two masters, pin states from the
   overlay's CAM_* pinctrl), camss node, 4 sensors, actuator, flash.
   MCLK pinctrl (tlmm 34/35/36/44).
8. CPP (post-processor) and JPEG HW: no mainline drivers at all for
   SDM660-gen CPP or JPEG. Not needed for RAW + softISP; the JPEG
   encode is then software. Skip (guess: acceptable).

CAMSS verdict: M for the resource table + binding + DT, plus L of bring-up
risk (SMMU, regulators, PHY). Upstreaming a new SoC is a plus: AngeloGioacchino
did SDM660, Fairphone folks did SM6350 (https://lwn.net/Articles/1043258/).

### 3.4 Variant note
CAMSS is silicon, identical across variants. Sensor fit is what can vary.

### 3.5 What was built, and what section 3 had wrong (#239, 2026-12-17)

Kernel patches 0151-0167. It works on the phone (sections 3.7 and 3.8). Labels:
**source** (compared line by line with the vendor kernel), **guess**.

The claim of 3.2 holds (source): the CSIPHY lane settings, the CSID, ISPIF
and VFE register offsets, the lane numbering and the VBIF settings of
SM6125 are those of SDM660. The claim that "mainline already supports" it
does not: in 7.4-rc5 the SDM660 code path can't stream, because
`camss_probe()` doesn't allocate the ISPIF for `CAMSS_660` and the CSIPHY
clock mux isn't mapped. Patch 0151 fixes both.

What differs from SDM660 (source):

| | SDM660 | SM6125 |
|---|---|---|
| Registers | 0xca00000, CSIPHY 0xc824000 | 0x5c00000, CSIPHY 0x1628000 |
| Interrupts | CSID 296-299, CSIPHY 78-80, ISPIF 309, VFE 314/315 | 208-211, 72-74, 212, 214/215 |
| CCI | SPI 295 | SPI 207, GPIO 37-40 |
| Clocks | MMCC, 42 | GCC, 41; the CSIPHYs have a clock of their own besides the timer |
| Power domains | the VFE GDSCs are children of the top one | no parent in `gcc-sm6125`: the driver must switch the top one on first (0152) and it must be listed |
| VDD_CX | no vote | needed: nominal for 320 MHz CSIPHY and 480 MHz VFE (`required-opps`, domain `cx`) |
| VFE QoS / danger-safe | 0xaaa5aaa5... / 0xcccc1111 | 0xfff8fff8 / 0xcccc0011 |
| IOMMU | MMSS SMMU, four streams | apps SMMU, 0x420 and 0x421 mask 0x2 |
| Bus votes | none | VFE to DDR, CPU to camera registers |
| CSI supply | | L18A, shared with the DSI PHY |

So 3.3 item 2 was wrong about the PHYs (SDM660 has them outside the block
too), item 4 about SDM660 having no `iommus`, and item 5 about the
interconnect not mattering. Item 6: downstream's lanes 0, 2, 3, 4 are
mainline's `data-lanes = <0 1 2 3>`; slot 1 is the clock lane.

The pieces:

- `qcom,sm6125-camss` and `qcom,sm6125-cci`, with bindings.
- `s5k2x5.c`: chip ID check (0x2185), the power sequence of #127, one mode
  (2880x2160 RAW10 GRBG, 30 fps), exposure, analogue gain, vertical blanking,
  test pattern. Its tables are in `s5k2x5-regs.h`, patch 0158, which is
  **private like `camera-raw.md` and not in this repository**, so the driver
  doesn't build from this copy. The one write to the sensor's OTP control range is
  left out.
- The front camera in doha's device tree, nodes disabled.
- `motorola-doha-camera.ko`, which enables them. An enabled node without a
  driver would hold back the interconnect's `sync_state` for good
  (`INTERCONNECT.md`), and an enabled one with a bad driver could hang
  every boot. No image ships the modules.

Guesses from before the first run (section 3.7 has the answers):

1. **Link frequency 750 MHz**, from the PLL settings. The PLL formula of the
   related S5KJN1 gives twice that, which a D-PHY can't do; the stock
   software names a pixel clock that fits neither. It only sets the settle
   time here: the clock rates listed are fixed to what the vendor kernel
   uses. With 750 MHz the settle count is 17, downstream used 14. If
   frames don't come or have CRC errors, try other values in the device tree
   and driver together.
2. The stream IDs reach the right context (SMMU faults otherwise).
3. Nothing else needs a clock or a vote that we don't know about.
4. The test pattern register 0x0600 (it works on the S5KJN1).
5. Gain code 0x20 is 1x.

### 3.6 Trying it on the phone

Boot an Android test image built from the same kernel output folder as the
modules. `push` compares the running kernel's build ID with the one
`mainline/build.sh` stored next to the modules and refuses others
(`FORCE=1` overrides). After a change in a module, run
`ANDROID=1 KOUT=... mainline/build.sh camera`: it leaves the kernel alone, so
the modules keep matching the image. Then, from `mainline/camera/`:

```
./camera-host.sh push
./camera-host.sh load       # nothing touches the hardware yet
./camera-host.sh state      # clocks and domains before
./camera-host.sh cci        # enables the CCI, reads the chip ID
./camera-host.sh camss      # probes CAMSS, no register access yet
./camera-host.sh setup      # media graph
./camera-host.sh capture 5  # powers CAMSS and streams
./camera-host.sh pull /tmp/cam
./camera-host.sh tpg 0      # CSID0's test generator, needs no sensor
```

Each step ends with `ok:` or `FAILED:` and writes its name to the kernel
log first, so pstore shows how far a hang got. Load order:
`mainline/camera/modules.txt`.

Where a hang is most likely, worst first:

1. `cci`: the CCI's version register is the first access to the camera
   block (0x5c0c000). It hangs if the top GDSC or an AHB clock is off.
2. `capture`: starting the stream (not opening the node) powers the CSIPHY,
   CSID, ISPIF and VFE in turn and resets each. A missing reset interrupt gives a timeout
   message, not a hang.
3. Starting the stream: an SMMU fault is logged, the frames stay empty.
4. `rmmod` of `i2c-qcom-cci` before patch 0166: it wrote a register with the
   clocks and power domain off. With it the unload works (section 3.8).
   Unloading the sensor driver or CAMSS wasn't tried, so reboot instead.
   `motorola-doha-camera` can't be unloaded.

`media-ctl` and `v4l2-ctl` are static arm64 builds of v4l-utils 1.30.1, in
`~/doha/mainline/camera-tools/` (`build.sh` there rebuilds them). `raw10.py`
prints a histogram and writes a debayered PNG for each frame; it was checked
against the lit-room frame of #127.

### 3.7 First run: it works (#239, 2026-12-17)

Image `p1221l-enforcing-adbkey`, test unit (XT2019-1), two boots, no hang.
Logs and frames: `~/doha/mainline/logs/p1221l/` (not
published). All of this is **observed**.

| Step | Result |
|---|---|
| `cci` | chip ID 0x2185 at the first try |
| `camss`, `setup` | `/dev/media0` with the sensor |
| `capture`, first try | `Failed to power up pipeline: -22`, no frames: see below |
| `capture 5`, with patch 0162 | 5 frames, 38880000 bytes, 29.98 fps, no SMMU fault |
| Dim room, default settings | median 70, black level 64, noise between frames 1.7 (standard deviation) |
| Blanking 8610, exposure 10760, gain 512 | a clear, sharp picture, partly overexposed (17% saturated), 12.5 fps as calculated (8610 + 2160 lines) |
| 60 frames | 29.98 fps; the last one has sequence number 59, so none was dropped |
| 10 times start and stop, 10 frames each | all complete, about 30 fps, no kernel message; CAMSS is suspended and its GDSCs are off afterwards |
| Sound and Wi-Fi afterwards | work: the amplifier's voltage sense shows a quiet 1 kHz tone (also while the camera streams) and nothing when a silent one is played; Wi-Fi off, on and scan |

**The fix** (patch 0162): `csid_set_power()` first powers the VFE with the
CSID's own number. There are four CSIDs and two VFEs, and for CSID2 that
returned -EINVAL. The same goes for SDM660 upstream. The trace events `clk`
and `rpm` showed it: the CSIPHY came up, and then nothing of the CSID.

The guesses of section 3.5:

1. **Link frequency 750 MHz: good enough.** A PN9 test pattern frame has
   no wrong bit in 6.2 million pixels (each must follow from the one
   before it), so the settle count of 17 is fine. The real frequency is not
   measured.
2. Stream IDs: right, no SMMU fault.
3. No clock or vote is missing for this path. Not tried: the PIX line, the
   other PHYs, CSID3, and suspend with a stream running (VFE1, CSID0 and
   CSID1: section 3.8).
4. Test pattern register 0x0600: works. 2 gives colour bars, 3 fading
   bars, 4 PN9. 1 (solid colour) gives black, as the colours aren't set.
   The bars' colours confirm the GRBG order.
5. Gain code 0x20 is 1x, the gain is code / 32: from 32 to 64 to 128 the
   signal above black goes 17.5, 34.8, 69.4. Exposure is linear as well.

The first frame of a stream can be brighter than the rest, seen with the
long exposure; software should skip it.

Not tested: other units, other doha variants.

Next: the ultra-wide camera's half of the shared PHY switch (it needs a real
mux instead of a pin state), libcamera's software ISP (step C3 in section 8),
and loading the modules at boot once the camera is used by something.

### 3.8 Fixes after the review (#239, 2026-12-17)

Image `p1221l-enforcing-adbkey` again, with new modules, one boot of 12
minutes, no hang, no oops, no SMMU fault. Logs:
`~/doha/mainline/logs/p1221l-fix/`.

| Patch | What was wrong (source) | Test (observed) |
|---|---|---|
| 0164 | `ispif_reset()` switches both VFE domains on and off, but `camss-vfe.c` kept one link pointer without a count: with a VFE already on, its last user passed NULL to `device_link_del()`. Always with CSID0/1, with CSID2 when another line of the VFE streams | see below; the old modules were not run in this state |
| 0165 | 0162 also let a CSID without a VFE succeed on SoCs where it is part of one | builds; CSID2 still works. Other SoCs not tested |
| 0166 | `cci_remove()` halted the CCI without resuming it | `rmmod i2c_qcom_cci` with the CCI suspended and the top GDSC off: returns 0, no timeout, clocks and GDSC off afterwards |
| 0167 | comment only: what system sleep does to a stream | not tested |

**Second user of a VFE** (0164). A second, unlinked line (`msm_vfe0_video1`
or `msm_vfe1_video0`) streams without getting a frame while the front
camera starts and stops. Opening the node isn't enough: CAMSS powers up at
STREAMON. Five rounds for each of the two nodes, each in three orders: the
second stream starts first and stops last, starts later and stops last,
starts first and stops first. All 30 captures were complete. As long as
the second stream ran, the domain of its VFE stayed on, and after each
round both VFE domains were off. Each stop of the
second stream logs `VFE sof timeout` and `VFE reg update timeout`, as no
frame ever comes. One of the 30 captures had a gap of about a second (22.6
instead of 30 fps), in an order where the other line of the same VFE was
stopped meanwhile. The length fits those two timeouts; the cause wasn't
looked into.

**CSID test generator.** CSIDs of this generation have one that needs no
sensor or PHY. `camera-host.sh tpg CSID [VFE]` takes five 1920x1080 RAW10
frames of it. CSID0 to VFE0, CSID1 to VFE0 and CSID1 to VFE1 each gave five
identical frames in which every byte of a line is one more than the one
before it, as pattern 1 should. So for the rear and the depth camera
everything behind the PHY works; CSIPHY0, CSIPHY1 and the sensors are
untested.

**Front camera.** 5 and 60 frames and 10 starts and stops of 10 frames, all
complete. Streams to `/dev/null` ran at 29.96-29.99 fps. Some written to
`/data` missed a frame: in the 5 frame run the gap (67 ms) came when the four
buffers were used up, probably because `v4l2-ctl` was still writing. The
sequence number doesn't show that: CAMSS only counts frames it delivers. So
judge the frame rate with `--stream-to=/dev/null`.

**Suspend while streaming.** Not tested: the test image stays awake on USB.
From the code: the sensor is powered off in suspend and is in standby
afterwards, so a stream gives no more frames until userspace stops and starts
it. imx355 and ov08x40 do the same, and the driver keeps it that way
(0167).

## 4. Existing groundwork (observed)
#127: RAW10 from the S5K2X5 on 4.14 without Qualcomm libs
(`docs/clean-room/camera-raw.md`, which is private and not in this
repository; `camraw` in qcom-open-daemons#8):
output 2880 wide, `V4L2_PIX_FMT_SGBRG10` capture format reported by the
driver (camera-raw.md:344, GRBG per the ticket), CCI addr 0x20, MCLK 24 MHz,
register init lists (camera-raw.md:297-321, 650-705). Sensor knowledge
carries over to a V4L2 sensor driver; the camera_v2 plumbing does not.

## 5. Sensor drivers: what each needs (guess unless noted)

Each driver: register init lists per mode, power sequence, exposure/gain
controls, test pattern, lane config. None of the four has an upstream
driver (checked `drivers/media/i2c`, `grep` of the tree for s5k2x5,
s5kgm1, ov16885, s5k5e9 found nothing).
- S5K2X5 (front): register lists already captured (camera-raw.md). Bayer
  order, mode 2880 wide. Effort M-L. Best first target.
- S5K5E9 (depth, 5 MP): simple, widely documented in other drivers (Samsung
  5E-class). M. Little user value (depth only).
- OV16885 (16 MP ultra-wide): OmniVision, no public datasheet; init list
  only from the vendor library (reverse engineering needed). L.
- S5KGM1 (48 MP main, quad-Bayer): the key camera; large init tables, PDAF
  (not needed for a first version), remosaic modes. L-XL. Binning to 12 MP
  is the usable first mode.
- Reverse engineering method: strace-like ioctl capture of the stock HAL's
  sensor init (as done in #127) or `strings`/table extraction from
  `libmmcamera_mot_*.so`. Clean-room constraint (layer-2 interface
  description) applies, same as the existing camera-raw.md workflow.
- Actuator DW9767: try dw9768.c (S); EEPROM: nvmem `at24`-like generic
  (S) if needed.

Effort total sensors: L-XL (several weeks per sensor, parallelisable only
with more hardware access).

## 6. Image processing: libcamera softISP and the Android HAL

Sources (web, secondary): FOSDEM 2026 libcamera softISP slides
(https://fosdem.org/2026/events/attachments/TKSK3G-libcamera-softisp/slides/263009/libcamera_r0fvfbu.pdf,
search snippet; I could not fetch the PDF) say the CPU softISP is upstream
with AWB, AGC and gamma, and "works on all tested Qualcomm platforms",
too heavy for low-end ARM (TI AM64x, i.MX8M); a GPU softISP is in
development (OnePlus 6 / SDM845 listed as tested with the GPU path).
Ideas on Board / Linaro, "Qualcomm's very first open ISP driver"
(https://ideasonboard.com/news/qualcomm-first-open-isp-driver): softISP
described as the stop-gap, with raw capture + software processing;
Qualcomm's own OPE (offline engine) series exists for newer SoCs
(not SDM660-gen).
postmarketOS: Fairphone 6 main camera works with mainline qcom-camss +
libcamera softISP (https://byteiota.com/fairphone-6-postmarketos-camera-works-no-blobs-needed/,
secondary blog). OnePlus 6: libcamera 0.3 softISP running by default; "image
quality and performance not quite where we want them" (Mobian
qcom-support issue 7,
https://salsa.debian.org/Mobian-team/devices/qcom-support/-/issues/7).
Early (Dec 2023) number: ~0.45 fps on an early build; roughly +50% from
later debayer optimisations (https://lists.libcamera.org/pipermail/libcamera-devel/2023-December/039745.html).
I found no current fps/CPU numbers for a mid-range phone; assume preview
at reduced resolution (e.g. 1080p binned) is possible and full-res stills
are slow (guess). SM6125 CPU is an 8-core Kryo 260 class (A73/A53-derived,
guess), weaker than SDM845.

Android HAL: libcamera ships an Android camera HAL3 adaptation layer
(LWN "libcamera ... Android", https://lwn.net/Articles/1043258/ and
https://libcamera.org/faq.html). I found no report of it running on a
Qualcomm phone or on Android 17. guess: needs porting to the AIDL camera
provider (`android.hardware.camera.provider` AIDL), the HAL3 adapter was
written for the older passthrough/HIDL structure and AOSP's gralloc/mapper
stack (our tree has minigbm + Mesa, ANDROID-USERSPACE.md). Effort L
(integration), the zero-copy path (dmabuf from CAMSS to gralloc) is the
hard part.
Alternative without the HAL: none for Android apps (they need the camera2
HAL). A linux-only validation path (`cam`, `qcam` in the base system) is
enough for the first milestones.

Quality/CPU verdict: usable (slow) for stills and a low-res preview;
no 3A beyond basic AWB/AGC, no autofocus logic for the VCM (libcamera AF
algorithm is not in softISP, guess), no lens shading from the EEPROMs unless
added. Do not promise 4K video or HDR.

## 7. Venus (video encode/decode)

Source: mainline `drivers/media/platform/qcom/venus/core.c`: compatibles
msm8916/39/96/98, qcm2290 (`qcm2290_res`, core.c:1182-1232), sc7180, sdm660,
sdm845, sc7280, sm8250. SM6115 uses `qcom,sm6115-venus` +
fallback `qcom,qcm2290-venus` (binding
`qcom,qcm2290-venus.yaml`; DT `sm6115.dtsi:1856-1905`). `qcm2290_res`:
AR50_LITE, HFI 4xx, firmware `qcom/venus-6.0/venus.mbn`, 1 vcodec, clocks
core/iface/bus/throttle + vcodec0, max_load 352800 (= 1080p30 + 720p30).

Downstream trinket (source, `trinket.dtsi:831`, `trinket-vidc.dtsi`):
- Venus at 0x5a00000, 0x200000 long (same base as SM6115, which has
  0x5a00000 size 0xf0000).
- `qcom,trinket-vidc`, bus "vidc-ar50-ddr"; allowed clock rates start
  133330000 / 240000000 / 300000000, the same OPP set as the SM6115 venus
  node (sm6115.dtsi `opp-133333333`, 240000000, 300000000). So the
  codec core is the same generation (guess: AR50_LITE, HFI 4xx).
- Firmware via PIL `qcom,venus@5ae0000` (`trinket.dtsi:2390`, firmware name
  `venus`); on the phone in the `modem` partition (`venus.mdt`,
  BLOB-INVENTORY.md:107). Mainline expects `venus.mbn` (single file);
  our `mdt+b0x` need packaging (qcom-mdt-loader handles split files, check
  `venus.mdt` naming; same pattern as other PIL images in the tree).
  `venus_mem` is already reserved at 0x52e00000, 5 MiB (sm6125.dtsi:330).
- Clock/power: SM6125 has a **videocc** at 0x5b00000
  (`qcom,videocc-trinket`, `trinket.dtsi:831`), providing
  `VIDEO_CC_VENUS_CTL_CORE_CLK`, `_AHB_CLK`, `_CTL_AXI_CLK`, vcodec0
  core/axi, and the `venus_gdsc`/`vcodec0_gdsc`. Mainline has no
  `videocc-sm6125.c` (`drivers/clk/qcom/videocc-*.c` list: sc7180, sc7280,
  sdm845, sm6350, sm7150, sm8150, ...; no sm6125). SM6115 instead takes the
  video clocks from GCC, so its Venus DT cannot be copied one-to-one.
  Needs: new videocc driver (derive from `videocc-sm7150.c`/`-sm6350.c`
  using downstream `videocc-trinket.c`, S-M) and the `clocks`/
  `power-domains` of a venus node (the existing `qcm2290_res` has 4 +
  2 clock names, mapped from videocc).
- Needed: `venus_res` for sm6125 (new entry, probably copy of qcm2290_res
  with different `max_load`, `cp_*`, firmware name), binding `qcom,sm6125-venus`,
  DT node with SMMU stream IDs (from `trinket-vidc.dtsi` context banks:
  `venus_ns`, secure ones skipped) and interconnect (none consumers yet,
  INTERCONNECT.md:206). guess: the firmware version on the device may
  be older than `min_fw` 6.0.55 and fail the check, or the HFI may differ.
- Android side: Codec2 V4L2 HAL (`android.hardware.media.c2` + a
  V4L2-based Codec2 component, as in Chrome OS / AOSP `v4l2_codec2`).
  AOSP has `external/v4l2_codec2` (stateful V4L2 decoder/encoder); Venus
  is a stateful V4L2 device, good fit (guess; not tested on our tree).
  Effort M for the Android side, M for the kernel, so M-L total.
- The big win: hardware decode of H.264/HEVC/VP9 for video playback.

## 8. Effort and recommendation

| Step | What | Effort | Risk |
|---|---|---|---|
| V1 | `videocc-sm6125` + Venus resource/DT, firmware, `v4l2-ctl` decode test | M | medium (firmware, SMMU) |
| V2 | Codec2 V4L2 HAL in the Android tree | M | medium |
| C1 | CAMSS SM6125 resources, binding, DT (CCI, camss, regulators, MCLK, mux GPIO) | M | high (SMMU, PHY) |
| C2 | S5K2X5 driver + rear/front DT, `cam`/`libcamera` capture RAW10 (first camera milestone) | M-L | medium (groundwork exists) |
| C3 | libcamera on the board: softISP preview, stills | M | medium |
| C4 | S5KGM1 main (binned mode), DW9767 AF, flash | L | high |
| C5 | OV16885 ultra-wide, S5K5E9 depth, shared PHY mux | L each | medium |
| C6 | libcamera Android HAL (AIDL) integration, dmabuf zero-copy | L-XL | high (nobody has shown it on a Qualcomm phone) |
| Total | | **XL**, ~3-6 months of part-time work | |

Proposed first camera milestone: **front S5K2X5 streaming RAW10 through
mainline CAMSS into `cam`/`libcamera` (C1 + C2)**, because the sensor
knowledge exists and CAMSS reuse of SDM660 is cheap. Success: `yavta` or
`cam -c1 --capture` gets frames with a plausible raw histogram, then the
softISP shows a preview.

Order: Venus (V1) can start any time and is independent (needs no sensor,
payoff on the UI quickly); camera is better started after the display,
GPU, audio and modem work (M3, M5, M7-M9) matter more for a usable phone
(ANDROID-USERSPACE.md section 9 ordering notes: "a phone without
M8/M9 is not a phone"). So keep M12 behind M6-M9 in priority, but V1 is
cheap enough to do earlier, and C1+C2 is a bounded experiment. Decide on
C4-C6 only after C3 shows acceptable preview speed. Open risks:
(1) no datasheets for the sensors, (2) no known Android libcamera HAL on
Qualcomm, (3) CPU softISP speed on 8x A53/A73-class cores, (4) PMI632
flash and the shared PHY mux are small items that are easy to forget.

## 9. Open questions / not checked
- XT2019-2 / other SKU sensors (no unit).
- Exact I2C addresses and chip IDs for slots 0, 2, 3 (need blob strings or
  an ioctl trace on the real device; not done, phone untouched).
- Whether the DW9767 works with dw9768.c.
- SM6125 CPU class and softISP fps (no measurement; guess only).
- Venus firmware version on the device vs mainline `min_fw`.
- Web evidence is secondary (blogs, search snippets); the FOSDEM PDF could
  not be fetched.
