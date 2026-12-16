# SM6125 on mainline: subsystem status for doha

Ticket #87. This is a survey of what mainline Linux has for the SoC in the
Moto G8 Plus (SM6125, "trinket"), measured against what doha's hardware
needs. Nothing here was built or booted. Sources: torvalds/linux master
(files fetched from GitHub on 2026-12-01), the lore thread titles that turned
up in web search, and our own GPL downstream kernel `~/android/doha-kernel`
(cited as `file:line` under `arch/arm64/boot/dts/qcom/`). Items I did not
verify are marked **guess**. The ADSP is covered separately in
`sm6125-adsp.md` and the fingerprint reader elsewhere, so both are only
cross-referenced here.

Status labels: **upstream** (in torvalds master), **partial** (some pieces
upstream, others missing), **out-of-tree** (only in a downstream or
postmarketOS fork, not checked in detail), **missing** (nothing found),
**ours** (written for doha in `mainline/patches/`, built and
DT-validated but not booted).

Update 2026-12-01 (boot 2, `BOOT2.md`): cpufreq, TSENS, the three
remoteprocs, Wi-Fi, the GPU and the DSI panel are now described in our
patches 0004-0015, mostly by reusing SM6115's bindings and drivers.
The table below marks those rows **ours**.

Update 2026-12-01 (boot 3, `INTERCONNECT.md`): the SM6125 interconnect
driver, NoC nodes and consumer paths are patches 0016-0025.

Update 2026-12-01 (boot 4, `BOOT4.md`): both SPI touch drivers are in
tree with their bindings and DT nodes (patches 0026-0030), and a board
driver picks the panel and touch pair from the boot loader's panel name,
so one image covers both variants (0031, `PANEL-SELECT.md`).

Update 2026-12-01 (boot 5, `BOOT5.md`): no kernel change beyond two
config lines; the initramfs carries the touch, GPU (SQE, zap), ADSP and
CDSP firmware (staged at build time, not in git), and the init writes a
bounded report (remoteproc states, thermal, cpufreq, interconnect
summary, deferred devices, firmware and error lines) into the kernel
log, readable from ramoops on LineageOS after a `fastboot boot` test.

## What doha actually has

Read from the downstream device tree (`trinket-doha-*.dtsi`, `doha-panel.dtsi`):

- Storage is eMMC on `sdhc_1` (4744000.sdhci; `docs/LINEAGE24.0-PORT.md:94`).
  `trinket.dtsi` also describes UFS, but doha does not boot from it.
- Panels: Tianma FT8719 (`dsi_ft8719_tm_video`) and Dongshan HX83112A
  (`dsi_hx83112a_ds_video`), both video-mode DSI.
- Touch is on SPI, not I2C: `qupv3_se2_spi`, with `focaltech,fts_doha` for the
  FT8719 panel and `himax,hxcommon` for the HX83112A, sharing reset gpio 87 and
  irq gpio 88 (`trinket-doha-touch-overlay.dtsi`).
- Charging and gauge are on a PMI632, not the PM6125: `pmi632_charger`
  (`qcom,qpnp-smb5`), `pmi632_qg` (`qcom,qpnp-qg`), `pmi632_typec` and
  `qcom,qpnp-vibrator-ldo` come from `pmi632.dtsi` and are tuned in
  `trinket-doha-common-overlay.dtsi:34-53`.
- Audio is not the Qualcomm internal codec. Doha uses a Cirrus Logic
  `cs48l32` audio DSP/codec on SPI (`qupv3_se8_spi`, `trinket-doha-audio-overlay.dtsi:341`)
  plus two `cs35l41` smart amplifiers (receiver and speaker, I2C addresses 0x40
  and 0x41, line 238 onwards). The sound card is Motorola's
  `qcom,sm6150-moto-asoc-snd`. The ADSP speaks APR (`qcom,q6core-audio`,
  `trinket-audio.dtsi:34`), not AudioReach/GPR.
- Haptics: `awinic,aw8695_haptic` (`trinket-doha-haptic-overlay.dtsi:32`).
- NFC: `qcom,nq-nci` at I2C 0x28 (NXP NQ-series; `trinket-doha-nfc-overlay.dtsi`).
- Sensors: `Semtech,sx933x` capacitive proximity (SAR) and `st,stmvl53l0_i2c`
  laser ranger (`trinket-doha-sensor-overlay.dtsi`).
- Wi-Fi and Bluetooth: WCN3990 family (`icnss` node at C800000,
  `bt_wcn3990`, `trinket.dtsi:2057,2967`); the Bluetooth core reports a
  WCN3950 (`BLUETOOTH.md`).
- Display stack: `qcom,dsi-ctrl-hw-v2.3` and `qcom,dsi-phy-v2.0` (14 nm).
- CPU frequency: downstream uses OSM (`qcom,clk-cpu-osm-trinket`, `trinket.dtsi:870`).

## Status table

| Subsystem | Doha hardware | Mainline status | Source | Work needed |
|---|---|---|---|---|
| Base SoC DT | SM6125 | upstream | `sm6125.dtsi` (1645 lines); boards ginkgo, willow, laurel-sprout, Sony pdx201 | New `sm6125-motorola-doha.dts` |
| GCC, dispcc, gpucc | SM6125 | upstream + ours | `drivers/clk/qcom/gcc-sm6125.c`, `dispcc-sm6125.c`, `gpucc-sm6125.c`; gpucc node in patch 0012 | Done |
| RPM clocks, rpmpd | RPM over glink-smd | upstream | `rpmcc-sm6125`, `sm6125-rpmpd` in `sm6125.dtsi:200,207`; `clk-smd-rpm.c` `rpm_clk_sm6125` | rpmpd has only VDDCX/VDDMX; no LPI domains (see ADSP doc) |
| Interconnect | SM6125 NoCs (BIMC, CNOC, SNOC + QUP/MMRT/MMNRT virtual) | ours | `qcom,sm6125.yaml` + `sm6125.c` (patches 0016/0017, from `trinket-bus.dtsi`, modelled on `sm6115.c`), NoC nodes (0018), paths for QUP, SDHC, USB, MDSS, GPU (0019-0023), CPU BWMON (0024/0025); see `INTERCONNECT.md` | Boot it (boot 3); check RPM votes and bus rates after `sync_state`; QoS programming later |
| PM6125 regulators | PM6125 via RPM | upstream | `qcom_smd-regulator.c` `rpm_pm6125_regulators` | Per-board supplies in the doha DT |
| PM6125 pon, resin, rtc, adc, gpio, temp | PM6125 | upstream | `pm6125.dtsi`: pon, pwrkey, resin, temp-alarm, adc5, adc-tm5, rtc, gpio | None beyond the DT |
| PMI632 (typec, vbus, vib, lpg, adc, gpio) | PMI632 | upstream; typec, vbus, adc in ours (#153) | `pmi632.dtsi` included by the doha DT since patch 0057; `bat_therm` channel added (0053, 0056) | vib, lpg not wired up yet |
| Charger and fuel gauge | PMI632 SMB5 + QG | ours, charger off by default (#153) | `qcom_pmi632_charger.c` (patch 0055): read-only until switched on, 4.2 V / 500 mA caps, software zones, voltage-based capacity; no QG | Attended charging test (`PMI632-CHARGER.md`), then QG |
| eMMC (SDC1), SD (SDC2) | eMMC + SD | upstream | `sm6125.dtsi:728,756` (`qcom,sm6125-sdhci`) | Pin and regulator setup (copy ginkgo) |
| USB (dwc3 + QUSB2 PHY) | USB 2 HS PHY, QMP USB3 PHY | partial (suspend: GDSC retention, patch 0061, and dwc3 wakeup source, patch 0065, #195; unplug release passed 2026-12-13, plug-in wake: patches 0078-0080 and the 0065 SetAddress fix, #244, owner test 5/5 passed 2026-12-14) | `sm6125.dtsi:1196` dwc3; `:685` qusb2 (`msm8996-qusb2-phy`); no QMP USB3 node | Add the SSPHY if doha uses USB3/DP; doha binds `usb_qmp_phy` downstream, so the SS path is used |
| Type-C role switching | PMI632 typec | upstream; works on doha (#153) | `qcom_pmic_typec.c`; doha DT patch 0057 | Sink/UFP with a PC checked; OTG (source/host) not tried |
| Display controller | MDSS/DPU 5.4 | upstream; enabled in ours | `dpu_5_4_sm6125.h`; `sm6125.dtsi` (mdss, dpu, dsi-ctrl, 14 nm dsi-phy, dispcc); doha DT enables it in patch 0014 | Boot it. Panel bias: PMI632 LCDB driver (0041-0044, #154), blank/unblank cycles the bias (`LCDB.md`) |
| Panel: Dongshan HX83112A | DSI video | ours | generated `panel-motorola-doha-hx83112a.c` (patch 0003), binding in 0013; selected at boot by `motorola-doha-variant.c` (0031) | Boot on the Himax unit (boot 4) |
| Panel: Tianma FT8719 | DSI video | ours | generated `panel-motorola-doha-ft8719.c` (patch 0003), binding in 0013, wired in the doha DT (0014), stock power order and LCDB bias (0043-0044) | Boot it (boot 2) |
| GPU Adreno 610 | A610 | ours | msm drm: `a6xx_catalog.c:741` (0x06010000, `a610_zap.mdt`); GPU, GMU wrapper, gpucc, GPU SMMU and OPPs in patch 0012; `gfx-mem` path and per-OPP DDR bandwidth in 0023 | Zap/SQE firmware in the boot 5 initramfs (`BOOT5.md`) and in the Android product's `/vendor/firmware`; **runs SurfaceFlinger and HWUI under Mesa freedreno** (M5, `ANDROID-USERSPACE.md` section 16), no faults or hangs in a 14-minute run |
| Mesa | freedreno a6xx | upstream, plus one backported fix (BO metadata) | Mesa 26.1 built with meson + NDK for Android (`mainline/android/mesa/`) | **Works**: GLES 3.2 (`FD610`) for SurfaceFlinger and HWUI (M5, #180); turnip loads but exposes Vulkan 1.0 only on A610 |
| Modem (MPSS) | Q6 | **boots** (#150) | `qcom,sm6125-mpss-pas` (patches 0004/0005), node + smp2p + glink edge (0010), pd-mapper table (0015), rmtfs carveout at the stock buffer's address (0038); firmware, EFS copies, `rmtfs -r` and `tqftpserv` in the initramfs, ~45 QMI services incl. WLFW | `MODEM.md` ("Bringing the modem online (#222)"); the modem goes **online** once SMEM item 134 is filled (patch 0072, tested without SIM); SIM registration unchecked, IPA data, SMS, EFS writes (rmtfs on the real partitions) not done |
| ADSP | Q6 | ours | `qcom,sm6125-adsp-pas`, node with FastRPC (0010); see `sm6125-adsp.md` | Firmware in the boot 5 initramfs (`BOOT5.md`, ADSP and CDSP auto-boot); APR/audio nodes |
| CDSP | Q6 | ours | `qcom,sm6125-cdsp-pas`, node with FastRPC (0010) | Firmware |
| IPA v4.2 | IPA + GSI | **probes, modem handshake done** (#197) | `ipa@5840000` with the `qcom,sc7180-ipa` fallback (0062-0064), `ipa_fws` loaded by the AP from the initramfs, `CONFIG_QCOM_IPA=y`, `CONFIG_RMNET=y` | `MODEM.md`; `rmnet_ipa0` is DOWN, no data session tested |
| Wi-Fi (WCN3950) | ath10k snoc | **works** (#151 scan, #186 Android HAL and supplicant, #190 connect) | node at 0xc800000 (0011), supplies in the doha DT (0014), MSA region hyp-assigned by ath10k (0039), no quiet mode on WCN3990 firmware (0040); `firmware-5.bin` and `board-2.bin` (from `bdwlan_doha_ipa.bin`) in the initramfs | `WIFI.md`; connects to a WPA network in Android (#190, patch 0058), the phone's own MAC address from the boot loader (#188, patch 0059), no 3 s key-removal wait on disconnect (#206, patch 0060); adb over Wi-Fi wakes the phone from suspend (#220, 0075-0077); only the XT2019-1 test unit tried. Left: the ARP/EAPOL wake patterns have not fired yet and the 10-minute idle check is pending (#220), hotspot and Wi-Fi Direct (#255), harmless HAL log noise (`WIFI.md`); a DFS channel (5520 MHz) was scanned but association on one was not tested |
| Bluetooth (WCN3950) | UART, `hci_qca` | **works** (#152) | uart9 (0036), `qcom,wcn3950-bt` child with the four supplies (0037), `hci0` up with the bootloader's BD address, radio checked both ways | `BLUETOOTH.md`; Android HAL (#182) and profiles (#199: HID, A2DP, AVRCP, HFP signalling); SCO call audio over slimbus not done (#233, open) |
| Audio (ADSP side) | APR + q6afe/q6asm | **works** (#155, #189) | `apr` node with q6core, q6afe, q6asm, q6adm copied from sm6115 (patch 0047); ADSP firmware answers APR, no q6 patch needed (`AUDIO.md` section 0) | Used by the Android audio HAL since M8a (#189); see `sm6125-adsp.md` |
| Audio codec | Cirrus cs48l32 (a CS48L31 on doha) + 2x cs35l41 | ours, speaker works (#155, #189) | cs48l32 accepts the CS48L31 ID (0045), doha DT (0046), machine driver `motorola-doha.c` (0049), card node (0050); speaker playback confirmed by ear by the owner (2026-12-05), built-in mic capture path in Android (M8a) | Built-in mics, earpiece and headset jack (WCD937x) are M8b (#224, open); cs35l41 protection firmware not loaded (`AUDIO.md`); only tested on the XT2019-1 unit |
| Call audio | modem to ADSP voice path | missing (research ticket #240) | no q6voice-style path in mainline | Hardest audio item (**guess**: needs voice-over-APR support that mainline lacks) |
| Video (Venus) | Venus AR50 + videocc | **works** (#223) | `videocc-sm6125` (0067-0068), `qcom,sm6125-venus` with the `sc7180-venus` fallback (0069), nodes (0070), doha enable (0071); H.264 decode and encode checked on hardware | Codec2 HAL in Android (#238); `gcc_video_axi0_clk` has no consumer. See `VIDEO.md` |
| Camera | CAMSS (CSID 5.0 downstream) | missing | no sm6125 CAMSS binding or node found | Large: new CSID/VFE/CSIPHY generation entries plus sensor drivers; low priority |
| Thermal (tsens) | tsens-v2 | ours | `qcom,sm6125-tsens` (0006), node and 15 zones (0009) | Read on hardware in the initramfs since boot 6 (`BOOT6.md`: all TSENS zones); not yet logged under load on Android, PMIC thermistor zones unconfirmed, no Android thermal HAL (#232) |
| CPU frequency | OSM | ours | OSM uses the `qcom,cpufreq-hw` v1 layout (same offsets as downstream `clk-cpu-osm.c`); `qcom,sm6125-cpufreq-hw` (0007), node (0008) | Scales on hardware (614-1804 MHz little cluster, gold cluster: patch 0008 only fixed its missing policy, 300-2016 MHz after the fix, but it stayed at 2016 MHz; `BOOT6.md`); the LUT versus downstream's 12 rows is unexplained; CPU idle states: see "CPU idle: PSCI OSI (#232)" |
| Suspend / sleep stats | RPM stats | partial | `rpm-stats` node at `sm6125.dtsi:1262`; PSCI present | Needs idle states and CPU idle tables for good battery life |
| Touch: FocalTech FT8719 | SPI | ours | `focaltech_ft8719.c` + binding (patches 0026/0027), node on `spi2` (0030); see `TOUCH.md` | **Works**: test init (boot 6) and Android 17, owner tapped (#176) |
| Touch: Himax HX83112A | SPI | ours | `himax_hx83112a.c` + binding (0028/0029), node (0030), enabled on DS units by the selector (0031); blob in the Android product (#176) | Boot it on the Himax unit (untested) |
| Haptics | AW8695 | ours | `aw8695.c` + binding (patch 0073), DT node (0074), `CONFIG_INPUT_AW8695=y`; waveform blob `aw8695_haptic_doha.bin` in `/vendor/firmware` (#234, section below) | Probed on h234b and accepts force feedback plays; vibration **not yet felt by a person**; Android vibrator HAL is a later step |
| NFC | NXP NQ-NCI | partial | `drivers/nfc/nxp-nci/` | The NQ series is NCI-compatible; test the existing driver (**guess**) |
| Sensors (ADSP SSC) | LSM6DSO, MMC5603x, TSL2540, LTR2568 behind the ADSP | works (listing) | FastRPC (0010, `QCOM_FASTRPC=y`) + hexagonrpcd + the persist registry: the SSC lists 57 sensors over QRTR (#156, `SENSORS.md` section 0) | A consumer (libssc/iio-sensor-proxy or Android `sensors.ssc.so`); each phone's own registry, writable |
| Sensors (AP side) | SX933x, VL53L0X | partial | `vl53l0x-i2c.c` upstream; `sx9324/sx9360` exist, no sx933x | Prox: adapt `sx_common`; ranger: DT only |
| Fingerprint | FPC1020 / Egis ET516 | see `docs/mainline/` fingerprint doc | skipped | skipped |

Other public work: GitLab `sm6125-mainline/linux` (branches `develop`,
`master`, `semfault/develop`; last `develop` commit 2022-12-13 on a Linux 6.1
base, from `sm6125-adsp.md`). postmarketOS ships it as
`linux-postmarketos-qcom-sm6125` 6.1-r3 (pkgs.postmarketos.org). Its device
pages for ginkgo, willow and laurel-sprout were not readable (bot protection),
so which of Wi-Fi, modem and GPU work on those phones is **unchecked**. The
upstream DPU for SM6125 came from a SoMainline series (patchew
`20230723-sm6125-dpu-v4-0-a3f287dd6c07@somainline.org`), which is why DPU and
the Sony panel are in master.

## Haptics: AW8695 (#234)

- Driver: `drivers/input/misc/aw8695.c` with binding
  `awinic,aw8695.yaml` (patch 0073), node on doha's DT (0074),
  `CONFIG_INPUT_AW8695=y`. It registers an input device
  (`aw8695-haptics`) with force feedback.
- Firmware: Motorola's RAM waveform image `aw8695_haptic_doha.bin`, the
  DT's `firmware-name`, requested without a directory, so it goes to
  `/vendor/firmware/` (`device.mk`, copied from the 4.14 vendor tree
  `vendor/motorola/amogus_doha/proprietary/vendor/firmware/`; a copy is
  also in `~/doha/mainline/firmware-extra/`). Never committed.
- Test: `~/doha/mainline/logs/u195-tools/h234-test.sh [serial]` (adb
  root): checks the probe in dmesg, finds the input node and plays an
  effect with `h234-ff`, a static aarch64 tool (no `fftest` in the image,
  `sendevent` can't do EVIOCSFF).
- Status: probes and drives the chip, but vibration has **not yet been
  felt by a person**. The Android vibrator HAL (mapping to the FF
  device) is a later step. Not tested on other doha variants (the
  haptics part is the same on all known ones, unverified).

## CPU idle: PSCI OSI (#232)

Kernel branch `idle-232c` (local kernel tree only): `785c45cde` (idle
states, cpu_pd0-7, cluster_0/1_pd, SM6115 values) plus `d777862df`
(downstream cluster params) and `0770c3936` (DEBUG: rate-limited print
of refused CPU_SUSPENDs with the raw PSCI code). Patches in
`~/doha/mainline/patches-232/` (`232c-*`), out dir
`~/android/doha-mainline-kernel-out-232c` (same `.config` as out-232),
image `~/doha/mainline/android/i232c-adbkey` (combo-1214d boot.img
repacked, `timeout=1020`, combo-1214d supers on slot B; never publish),
logs `~/doha/mainline/logs/i232c-run1/`.

**Cluster suspend params.** In this kernel the domain state *replaces*
the CPU's state (`__psci_enter_domain_idle_state`: `state =
ds->state`), so the DT value is the whole power_state, not something
OR'ed with 0x40000003. Downstream trinket `lpm-levels.c` builds it as
`is_reset<<30 | aff_lvl<<24 | cluster_mode<<4 | cpu_mode`; `aff_lvl`
goes to 1 for *every* non-default cluster level (cluster
`psci-mode-shift` is 4), cpu PC is mode 3 with `qcom,is-reset`, cluster
modes are 1 (L2 WFI, default), 2 (GDHS), 4 (PC). So GDHS = 0x41000023
and PC = 0x41000043, the same for both clusters. The SM6115 values
(0x40000022 / 0x40000042 GDHS without affinity bit and with the wrong
cpu mode, 0x41000044 PC with cpu mode 4) don't match; the 0x40000023
guess for GDHS from run 1 also lacked the affinity bit. (System level:
shift 8, mode 3, would be 0x42000343; not modelled.)

**Result (run i232c-run1, 2026-12-15, <test-unit>, ~10 min screen off,
USB connected, uptime 137-740 s).** No hang, no kernel WARNING. TZ now
enters the cluster states:

| domain state | param | usage | rejected | time (s) |
|---|---|---|---|---|
| cluster0 GDHS | 0x41000023 | 9511 | 23745 | 13.1 |
| cluster0 PC | 0x41000043 | 135306 | 269140 | 234.6 |
| cluster1 GDHS | 0x41000023 | 66801 | 7628 | 70.5 |
| cluster1 PC | 0x41000043 | 68168 | 5830 | 125.0 |

(run 1 with the SM6115 params: cluster0 GDHS 55 / 109341, PC 0 /
1988132, cluster1 0 entered.) CPU state1 time over the 740 s: cpu0
227 s, cpu1-3 654-659 s, cpu4-7 476-578 s.

**PSCI codes of the refusals** (all 410533 counted in the boot):
- 403166 (98 %) return **0 (SUCCESS)** without powering down: TZ
  aborts the collapse (wakeup pending) and returns, which arm64's
  `cpu_suspend()` turns into -EOPNOTSUPP, so cpuidle counts it as
  rejected. Mostly the cpu-only 0x40000003 state, also cluster states.
  This is the "cpu-only state refused" seen in runs 1-2: not a refusal,
  an early wake. cpu0 has most (336228; its interrupt load, ~21k WFI/s).
- 7367 (2 %) **-3 DENIED**, only for cluster states (both params, both
  clusters): the OSI race where another CPU of the cluster woke between
  genpd's last-man decision and the SMC; the PSCI spec makes TZ deny
  that.
- No -2 INVALID_PARAMETERS and no -1 NOT_SUPPORTED: the params are
  accepted.

Verdict: the downstream composites are right; cluster GDHS and PC work.
Next: drop the DEBUG commit, put `d777862df` in the series, then the
suspend drain measurement (USB unplugged) and rpm-stats (the qcom_stats
debugfs files printed nothing in this run).

**Product image p232a (2026-12-15, <test-unit>).** Product-1215 plus
patch 0083 (idle states, CPU/cluster domains, downstream cluster params),
image `~/doha/mainline/android/p232a-adbkey`, logs
`~/doha/mainline/logs/p232a/` (first boot, pstore only) and
`p232a-2/` (smoke). The first boot's USB failure (host port 1-2, error
-71, also with LineageOS) was the host port, not 0083: on the new port
(bus 1 port 3) the phone enumerated, adb was up 88 s after the boot
command, and the host port log shows no -71 for the whole run. pstore of
the first boot showed boot_completed at 117 s and the bring-up timer
return at 1517 s.
- Idle: all 8 CPUs enter their cpu-sleep state (state1), cluster0/1
  genpds enter S0 (GDHS) and S1 (PC). After a 5 min screen-off (uptime
  ~441 s, USB connected, adb still answering): cluster0 S0 14944 /
  S1 13486 uses (S1 262.7 s), cluster1 S0 7726 / S1 5116 uses (S1
  236.4 s); cpu state1 time 329-372 s per CPU; rejected 1-14 % of
  entries (cpu0 5059 of 37113; mostly early wakes, as in i232c).
- `svc usb setFunctions mtp` gave 18d1:4ee2 and back to adb 18d1:4ee7;
  the sensor service has 7 h/w sensors, 7 running. Wifi not checked
  (`cmd wifi status` printed nothing). No kernel WARNING or BUG in
  dmesg. (dmesg had no psci/cpuidle lines at all; the idle mode is
  shown by the genpd tree and the cpuidle states.)
- Not done: suspend drain with USB unplugged, rpm-stats, other panel
  variants. Return to LineageOS worked, data off, no SIM.

## Notes on the main gaps

**Interconnect.** Nothing in mainline describes SM6125's bus topology;
SM6125 boards get away without it only because the bus clocks stay at the
rate rpmcc hands over. Patches 0016-0025 add an SM6125 driver (topology and
RPM IDs from downstream `trinket-bus.dtsi`, structure from `sm6115.c`), the
NoC nodes and paths for QUP, SDHC, USB, MDSS, GPU and a CPU BWMON. QoS is
not programmed yet. Details, sources and risks: `INTERCONNECT.md`.

**Charger and fuel gauge.** The PMI632 SMB5 charger has our own driver
(patch 0055, #153; charging off by default); the QG fuel gauge has no
driver. Battery level is voltage-based only. The pieces that do exist
(typec, vbus regulator, ADC, LPG, vibrator) are enough for USB role switching
and a battery thermistor reading, so a first boot is possible but a daily
phone is not.

**Touch.** Both panels use SPI touch controllers with vendor-specific
protocols. Mainline has none of them (the FocalTech and Himax drivers are I2C
and for other chips). Without touch the phone is unusable, so this blocks
use immediately after display. Two new drivers ported from the GPL
downstream sources are in our patches since boot 4 (`TOUCH.md`,
`BOOT4.md`), with a board driver that enables the right one; untested on
hardware, and each panel variant needs its own test (the Himax unit is
a borrowed daily-use phone).

**Panels.** DPU and DSI are upstream, but both of doha's panels need a
DRM panel driver. `panel-himax-hx83112a.c` handles one different module; the
FT8719 driver is the EBBG one. The `linux-mdss-dsi-panel-driver-generator`
tool (used for that Himax driver) converts the downstream
`dsi-panel-*.dtsi` init sequences, which is the fast way.

**Modem, Wi-Fi, calls.** All three Q6 subsystems boot on doha: ADSP and
CDSP since boot 6 (`BOOT6.md`), the modem with `rmtfs` and `tqftpserv`
since #150 (`MODEM.md`). Wi-Fi (the WCN3950's WLAN core over ath10k
snoc, firmware in the modem's WLAN PD) registers `wlan0`, scans (#151) and connects (#190) (`WIFI.md`). Calls and mobile data
still need IPA and QMI userspace pieces. Voice audio is a further
step: nothing in mainline carries the modem-to-ADSP voice path
(**guess**; unverified).

**Audio.** The codec is Cirrus, not Qualcomm: `cs48l32` and `cs35l41` have
upstream drivers, but the Motorola sound card machine driver does not. A
mainline card would be a new ASoC machine driver (simple-card or
audio-graph is probably possible for the digital links; **guess**).

**GPU.** Kernel and Mesa support the A610 (`a6xx_catalog.c` has a610 with
zap firmware `a610_zap.mdt`), and `gpucc-sm6125` exists. What is missing is
the DT node and the interconnect. The zap firmware comes from the vendor
partition. Android's gralloc/hwcomposer path (drm_hwcomposer, minigbm) is
outside this survey. (Update 2026-12-05: the DT node, interconnect path and
firmware are done, and Android 17 renders on the A610 with Mesa freedreno;
see the table above and `ANDROID-USERSPACE.md` section 16.)

**CPU frequency and thermal.** Without a cpufreq node the CPUs stay at the
bootloader's operating point; without tsens nodes there are no thermal zones.
Both are small DT/driver tasks but matter for heat and battery.

## Suggested order after first boot

First boot itself needs only the existing upstream pieces: a new
`sm6125-motorola-doha.dts` with the simple-framebuffer, eMMC (SDC1), PM6125
regulators, pon/pwrkey and USB (copy ginkgo, adapted to doha's regulators), and
a serial console.

1. **Storage and USB gadget.** eMMC, PM6125 regulators and PMI632 typec in
   peripheral mode, so adb or a network gadget works. All upstream.
2. **Display.** Enable MDSS/DPU/DSI and add the Tianma FT8719 and Dongshan
   HX83112A panel drivers (generator tool). Until then use simple-framebuffer.
3. **Touch.** Two new SPI drivers, FocalTech first (the test unit has
   it). Written, in tree with the variant selector (boot 4).
4. **Interconnect, GPU, thermal, cpufreq.** Needed together for a smooth
   UI and to avoid overheating. GPU, thermal and cpufreq nodes are done
   (boot 2); the interconnect driver and paths too (boot 3,
   `INTERCONNECT.md`).
5. **Modem remoteproc, then Wi-Fi, Bluetooth and calls.** The modem boots
   (#150, `MODEM.md`) and Wi-Fi connects and works (#151, #190, `WIFI.md`); Bluetooth needed only
   the serdev node (done, #152, `BLUETOOTH.md`).
6. **ADSP and audio**, including the cs48l32/cs35l41 machine driver; speaker
   and headset first, then call audio.
7. **Charger and fuel gauge.** Can move earlier if battery testing becomes
   awkward, since a mainline phone without a gauge is hard to live with.
8. **Later:** Venus (video), CAMSS, the AP-side sensors (the SSC ones
   list over QRTR since #156), haptics, NFC, CDSP,
   suspend/idle tuning.

What blocks a usable phone, in order: touch, charger/gauge, modem/Wi-Fi, audio
(and call audio), then display panels if the framebuffer is not enough.
