# Audio on a mainline kernel for doha (#87)

Sections 1-8: research, 2026-12-01 (#87), not tested on the phone then.
Section 0 has what #155 built and tested, section 9 the Android side
(M8a, #189). Downstream
paths are relative to `~/android/doha-kernel` (branch `lts`, 4.14); mainline
paths are relative to `~/android/doha-mainline-kernel` (7.4-rc5 snapshot,
read only). Claims I could not verify are marked "guess".

## 0. Status (#155)

Ticket #155 (2026-12-05), tested with `fastboot boot` on `<test-unit>`
(XT2019-1 reteu, Tianma panel) only. **Not tested on other variants**:
the DT hardcodes the retail/DVT2 GPIOs (stock dtbo entry 0, which both
of our units select; a unit whose bootloader picks an EVT entry would
need tlmm 123/97 instead), and nobody has tried an XT2019-2 or the Himax
unit `<himax-unit>`. A unit with a real CS48L32 should work too (the
driver's own ID), but none has been seen. Research notes: `~/doha/mainline/m5-orchestration/research/155-audio*.md`.

Speaker playback confirmed by ear by the owner on 2026-12-05
(`boot-audio-155g.img`, `<test-unit>`).

**Phase 1, the chips probe: done.** Patches 0045 (cs48l32 accepts the
CS48L31 ID) and 0046 (doha DT: regulators, i2c3 amplifiers, spi8 codec).
Run `audio155b` (log `~/doha/mainline/logs/hw/audio155b-acm.txt`):

```
cs35l41 0-0040: Subsystem ID: doha
cs35l41 0-0040: Cirrus Logic CS35L41 (35a40), Revision: B0
cs35l41 0-0041: Subsystem ID: doha
cs35l41 0-0041: Cirrus Logic CS35L41 (35a40), Revision: B0
cs48l32 spi1.0: CS48L31 revision A0 OTP4
```

No audio errors in the log. (i2c3 is the first I2C adapter in this DT, so
the amps are `0-0040`/`0-0041`; spi8 is `spi1`.)

- **The codec is a CS48L31**, not a CS48L32: the first run
  (`audio155a`) stopped at `Unknown device ID: 0x48a31`. Cirrus'
  downstream tacna MFD driver (`drivers/mfd/tacna-core.c:796`) treats
  the CS48L31 ID exactly like the CS48L32 (same patch, same child
  devices), so patch 0045 adds the ID to the mainline driver.
- Power: tlmm 125 ("1.2 V enable") and PM6125 GPIO6 ("BOB enable") are
  fixed regulators (`codec_1p2` behind S6 for VDD_A/VDD_D, `codec_bob`
  always on). S6 is fixed at 1.2 V in the DT, because the mainline codec
  driver sets no voltage and S6's default is 936 mV.
- The mainline cs48l32 driver always selects MCLK1 as the 32 kHz clock
  source (`cs48l32_configure_clk32k`); downstream used SYSCLK
  (`cirrus,clk32k-src = <3>`). Not needed to probe; see phase 2.
- Kernel config (`config-doha.fragment`): `SOUND`, `SND`, `SND_SOC`,
  `SND_SOC_CS35L41_I2C`, `SND_SOC_CS48L32` and `I2C_QCOM_GENI` built in
  (the test initramfs has no modules).
- The test init's report 1 has an `audio log:` section (kernel lines
  about the codec, amps, APR and ASoC) and lists the bound devices and
  `/proc/asound/cards`.

**Phase 2, speaker playback from the test init: done** (run `audio155f`,
log `~/doha/mainline/logs/hw/audio155f-acm.txt`, 2026-12-05; repeated
after the review fixes as `audio155g`, same results, no ASoC errors,
and the MI2S bit clock now stops and restarts between the two streams).
Patches:

| Patch | What |
|---|---|
| 0047 | `sm6125.dtsi`: the ADSP's `apr` node (q6core, q6afe + DAIs + clocks, q6asm MM1-3, q6adm routing), copied from `sm6115.dtsi`; q6asm SID 0x41 (downstream `msm_audio_ion` on trinket) |
| 0048 | binding: `motorola,doha-sndcard` in `qcom,sm8250.yaml` |
| 0049 | machine driver `sound/soc/qcom/motorola-doha.c` (`SND_SOC_MOTOROLA_DOHA`) |
| 0050 | doha DT: sound card (MM1, MM2, primary MI2S RX on SD0 and TX on SD1 to the codec's ASP1, codec-to-codec link ASP2 to the speaker amp), MI2S pins gpio113-116 |

The ADSP firmware answers APR: services 3 (core), 4 (AFE), 7 (ASM) and
8 (ADM) register a few seconds after `remoteproc adsp is now up`, and the
card `Motorola-doha` appears (`MultiMedia1`, `MultiMedia2`). No q6afe/q6asm
patch was needed.

How the machine driver clocks it (values from the downstream
`sm6150.c`): the AFE port is the MI2S clock provider, 48 kHz 2 x 16 bit
(1.536 MHz BCLK). The codec has no MCLK, so a supply widget on `ASP1
Playback`/`ASP1 Capture` (`FLL1 from ASP1`, subsequence -1, i.e. before
SYSCLK) starts FLL1 from ASP1 BCLK at 49.152 MHz once the AFE port runs
(`.prepare` comes before the DAPM stream event) and stops it after;
SYSCLK is 98.304 MHz from FLL1. ASP2 to the amp is a codec-to-codec link
(`c2c_params` 48 kHz 2 x 16 bit, I2S, codec is clock provider); the amp's
PLL takes the 1.536 MHz SCLK; the speaker amp plays the right slot as on
stock (`cirrus,right-channel-amp`).

What the hardware reported during the test (no one listening):

- Mixer: `PRI_MI2S_RX Audio Mixer MultiMedia1` = 1, `ASP2TX1 Input 1` =
  ASP1RX1, `ASP2TX2 Input 1` = ASP1RX2, `SPK PCM Source` = ASP, `SPK
  Digital PCM Volume` 817 (0 dB), `SPK Analog PCM Volume` 10 (10.5 dB).
  Tone: 3 x 0.8 s of 1 kHz at -20 dBFS (`mainline/userspace/tone.py`),
  so (estimate, assuming about 1 V peak full scale at 0 dB amp gain)
  some 0.3 V peak at the speaker: quiet, well below its limits. The
  amp's protection firmware isn't loaded (see "Not done yet"), hence the
  low level.
- DAPM while playing, the whole chain on: `MM_DL1`, `MultiMedia1
  Playback`, `PRI_MI2S_RX Audio Mixer`, `PRI_MI2S_RX`, `Primary MI2S
  Playback`, `FLL1 from ASP1`, `SYSCLK`, `ASP1 Playback`, `ASP1RX1/2`,
  `ASP2TX1/2 Input 1`, `ASP2TX1/2 Mixer`, `ASP2TX1/2`, `ASP2 Capture`,
  `SPK AMP Playback`, `SPK ASPRX1`, `SPK PCM Source`, `SPK CLASS H`, `SPK
  Main AMP`, `SPK SPK`.
- No FLL lock timeout from the codec, no ASoC/q6 error. tinyplay:
  `Played 691200 bytes. Remains 0 bytes.`, exit 0.
- Speaker amp registers (read over I2C while playing): PWR_CTRL1 =
  0x1 (global enable), PWR_CTRL2 = 0x21 (amp on, boost on), SP_ENABLES
  = 0x10000 (ASPRX1), IRQ1_STATUS3 bit 1 = PLL locked, IRQ1_STATUS1 has
  none of the error bits (amp short, over-temperature error/warning,
  boost short/UVP/OVP). Back to 0 after the stream.
- **The amp's own monitors carry the tone.** Its current (IMON) and
  voltage (VMON) sense ADCs, routed back (amp ASP TX1/TX2 -> codec ASP2
  RX -> ASP1 TX -> MI2S TX -> MultiMedia2, recorded with tinycap while
  the tone plays), give per 100 ms: IMON rms
  `428 515 515 515 515 515 515 515 108 5 5 6 428 515 ...`, VMON
  `648 779 ... 165 10 10 10 ...`: 0.8 s on, 0.4 s off, exactly the beep
  pattern, and 72% of the energy at 1 kHz (a gated tone puts about its
  duty cycle in that one bin: 0.8 s of every 1.2 s is 67%, and the 3 s
  capture window happens to hold 22 of 30 "on" blocks, 73%; noise would
  give ~0%). So current at 1 kHz
  really flows through the speaker. Raw counts, not calibrated to amps
  or volts.

**What the owner should hear**, to confirm by ear: `fastboot boot` of a
test image built by `mainline/build.sh` (e.g. `NAME=boot-audio-155f
FW_MODEM=0 mainline/build.sh all`), then about 45-50 s after the
`fastboot boot` command (35 s of kernel uptime) three short quiet 1 kHz
beeps from the bottom loudspeaker, and 5 s later the same three beeps
again (the loopback run). Nothing from the earpiece (its amp isn't in the
card yet). `doha.noaudio` on the command line skips the test.

Test-init support (`mainline/initramfs/init.c`, step 3b): waits for
`/dev/snd/pcmC0D0p`, sets the mixer with tinymix, plays with tinyplay,
lists the DAPM widgets that are on (`/sys/kernel/debug/asoc/Motorola-doha/*/dapm`),
reads the speaker amp's registers with `I2C_RDWR` on `/dev/i2c-0`
(`CONFIG_I2C_CHARDEV`; doesn't disturb the bound driver), then does the
IMON/VMON loopback and analyses it (rms per 100 ms, Goertzel at 1 kHz).
tinyalsa (pinned `a7cd26a`, built static without plugins) comes from
`mainline/userspace/build-userspace.sh`. q6asm wants periods of a
multiple of 480 frames (`snd_pcm_hw_constraint_step`): tinycap's default
1024 fails with `cannot set hw params: Invalid argument`, so it runs with
`-p 960 -n 4`.

Not done yet (ticket steps 2b and 3):

- Earpiece: add `<&cs35l41_rcv 0>` to the codec-to-codec link (it plays
  the left slot) with a pin switch or mixer so it isn't always on with
  the speaker.
- Amp protection firmware: the stock `cs35l41-dsp1-prot.wmfw` and the
  `-spk-prot.bin`/`-rcv-prot.bin` tunings would be installed as
  `cirrus/cs35l41-dsp1-spk-prot-doha.wmfw` and
  `cirrus/cs35l41-dsp1-spk-prot-doha-{spk,rcv}.bin` (section 2.1 names,
  `wm_adsp` naming in the research notes) and selected with `SPK PCM
  Source` = DSP. Untried; until it runs, keep volumes low.
- 32 kHz clock: the mainline cs48l32 driver selects MCLK1 (absent here)
  as the 32k source; downstream used SYSCLK. Playback doesn't need it;
  jack detect and DSP timers might.
- Microphones: their signal goes to the WCD937x, not to the CS48L31
  (section 2.2, corrected in #189), so they need the WCD937x on
  SoundWire and the LPASS macros, like the headset; call audio
  (section 5).
- Android: done for the speaker in #189 (section 9): the example HAL
  plays and records on this card. The Android kernel gets the same
  drivers built in through `config-doha.fragment`.

## 1. Summary

- doha has a split audio design: the SoC ADSP (APR, q6afe) feeds the
  **primary MI2S** port to a Cirrus **CS48L32** DSP codec (SPI). The CS48L32
  feeds two **CS35L41** smart amps (I2C 0x40 = receiver/earpiece, 0x41 =
  speaker) over its ASP2 port. Headphones and the headset mic go through the
  Qualcomm internal path: LPASS `rx_macro`/`tx_macro` plus a **WCD937x
  ("rouleur") on SoundWire**.
- Mainline has almost every driver: q6afe/q6asm/q6adm (APR kind, already
  used by `sm6115.dtsi`), `lpass-rx/tx/va-macro` (with `sm6115` compatibles),
  `wcd937x`, `cs35l41`, `cs48l32`, and a generic card driver `sm8250.c`.
- Missing: the ADSP boot (see `sm6125-adsp.md`), the SM6125 audio DT, a
  machine driver (or a generic-card extension) for the **codec-to-codec**
  CS48L32 to CS35L41 chain, and anything for voice calls.
- Speaker and earpiece playback is the realistic first goal. Voice call
  audio has no upstream support (section 5).

## 2. Hardware, from the downstream kernel

### 2.1 Chips and buses

All in `arch/arm64/boot/dts/qcom/trinket-doha-audio-overlay.dtsi`:

| Chip | Bus | Pins and supplies | Line |
|---|---|---|---|
| cs35l41 "rcv" (earpiece) | `qupv3_se3_i2c`, addr 0x40 | reset tlmm 123 (EVT; **tlmm 67 on retail**, see below), irq tlmm 100, VA/VP = pm6125_l9 | :236-289 |
| cs35l41 "spk" (loudspeaker, `cirrus,right-channel-amp`) | same bus, addr 0x41 | reset tlmm 119, irq tlmm 101 | :290-339 |
| cs48l32 (really a CS48L31, see section 0) | `qupv3_se8_spi` chip select 0, 20 MHz | reset tlmm 117, irq tlmm 97 on EVT boards, **tlmm 123 on DVT2 and retail** (`trinket-doha-dvt2-overlay.dts:51`), BOB enable pm6125 gpio6, 1.2 V enable tlmm 125, MCLK from pm6125 gpio5 (`tacna_mclk`, EVT1 only: retail has no MCLK), supplies pm6125_s6 / l9 | :341-433 |

`qupv3_se3_i2c` is also used by the sensor and NFC overlays, so the i2c bus
is shared. Mainline `sm6125.dtsi` already has `i2c3` (`:965`) and `spi8`
(`:1143`) (guess: same QUP engines as downstream se3 and se8).

Reset lines differ per board revision: DVT2 moves the rcv reset to tlmm 67 and
the cs48l32 irq to tlmm 123 (`trinket-doha-dvt2-overlay.dts:51-57`). Retail
units use these DVT2 values: the stock `dtbo.img` has three entries (0 = DVT2,
1 = EVT1, 2 = EVT2) and every boot log of both our units has
`androidboot.dtbo_idx=0` (`androidboot.hwrev=0xC000`). So tlmm 123 is the
codec IRQ on retail phones, not an old-board value (the first version of
this table had it backwards). The PM6125 clock divider (MCLK) is disabled in
entry 0; only EVT1 uses it.

Firmware names the DT asks for (all exist in a build, `vendor/firmware/`,
sizes in bytes): `cs35l41-dsp1-prot.wmfw` (32876), `cs35l41-dsp1-diag.wmfw`
(31360), `cs35l41-dsp1-{spk,rcv}-prot.bin` (4260 each),
`cs35l41-dsp1-{spk,rcv}-cali.bin` (1020 each), `cs48l32-dsp1-aox.wmfw`
(154532; "always on" DSP, used for voice trigger and mic processing). The
copies are in `~/android/doha-24.0/out/target/product/amogus_doha/vendor/firmware/`
and come from the stock vendor image (guess). The fast-switch text files
(`spk_fast_switch1.txt`, ...) are downstream-only Cirrus features.

### 2.2 Audio paths

Primary MI2S carries one RX data line and two TX lines (`dai_mi2s0`,
`trinket-doha-audio-overlay.dtsi:446-450`, pins gpio113-116 as
`pri_mi2s` at :113-181). Downstream dai links
(`techpack/audio/asoc/sm6150.c`):

- `msm_tacna_be_dai_links` (`:8339-8403`): `PRI_MI2S_RX`/`TX` from
  `msm-dai-q6-mi2s.0` to `cs48l32-asp1`; the codec-to-codec links
  `CODEC-AMP-RCV` and `CODEC-AMP-SPK` from `cs48l32-asp2` to each
  `cs35l41-pcm`, I2S, CBS_CFS (the CS48L32 is the clock master towards the
  amps).
- Selected when `cirrus,tacna-dev > 0` and `cirrus,prince-max-devs == 2`
  (`:8861-8866`); doha sets both (`trinket-doha-audio-overlay.dtsi:640-645`).
  A second layout, `msm_2prince_be_dai_links` (`:8416-8450`), wires the two
  amps straight to the MI2S port: used by boards without a CS48L32.
- Clocking: the CS48L32 FLL is fed from ASP1 BCLK while playing
  (`msm_mclk_event`, `:4015-4050`), otherwise from MCLK1. The BCLK is
  1.536 MHz (`Q6AFE_LPASS_IBIT_CLK_1_P536_MHZ`, `:6139-6192`), i.e. 48 kHz,
  2 slots x 16 bit.
- Mixer paths (`etc/audio/sku_doha/mixer_paths.xml` in the vendor image):
  speaker sets `ASP2TX1/2 Input 1 = ASP1RX1/2` and `SPK PCM Source = DSP`
  (`:967-985`); handset (earpiece) sets `RCV PCM Source = ASP`,
  `ASP2TX1 Input 1 = ASP1RX1` (`:998-1003`). So speaker and earpiece are
  the amps, routed by the CS48L32 matrix.
- Headphones: `RX_MACRO RX0/RX1 MUX = AIF1_PB`, `RX_CDC_DMA_RX_0`,
  `HPHL_RDAC` (`:1010-1024`): the Qualcomm macro + WCD937x path
  (`trinket-audio-overlay.dtsi:150-165` has `wcd937x_codec` with rx/tx SWR
  slaves, included through `trinket-moto-common-overlay-base.dtsi:18`).
  `amic2` (headset mic) uses the WCD ADC2 (`:940`).
- Mics (corrected 2026-12-05, #189; the first version of this bullet
  put them on the CS48L32 inputs and MI2S TX, which is wrong): the
  built-in mics are **biased by the Cirrus codec but recorded by the
  WCD937x**. Stock `mixer_paths.xml:931-957`: `amic1` (`handset-mic`,
  the main/bottom mic by name) turns on `Tacana BIAS1A` and records
  through the WCD's ADC1 (`TX SMIC MUX0` = ADC0, `ADC1_MIXER Switch`,
  `TX_AIF1_CAP Mixer DEC0`, `TX_CDC_DMA_TX_3 Channels` = One);
  `amic3` (`speaker-mic`, the second mic) turns on `Tacana BIAS1B` and
  records on WCD ADC2 (`ADC2 MUX` = INP3); `amic2` (headset mic) is WCD
  ADC2 INP2 with the WCD's own MIC BIAS2. The `IN1LP_1`/`IN1RP_1`
  routes in the doha overlay (`:629-640`) only tie the Cirrus
  MICBIAS1A/1B outputs to those pin names; no stock path records from
  the CS48L31's inputs (guess: on doha the CS48L31 only biases the two
  built-in mics). So the built-in mics reach the ADSP over SoundWire and
  `TX_CODEC_DMA_TX_3`, never over MI2S TX, and need a DAPM link from the
  WCD's AMIC1/AMIC3 to the Cirrus MICBIAS1A/1B. Which mic is physically
  bottom or top is by the stock names only. Research notes:
  `~/doha/mainline/m5-orchestration/research/m8b-wcd937x.md`.
- Unused on doha: WSA macro and SWR, DMIC GPIOs, slimbus, all other MI2S.
  `qcom,wcn-btfm` is set (Bluetooth audio over a q6afe port; separate topic).
- `msm-cirrus-playback` (`:649-656`, AFE port 0x1000) is a Cirrus
  downstream kernel module that pushes tuning through the ADSP; no mainline
  equivalent is needed for plain playback.

### 2.3 Downstream driver stack

- Machine driver: a Motorola fork inside Qualcomm's `sm6150.c`
  (`techpack/audio/asoc/sm6150.c`, 10092 lines), compatible
  `qcom,sm6150-moto-asoc-snd` (`:8792`). Model name
  `trinket-moto-doha-card`.
- CS48L32 is driven by Cirrus's old out-of-tree "tacna" stack
  (`drivers/mfd/tacna-*.c`, `sound/soc/codecs/tacna.c`, `cs48l32.c`,
  `CONFIG_MFD_TACNA`, `amogus_doha_defconfig:2857`). Mainline's cs48l32 is a
  rewrite with a different DT binding; downstream DT cannot be reused.
- ADSP side: Qualcomm techpack (`techpack/audio/dsp`, `q6afe.c`, `q6asm.c`,
  `q6core.c`, plus `q6voice`-style `msm-pcm-voice`), APR over `q6core-audio`.

## 3. Mainline status

| Piece | Status | Notes |
|---|---|---|
| APR + q6core/q6afe/q6asm/q6adm | Present | `drivers/soc/qcom/apr.c`, `sound/soc/qcom/qdsp6/`. `sm6115.dtsi:2799-2870` already has `apr { compatible = "qcom,apr-v2"; qcom,glink-channels = "apr_audio_svc"; }` with q6core, q6afe (+dais, clocks), q6asm (+dais), q6adm (+routing). SM6125 firmware is the same older APR generation as downstream (`qcom,q6core-audio`, `trinket-audio.dtsi:34`), so the SM6115 nodes are the template (guess, because the ADSP firmware is untested). q6apm/AudioReach (GPR) is for newer SoCs; do not use it here. |
| LPASS macros | Present | `lpass-rx-macro.c:3941`, `lpass-tx-macro.c:2491` (`lpass_ver_10_sm6115`), `lpass-va-macro.c:1773` have `qcom,sm6115-lpass-*` compatibles. SM6125 downstream macro addresses: rx 0x0a440000, tx 0x0a460000 (`trinket-audio-overlay.dtsi`), wsa 0x0a480000 (unused). `sm6115.dtsi` has only `lpass_tlmm` (0x0a7c0000) so far; the macro and SWR nodes are not in mainline for any 6115/6125 board (guess, I did not check every sm6115 DTS). SM6115's LPASS is "version 1.0", the same family as trinket (guess). |
| WCD937x | Present | `wcd937x.c`, `wcd937x-sdw.c`. Needs reset gpio, `vdd-*` supplies (pm6125_l9 downstream via `cdc-vdd-ldo-rxtx`), and SoundWire master nodes under the macros. |
| cs35l41 | Present | `cs35l41.c`, `-i2c.c`, `-spi.c`, `cs35l41-lib.c`. DT binding `cirrus,cs35l41.yaml`: boost values, `cirrus,asp-sdout-hiz`, gpio config, `reset-gpios`, `VA/VP-supply`. The downstream `cirrus,fast-switch`, `cirrus,full-name`, `adsps {}` firmware nodes do not exist; DSP firmware is loaded by name from `/lib/firmware/cirrus/` through the ALSA control path (`cs_dsp` / `wm_adsp`), guess for the exact file naming (`cs35l41-dsp1-spk-prot.wmfw` style, plus a `.bin` per speaker with `cirrus,subsystem-id`). Without firmware the amp plays as a plain class-D amp (no speaker protection, so keep the volume low; risk of damaging the speaker at high level). |
| cs48l32 | Present | `sound/soc/codecs/cs48l32.c` (4067: `cirrus,cs48l32`). Posted by Richard Fitzgerald as v1-v4 in April 2025 ([v4 cover](https://lkml.iu.edu/hypermail/linux/kernel/2504.1/11997.html), [patchwork v3](https://patchwork.kernel.org/project/alsa-devel/cover/20250414085035.12469-1-rf@opensource.cirrus.com)), applied by Mark Brown as [e2bcbf99d045](https://code.amethyst.name/public-mirrors/linux/commit/e2bcbf99d045) (driver) and ac03495d7359 (binding). Merge window release: guess 6.16 (not verified). SPI only, depends on `SND_SOC_WM_ADSP`. DAIs: `cs48l32-asp1`, `cs48l32-asp2`, trace, voicectrl (`:3332-3411`). Binding `cirrus,cs48l32.yaml`: `reset-gpios`, interrupts, `vdd-a/d/io/cp`, clocks, `cirrus,in-type`, `cirrus,pdm-sup`. It declares IN1/IN2 analog and PDM inputs, no headphone output; it also exposes no SPI-visible board-specific regulator names that match downstream (`micvdd`, `MICBIAS1A` overlay nodes become binding properties). Mainline merged the codec **without** the older MFD/pinctrl series from Nov 2022 ([MFD v1](https://lkml.rescloud.iu.edu/2211.2/01060.html)); the ASP pin function config is therefore handled inside the codec, not by `tacna-pinctrl` (guess, check the binding before writing DT). |
| Generic qcom card | Present | `sound/soc/qcom/sm8250.c`: uses `qcom_snd_parse_of()` (`common.c`) to build dai links from DT `*-dai-link` nodes with `cpu`, `codec` and `platform` sub-nodes, and has compatibles for `qrb4210-rb2-sndcard` (SM4250, `data = "sm4250"`, `:230`), `qrb2210-sndcard`, `sdm660-sndcard`, `fairphone,fp4-sndcard` and `motorola,dubai-sndcard` (`:226-233`). RB2 DT (`qrb4210-rb2.dts:109-151`) is the in-tree example of a q6afe-based SM6115-family card (`SECONDARY_MI2S_RX` to the lt9611 HDMI bridge, `qcom,sd-lines` in `&q6afedai`). `sm8250_snd_startup` (`:30-85`) sets MI2S BCLK 1.536 MHz and codec CBC_CFC format for `PRIMARY_MI2S_RX`, which matches doha's primary MI2S settings except that the codec is the CS48L32, not a final amp. |
| Voice call | **Absent** | See section 5. |

Not found in mainline: any machine driver that links a q6afe MI2S port to a
CS48L32, and any board using CS48L32 at all (`grep cs48l32 arch/arm64/boot/dts`
returns nothing outside our own doha DTS, guess for "outside").

## 4. Plan

Steps in order. Effort: S = hours, M = a day or two, L = week or more.
Risk: how likely it is to stall.

1. **Get the ADSP running** (`sm6125-adsp.md`; M, medium). Everything
   below depends on `remoteproc_adsp` booting `adsp.mbn` from the stock
   firmware, `apr` over glink, and PDR (`msm/adsp/audio_pd`). Check
   `qcom,protection-domain` in the sm6115 q6afe nodes: it needs the pd-mapper
   service in userspace (`pd-mapper` or in-kernel `qcom_pd_mapper`).
2. **Add the q6 audio nodes to `sm6125.dtsi`**: copy the `apr` subnode from
   `sm6115.dtsi:2799-2870` into the SM6125 `remoteproc_adsp` `glink-edge`.
   Add `&q6afedai` `dai@16` (`PRIMARY_MI2S_RX`) and `PRIMARY_MI2S_TX` with
   `qcom,sd-lines` (RX 1 line, TX 2 lines: downstream
   `qcom,msm-mi2s-rx-lines = <1>`, `tx-lines = <2>`, bitmask style, guess
   which numbering `qcom,sd-lines` uses: RB2 uses `<0>` for one line, so
   RX line 0, TX lines 0 and 1 = `<0 1>`) (S, low).
3. **Pin config**: the four MI2S pins (gpio113-116) as `pri_mi2s`
   functions in `sm6125.dtsi` or the doha DTS. Also tlmm 125 (CS48L32 1.2 V
   enable), pm6125 gpio5 (MCLK, `func1`) and gpio6 (BOB enable), reset and
   irq gpios (S, low). The mainline CS48L32 driver takes `reset-gpios` and
   one regulator per supply; model the 1.2 V enable and BOB enable as
   `regulator-fixed` nodes feeding `vdd-d`/`vdd-cp` (guess).
4. **CS48L32 + CS35L41 DT nodes on spi8/i2c3** (S, low). Test with just
   `i2cdetect`-style probing: both amps answer at 0x40/0x41, the CS48L32
   reads its device id. Needs the chips powered (steps 3) and the reset
   lines right per board revision. Fully testable from an initramfs
   without the ADSP (probe only, `dmesg`, `/sys/kernel/debug/regmap`).
5. **Machine driver** (L, medium-high). Options:
   - (a) **Extend `sm8250.c` with a new compatible** (`motorola,doha-sndcard`)
     and use DT dai-links. The codec-to-codec links (`cs48l32-asp2` to
     `cs35l41-pcm`) are ordinary dai-links with no CPU in the ADSP, which
     `qcom_snd_parse_of()` builds as long as the `cpu` node is a plain
     codec dai phandle and `link->no_pcm` is not set. `sm8250_add_be_ops()`
     (`:136-148`) would force the qcom BE ops onto every `no_pcm` link, so
     the codec-to-codec links need no_pcm unset or a small patch that skips
     links without a q6 cpu dai (guess; read `common.c` first). Extra code
     needed: (1) CBP_CFP format on the CS48L32 ASP2 side towards the amps
     (DT `dai-format = "i2s"`, `bitclock-master`/`frame-master`
     properties are supported by simple-card helpers; check
     `qcom_snd_parse_of`); (2) the FLL/sysclk set-up from the downstream
     `msm_mclk_event`: BCLK in, `FLL1` locked to ASP1 BCLK (the codec needs
     `snd_soc_dai_set_sysclk`/`set_pll` calls that no DT can express).
   - (b) **New small driver** `sound/soc/qcom/sm6125-doha.c`
     (about 300 lines): copy `sm8250.c`, hardcode three links
     (PRIMARY_MI2S_RX/TX to cs48l32-asp1; cs48l32-asp2 to each amp; macro
     CDC_DMA links later), do the FLL set-up in `hw_params`. Easiest to
     get right; harder to upstream (Linaro reviewers prefer a compatible
     in `sm8250.c`, see dubai and fp4 precedents).
   - Recommendation: (b) as the first working version in our tree, then
     decide whether to fold it into `sm8250.c`.
6. **Playback test** (M, medium). `tinyplay`/`aplay` a 48 kHz stereo wav
   through `MultiMedia1` to `PRI_MI2S_RX` with mixer settings equal to the
   downstream `speaker` path (`ASP2TX1 Input 1 = ASP1RX1` etc.). First
   without DSP firmware on the amps; then load the Cirrus protection
   `.wmfw`/`.bin` from the phone (copy to `/lib/firmware/cirrus/`, guess for
   the path). Keep volume low until the protection firmware runs. This is
   the first sound, and the main sign the clocks are right.
7. **Earpiece** (S after 6): same card, `RCV` amp, mixer path `handset`.
8. **Headphones and headset mic via WCD937x** (L, high). Needs
   `rx_macro`, `tx_macro`, `va_macro` (maybe unused), two SoundWire masters
   under the macros, the `wcd937x` node with reset gpio and `vdd-*` supplies
   (`cdc-vdd-ldo-rxtx`: pm6125 L9 per downstream, but L9 also feeds the
   CS35L41 and CS48L32 I/O: shared rail, check), the clock framework for
   LPASS macro core clocks (`clock_audio_tx_1`/`rx_1` downstream; mainline
   uses `q6afecc` `LPASS_CLK_ID_*` and `lpass-macro-common`), MBHC jack
   detect (the WCD937x driver supports it, plus `qcom,msm-mbhc-hphl-swh`
   style properties in DT) and `RX_CODEC_DMA_RX_0` / `TX_CODEC_DMA_TX_3`
   links in the card (`sm8250.c` already knows `RX_CODEC_DMA_RX_0`,
   `:42`). Unknown: no mainline SM6115/SM6125 board has done this, so
   macro-address/clock/IRQ values come from the downstream DT only
   (`trinket-audio-overlay.dtsi:12-110`, guess about whether SM6115's
   values differ).
9. **Microphones** (M, high; corrected in #189, see section 2.2): the
   built-in mics are recorded by the WCD937x (ADC1 for amic1, ADC2 INP3
   for amic3) and reach the ADSP over SoundWire, the TX macro and
   `TX_CODEC_DMA_TX_3`; their bias comes from the CS48L31's MICBIAS1A/1B.
   So they need step 8's WCD937x, TX macro and SoundWire TX master plus
   a DAPM link to the Cirrus bias, not `PRI_MI2S_TX` (that port only
   carries what the CS48L31's ASP1 sends, e.g. the amps' IMON/VMON).
   Planned for M8b (`research/m8b-wcd937x.md` in the orchestration notes).
10. **Voice call audio**: section 5.
11. **Bluetooth SCO/A2DP audio** (separate; WCN3680 via q6afe
    `SLIMBUS`/`PCM` BT ports downstream `qcom,wcn-btfm`): out of scope here.

### DT nodes needed, in short

- `sm6125.dtsi`: `apr` under ADSP `glink-edge` (q6core, q6afe+dais+clocks,
  q6asm+dais, q6adm+routing), SM6125 LPASS macros and SWR masters (later),
  MI2S pinctrl states, `lpass_tlmm` if the macros use LPI pins.
- `sm6125-motorola-doha.dts`: `&q6afedai` primary MI2S lines, `i2c3` with two
  `cirrus,cs35l41` nodes, `spi8` with `cirrus,cs48l32`, the regulators/gpios
  above, `sound` card with dai-links, later `wcd937x`.
- Firmware to ship (userspace, not in the kernel): ADSP firmware
  (`adsp.mbn` + split files, `sm6125-adsp.md`), the `cs35l41`/`cs48l32`
  `.wmfw`/`.bin` files listed in 2.1, ADSP audio calibration (`acdbdata`,
  `vendor/etc/acdbdata`; downstream userspace loads it through the APR
  `audio_cal` interface; with q6adm/q6afe mainline there is no calibration
  path, so levels and EQ will be flat, guess).

### Userspace

- Mainline has ALSA UCM2 for qcom cards (`alsa-ucm-conf`:
  `Qualcomm/sm8250`, `Qualcomm/sdm845`), but Android's audio HAL does not
  use UCM. For Android use the AIDL audio HAL with tinyalsa and a
  hand-written mixer-path XML (`ANDROID-USERSPACE.md` section 5). The
  downstream `sku_doha/mixer_paths.xml` names (`ASP2TX1 Input 1`, etc.)
  are Cirrus tacna names; the mainline cs48l32 control names differ (check
  `amixer -c0 contents` on a live card, guess). `audio_platform_info.xml`
  (backend IDs, ACDB ids) is irrelevant.
- For a plain Linux test image (postmarketOS style), write a small UCM2
  profile `Motorola/doha` once step 6 works.

## 5. Call audio

Downstream voice goes through the ADSP voice service: `msm-pcm-voice`
(`sm6150.c:6282`, `MSM_FRONTEND_DAI_VOICEMMODE1/2`) and Qualcomm's
`q6voice.c` talk APR to the ADSP voice services (MVM, CVP, CVS). The modem
(MPSS) hands PCM to the ADSP internally; the AP only has to start the voice
session, route it to the codec backend (`PRI_MI2S_RX/TX` here) and set
mute/gain.

Mainline status:

- `sound/soc/qcom/qdsp6/` has no voice service: no q6mvm/q6cvp/q6cvs.
  `audioreach.h:472` has an `APM_SUB_GRAPH_SID_AUDIO_VOICE_CALL` constant
  for AudioReach, but that is not usable on this APR ADSP.
- Out-of-tree work exists: Stephan Gerhold and the msm8916-mainline /
  sdm670-mainline people carry a `q6voice` series (q6mvm, q6cvp, q6cvs,
  voice DAI with rx/tx port controls, TDM later), see the
  [sdm670 v6.12.3](https://gitlab.com/sdm670-mainline/linux/-/tags/sdm670-v6.12.3)
  and [v6.16.3](https://gitlab.com/sdm670-mainline/linux/-/tags/sdm670-v6.16.3)
  trees, and the user-space helper [q6voiced](https://gitlab.postmarketos.org/a-wai/q6voiced).
  The original apq8016 motivation thread is
  [lore](https://lore.kernel.org/linux-arm-msm/YaozGfiaL2RjeY9W@gerhold.net/T/).
  I found no upstream submission and no merged version (checked via web
  search only, guess that it is still out of tree in Dec 2026).
- Realistic path: backport those q6voice patches onto the SM6125 tree (they
  target the same APR/q6afe API generation as SM6115, so the effort is
  mostly rebasing, M-L), then add a `q6voiced`-style daemon in the Android
  userspace to start the voice stream when the RIL signals a call. Their
  cost: also needs the modem to run (separate item: IPA/QMI/RIL, see
  `ANDROID-USERSPACE.md` section 6), so calls are the last milestone anyway.
  Without q6voice, you get no call audio at all on this phone (the audio does
  not appear on any AP-visible port; the PCM stays inside the ADSP/MPSS).
  Data and VoLTE would still need the same voice path for IMS audio (IMS
  media runs through the same ADSP voice services on Qualcomm; guess).

## 6. What can be tested without risk

Nothing below touches the phone's persistent state.

- Build-only: new DT passes `dtbs_check` against the cs35l41, cs48l32,
  q6afe/q6asm/q6adm and lpass-macro bindings (host only).
- `fastboot boot` of the mainline image (RAM only) once the ADSP boots:
  check `dmesg` for APR `q6core` service registration, `aplay -l` for the
  card, `i2c`/`spi` probe results for the amps and CS48L32. A bad CS48L32
  or amp power-up cannot brick (supplies and resets are only toggled), but
  the speaker amp with a wrong clock or without protection firmware can
  overdrive the speaker; keep the PCM gain low, no loud sine sweeps, and use
  the earpiece (`RCV`) path first (guess that it is the lower-risk path).
- Keep the stock Android 17 build as the default boot: all of the above is
  RAM-only boot tests.

## 7. Risks, ranked

1. ADSP does not boot or APR never comes up (blocks everything).
2. Codec-to-codec clocking: CS48L32 FLL and ASP master/slave settings are not
   expressible in DT; one wrong value and the amps stay silent with no error.
   Mitigation: read downstream `sm6150.c:4015-4050` and `:6139-6192` and
   copy the exact values (48 kHz, 16 bit, 2 slots, 1.536 MHz BCLK).
3. Amp protection firmware: without the `.wmfw`/`.bin` the speaker amp runs
   unprotected; with wrong tuning (guess) it can also be wrong. Use the
   files from the stock image only.
4. WCD937x on SM6125 has no mainline precedent (macros, SWR, MBHC).
5. No voice call audio without a q6voice port.
6. The headset jack and mic split between CS48L32 and WCD937x is guessed
   from the Android mixer XML only. Next check: dump the `dtbo.img` stock DT
   and the stock `mixer_paths.xml` of a retail unit; do not use the phone.

## 8. First concrete step

Step 4, host-only: write the doha DTS nodes (`i2c3` with two `cirrus,cs35l41`
nodes, `spi8` with `cirrus,cs48l32`, power regulators and pin states) in the
mainline tree and run `make dtbs_check` against the Cirrus bindings. It needs
no ADSP and gives the first probe test (`dmesg` on a `fastboot boot` image)
independent of the remoteproc work in `sm6125-adsp.md`.

## 9. Android: the example HAL on the card (M8a, #189)

The mainline Android product (`mainline/android/`,
`ANDROID-USERSPACE.md` section 20) plays and records through the
framework on the card from section 0. Kernel unchanged: the #155
drivers are already built in through `config-doha.fragment`.

Tested 2026-12-05 on `<test-unit>` (XT2019-1 reteu, Tianma panel) only,
unattended: `test-boot.sh run ~/doha/mainline/android/m8a-189b-adbkey
m8a-189b-run1 super`, then after `sys.boot_completed` `test-boot.sh
audio m8a-189b-run1` (runs `audio-check.sh` on the phone and
`audio-level.py` on the WAV files). Logs:
`~/doha/mainline/logs/m8a-189b-run1/` (`audio.txt`, `audio-levels.txt`,
`audio/*.wav`); the first image's run (which failed, see below) is
`m8a-189a-run1`. Not tested on other variants; the speaker path is the
same on all of them as far as the stock DT shows (section 2).

### What the product does

- **HAL**: AOSP's example AIDL HAL
  (`android.hardware.audio.service-aidl.example`, as Cuttlefish), its
  primary module now on real streams: the stub boot arguments
  (`androidboot.audio.tinyalsa.ignore_output=1`, `simulate_input=1`) are
  gone from `BoardConfig.mk`. Our own
  `rootdir/audio/primary_audio_policy_configuration.xml` replaces
  frameworks/av's generic one (44.1 kHz out, 8/16 kHz mono in): one
  output and one input mix port, both 48 kHz 16-bit stereo only (the
  machine driver clocks MI2S at a fixed 1.536 MHz, so any other rate
  fails `hw_params`; AudioFlinger resamples), devices Speaker and
  Built-In Mic. No fast, deep-buffer, MMAP or offload ports (the example
  HAL has stubs for those).
- **Two front ends.** Mainline `q6routing` keeps one back-end port per
  front-end session: routing MultiMedia1 to `PRI_MI2S_RX` and then to
  `PRI_MI2S_TX` left only TX, and every playback open failed in the
  ADSP (`m8a-189a`: `q6asm_open_write` `cmd = 0x10db4 returned error =
  0x9`, then `q6adm` "Failed to close copp"). So playback uses
  MultiMedia2 (card 0 device 1) and capture MultiMedia1 (device 0). The
  HAL takes card and device from a `CARD_<n>_DEV_<m>` device address but
  forces the built-in mic's address to `bottom`, so the mic keeps the
  default device 0 and only the Speaker port carries `CARD_0_DEV_1`.
- **ALSA period.** q6asm only accepts periods of a multiple of 480 frames,
  2 to 8 of them (capture at most 4096 bytes, i.e. 1024 frames of 16-bit
  stereo). libalsautils derives the period from the HAL's stream buffer
  (4096 frames, a power of two), and no
  `period_count`/`period_size_multiplier` pair turns that into a size
  q6asm takes. `mainline/android/patches/system/media/0001-...patch`
  adds `ro.hardware.audio.tinyalsa.period_size` (a fixed period size in
  frames) to `profile_fill_builtin_device_info()`; `device.mk` sets 960
  frames x 4 (80 ms) for both directions. The HAL's I/O threads move
  data through a pipe, so the period need not divide the 4096-frame
  buffer. `build.sh sync` applies `patches/<project>/*.patch` to the
  Android tree (once; it skips a patch that is already in), and
  `container-build.sh` refuses an image whose libalsautils lacks it.
- **`doha-audio-init`** (`rootdir/audio/doha-audio-init.sh`, started
  from `doha-audio.rc` on `post-fs`; a oneshot in #189, a running
  service since #194): the HAL never touches the mixer, so this sets it.
  (1) Starts the ADSP: its remoteproc tries at
  probe, ~1 s after power-on, before `/vendor/firmware` is mounted, and
  stays offline. The ADSP image (`adsp.mdt` + `.bNN`) comes from the
  modem partition image like the zap shader (`build.sh sync`,
  `FW_DSP=1 FW_SENSORS=0`) and goes to
  `/vendor/firmware/qcom/sm6125/motorola/doha/`. (2) Waits for the card
  `Motorola-doha`, found by its ALSA id (`/proc/asound/Motoroladoha` ->
  `cardN`: ALSA drops the `-` from the name; #194; ~3 s after the ADSP in practice). (3) Speaker gain
  cap first (#194): turns the gate `PRI_MI2S_RX Audio Mixer
  MultiMedia2` off, writes `SPK Analog PCM Volume` 10 (10.5 dB) and
  `SPK Digital PCM Volume` 769 (-6 dB: the amp's protection firmware
  still isn't loaded, so the gain stays capped; a full-scale signal
  gives about 1.5 V peak, ~0.14 W into 8 ohm, estimate) and reads both
  back. (4) Only if both took: `ASP2TX1/2 Input 1` = ASP1RX1/2, `SPK
  PCM Source` = ASP, and last the gate, MultiMedia2 = 1 ("speaker route
  on" in the log). If a cap write fails or reads back wrong, the route
  stays off and the state is `capfail`. (5) Capture: `MultiMedia1 Mixer
  PRI_MI2S_TX` = 1. (6) Stays running and polls every 2 s: when the
  card goes away (ADSP stopped or crashed) and comes back, or its
  control node is created anew, it sets the mixer again (#194; the
  oneshot left the card silent until a reboot). State in
  `vendor.doha.audio.mixer` (`ok`, `capfail`, `error`, `wrongcard`,
  `gone`, `nocard`), `vendor.doha.audio.card` and
  `vendor.doha.audio.setups` (count), lines in the kernel log. On
  adb-key test builds (`ro.vendor.doha.adbkey_build=1`, which
  `build.sh` sets only with `ADB_KEY`; they are `user` builds with
  `ro.debuggable=0`, so the first gate on that never fired, run 1 of
  2026-12-10) `vendor.doha.audio.test_cap_fail=1` plus a service
  restart forces the digital cap write to fail (it goes to a control
  name that doesn't exist, so nothing is written): the test of (4).
- **Card 0** (#194): the example HAL only takes card numbers (the
  Speaker's `CARD_0_DEV_1`, and card 0 for capture), so the script
  logs an error (state `wrongcard`) if `Motorola-doha` isn't card 0.
  Our card registers seconds after boot, after the ADSP, so a USB audio
  device present at boot would get card 0 first; the kernel command
  line has `snd_usb_audio.index=-2,-2,-2,-2` (a slot mask without bit 0)
  so the first four USB audio cards never take it. snd-usb-audio is a
  module that the product doesn't ship yet, so this is for later.
- **`doha_audiotest`** (`audiotest/`, userdebug only): tone or recording
  through AAudio, i.e. through AudioFlinger and the HAL, from the shell
  (tinyplay/tinycap bypass all of that). `play` defaults to #155's tone:
  3 x 800 ms of 1 kHz at -20 dBFS, 400 ms apart, usage MEDIA (so the
  music volume scales it). `record SECONDS OUT.wav` needs root
  (RECORD_AUDIO).

### Results (`m8a-189b-run1`)

| Check | Result |
|---|---|
| Card, ADSP, mixer | `Motorola-doha` up, `adsp: running`, `doha-audio-init` mixer `ok`, all values as set |
| Policy | primary module with Speaker (`@:CARD_0_DEV_1`) and Built-In Mic (`@:bottom`), 48 kHz only |
| Framework playback | `doha_audiotest play`: 172800 of 172800 frames, 0 xruns, exit 0. AudioFlinger's MIXER thread on `AUDIO_DEVICE_OUT_SPEAKER`, 48 kHz, HAL frame count 4096, underrun counters 0. `pcm1p` RUNNING, `period_size: 960 buffer_size: 3840` |
| DAPM while playing | `MM_DL2`, `MultiMedia2 Playback`, `PRI_MI2S_RX Audio Mixer`, `PRI_MI2S_RX`, `Primary MI2S Playback`, `SPK AMP Playback` ... `SPK Main AMP`, `SPK SPK` |
| Speaker amp (I2C 0x41) | PWR_CTRL1 0x1, PWR_CTRL2 0x21 (amp and boost on), SP_ENABLES 0x10000 (ASPRX1), IRQ1_STATUS3 PLL locked, IRQ1_STATUS1 no error bits |
| IMON/VMON loopback of a framework tone (tinycap on MultiMedia1) | 94% of the energy at 1 kHz on both channels, rms per 100 ms `259 x 8, 185, 6 4 4, 169 259 ...`: exactly 0.8 s on, 0.4 s off. Current at 1 kHz flows through the speaker |
| Framework capture of that loopback (`doha_audiotest record`, MultiMedia1) | 192000 of 192000 frames, 0 xruns, 90% at 1 kHz, the beep pattern, but with dropouts (below). AudioFlinger's RECORD thread on `AUDIO_DEVICE_IN_BUILTIN_MIC`, `pcm0c` 960 x 4 |
| Framework capture of the mic route | peak 1: silence, as expected (nothing reaches MI2S TX from the mics, section 2.2) |
| Stability | audioserver and HAL pids unchanged over the test; `system_server`, `zygote64`, `surfaceflinger` kept their pids from boot to 232 s; no audio entries in the crash buffer |

The amp's monitor values are raw counts, not calibrated. Nobody listened
during these runs.

### Capture dropouts (left for M8b)

The framework recording of the loopback has gaps of about 85 ms every
~0.6 s: rms per 100 ms `... 259 100 259 ...`, `... 249 123 ...`,
`... 220 169 ...` where the tinycap capture of the same tone stays at
259. The HAL logs `incomplete data received, inserting <N> frames of
silence` (`StreamAlsaMonoPipe::transfer`, `alsa/StreamAlsaMonoPipe.cpp:121`;
seen live during the run with N = 4096, not in the saved `logcat.txt`,
which was taken at boot). Cause: the input I/O thread reads one HAL
buffer (4096 frames, 85 ms) from ALSA at a time and writes it into a
`MonoPipe` only one buffer deep; `transfer()` reads that pipe without
waiting and pads whatever is missing with silence instead of blocking,
so whenever AudioFlinger's read comes before the ALSA read has finished
a whole 85 ms block of silence goes in. Playback has no such gap (the
output side's pipe is written by AudioFlinger and drained by the I/O
thread). A second candidate (from the review, not checked):
`StreamPrimary::transfer()` (`primary/StreamPrimary.cpp:100-130`) paces
the stream by its own clock and, when it falls behind real time, skips
the next transfer, which for input fills one whole buffer with zeros
(an emulator workaround, b/302587331, logged only at DEBUG). Fix both
when the HAL is forked (M8b, `m8-audio.md` option C): a deeper pipe or
a blocking read in `transfer()`, and no skip on real hardware. Not worth
patching the example HAL in place.

### Kernel oops in `q6asm_read` (upstream race, no change made)

In `m8a-189a-run1`, after many failed playback opens (above), the kernel
oopsed in the capture path and the phone rebooted
(`crash-console-ramoops-0.txt`):

```
Unable to handle kernel read from unreadable memory at virtual address 0000000000000040
Workqueue: qcom_apr_rx apr_rxwq
pc : _raw_spin_lock_irqsave+0x5c/0x7c
lr : q6asm_read+0x44/0x124
 q6asm_read <- event_handler <- q6asm_srvc_callback <- apr_rxwq
```

`q6asm_read` was called from the q6asm-dai event handler for a read-done
event and took a spinlock through a NULL pointer (address 0x40), most
likely the stream's `audio_client` after the stream had been closed
(guess: the HAL kept opening and closing streams on the failing card,
so a late read-done event could meet a freed client). It looks like a race
in upstream `q6asm-dai.c`/`q6asm.c` between the APR receive workqueue
and stream teardown, not something doha-specific (guess, not
reproduced). With the two-front-end layout no stream fails to open, and
`m8a-189b` ran the same captures without an oops. No kernel change in
#189; worth a look (and maybe an upstream report) if it shows up again.

### Owner listening check

Done 2026-12-11 with `m8a-194b`: the owner heard the three beeps of
each of the three tone plays of `test-boot.sh audio` (step 2), and a
song in Twelve played fine, no stutters (step 3; use AAC, `.m4a`: the
product has no MP3 decoder in its codec list yet). With the phone on
LineageOS, adb up:

1. `mainline/android/test-boot.sh run ~/doha/mainline/android/m8a-194b-adbkey <run> super`
   and wait for `sys.boot_completed` (`m8a-194b` or later, never `m8a-189b`:
   #189's init script turned the route on before the gain cap; run
   `test-boot.sh audioinit` on it first, #194). The image's bring-up timer
   reboots it 20 minutes after boot (`ro.boot.doha.timeout` 1200); `adb shell setprop
   debug.doha.timeout_stop 1` keeps it up longer.
2. Music volume to its maximum: `adb shell cmd audio set-volume 3 15`
   (`cmd audio get-max-volume 3` says 15), then
   `adb shell doha_audiotest play`: **3 quiet 1 kHz beeps, 0.8 s each,
   0.4 s apart, from the bottom loudspeaker**. Nothing from the earpiece
   (its amp isn't in the card).
3. Music at a moderate volume: `adb shell cmd audio set-volume 3 8`,
   `adb push <song>.mp3 /sdcard/Music/` (files written through
   `/sdcard` are indexed by the media store right away), then play it
   in Twelve (LineageOS's music app, in the product).
   It should play without breaks or crackle; expect it quiet and thin
   (gain capped at -6 dB, no amp protection firmware, no ADSP
   calibration).
4. `test-boot.sh back` returns to LineageOS (also after the timer's
   reboot: LineageOS can't use the mainline product's `/data`).

### Not done (M8b and later)

Built-in mics (WCD937x path, section 2.2 and step 9), earpiece (second
amp in the codec-to-codec link), headset and jack detect (WCD937x), the
amp protection firmware, a forked HAL with mixer paths per device and the
capture fix above, SELinux for the audio services, call audio (M11).

Left from #189's review: done in #194 (below), except SELinux:
`doha-audio-init` (a `/vendor` script running `/system/bin/tinymix`,
no domain) only works while SELinux is permissive; use the vendor
tinymix and give it a domain in the SELinux milestone.

### #194: gain cap before the route, ADSP restart, card by name

Image `m8a-194a` (`~/doha/mainline/android/m8a-194a-adbkey`, kernel
unchanged, same command line as `m8a-189b` plus the USB audio index).
Changes, all from #189's review:
- `doha-audio-init`: gain cap set and read back before the speaker
  route; route left off if the cap fails; mixer set again after an ADSP
  restart; card found by name (items (2) to (6) and "Card 0" above).
- `audio-check.sh` finds the card by name too.
- `audio-init-check.sh` (`test-boot.sh audioinit <run>`): silent checks
  of the above, PASS/FAIL each. Opens no PCM, plays nothing: the order
  in the kernel log at boot, a forced cap-write failure (state
  `capfail`, route `Off`, no "speaker route on" line), a normal restart
  (route `On`, mixer values as set), then `echo stop`/`echo start` on
  the ADSP's remoteproc (card gone, back, set again, values as at
  boot).
- `build.sh sync` records the patches it applied per project in
  `$TREE/.doha-mainline-patches/` and undoes a removed or edited patch
  before applying the current series (tested on a scratch repo; the
  real tree's #189 patch was taken over as applied).
- `container-build.sh` fails an image whose kernel command line spills
  out of the boot header's 512-byte cmdline field (it is ~470 bytes
  now), one without the USB audio index, and one with an older
  `doha-audio-init`.

**Phone runs, 2026-12-10, test unit <test-unit> (silent checks only):**
- `m8a-194a` (run `m8a-194a-run1`): 13 pass, 4 fail. The boot-order
  check read the live `dmesg`, which AVC denials had wrapped past the
  boot lines by the time it ran; the boot log saved by `run` shows the
  right order (cap verified 22.29 s, route on 22.87 s). The three
  forced-failure checks failed because the hook was gated on
  `ro.debuggable=1`, and our adb-key test builds are `user` builds with
  `ro.debuggable=0`: the failure was never forced and the route came on.
  The ADSP stop/start passed, no oops.
- Fixes: `build.sh` sets `ro.vendor.doha.adbkey_build=1` (vendor
  properties) only with `ADB_KEY`, `doha-audio-init` gates the hook on
  it, and `container-build.sh` fails a build where the marker doesn't
  match the key. `audio-init-check.sh` reads the boot lines from logd's
  kernel buffer (`logcat -b kernel -v tag`; `-v raw` drops the tag
  logd parsed out of the line) and requires the block to be setup 1.
- `m8a-194b` (`~/doha/mainline/android/m8a-194b-adbkey`, run
  `m8a-194b-run1`): **17 pass, 0 fail** (`audio-init.txt`; the first
  pass, `audio-init-1.txt`, still had the `-v raw` klog and failed only
  the boot check). The forced failure logged "gain cap not set; speaker
  route left off", state `capfail`, route `Off`; the normal restart
  and the ADSP restart set the mixer again with the cap before the
  route.
- Tone readback (step 5, with the owner's go-ahead, 2026-12-11, run
  `m8a-194b-run2`, `audio-levels.txt`): the same as #189 with the gain
  cap now set before the route. IMON/VMON 97% of the energy at 1 kHz,
  rms per 100 ms 258/392 (IMON/VMON; #189: 259), 0.8 s on and 0.4 s
  off three times; framework playback 172800 of 172800 frames, 0
  xruns; `SPK Digital PCM Volume` 769. Amp: PWR_CTRL1 0x1, PWR_CTRL2
  0x21, SP_ENABLES 0x10000, IRQ1_STATUS1 0x00400000 (bit 22, none of
  the error bits 6, 7, 8, 15, 17, 31; the same in both #189 runs).
  The framework capture of the loopback still has the known dropouts
  (M8b), the mic route is silent as expected. audioserver and HAL pids
  unchanged. **The owner heard all of it: three times three beeps**
  (the framework playback, the IMON/VMON loopback and the capture with
  the tone playing each play the three beeps). Step 2 of the owner
  listening check is done that way.
- Music (listening check step 3, 2026-12-11, run `m8a-194b-run3`):
  the owner played a song in Twelve at music volume 8 of 15 and heard
  it fine, no stutters. AudioFlinger at the time: 1 active track,
  1605632 frames written, underrun counters 0, `pcm1p` RUNNING, gain
  cap 769 (`af-music.txt`, `pcm-music.txt`). **The song had to be AAC
  (`.m4a`):** the product's codec list holds only
  `c2.android.inproc.aac.decoder`, so an MP3 "plays" in Twelve with no
  AudioTrack and no sound (ExoPlayer runs its clock without an audio
  renderer); #203.

### #203: software codecs (MP3 and the rest) on the mainline product

Cause: the framework's codec list (`dumpsys media.player`) held only
`c2.android.inproc.aac.decoder`. `media.swcodec` registers only the AIDL
software Codec2 store ("The HIDL software Codec2 service is deprecated
so it is not being registered"), but `Codec2Client` uses the HIDL HAL
unless `ro.vendor.api_level` is at least 202404 or
`media.c2.hal.selection=aidl` (`frameworks/av/media/codec2/hal/common/HalSelection.cpp`;
the `aidl_hal` flag is enabled in every release config). doha's vendor
API level is 28 (it launched on Pie), so the client found no store and
only the in-process APEX codec was left. ExoPlayer then has no MP3
decoder, drops the audio renderer and runs its clock in silence.

Fix: `device.mk` sets `media.c2.hal.selection=aidl` (vendor property,
as Cuttlefish and goldfish do); `container-build.sh` fails a build
without it. Checked 2026-12-11:
- by hand on `m8a-194b` (`setprop`, restart `media.swcodec` and
  `mediaserver`): 1 decoder before, 21 after;
- image `c203a` (`~/doha/mainline/android/c203a-adbkey`, based on
  #194's branch, same kernel as `m8a-194b`), run `c203a-run1`: 21
  decoders from boot (`c2.android.mp3.decoder`, aac, flac, opus,
  vorbis, amr, g711, raw, iamf, and the video decoders avc, hevc, vp8,
  vp9, av1, apv, h263, mpeg4). An MP3 in Twelve at music volume 0
  created its AudioTrack (48 kHz) and the mixer wrote frames
  (`mp3-silent.txt`); at volume 0 AudioFlinger mutes the port, so the
  track then shows inactive.
- Owner listening check, 2026-12-11, run `c203a-run2`: the MP3 played
  in Twelve at music volume 8, sounds fine (`af-mp3.txt`).
- Kernel: `~/android/doha-mainline-kernel-out-m1` no longer exists, and
  the kernel branch `doha` has moved on (PMI632 charger, QSEECOM test),
  so `m8a-194b` was built from a `KOUT` rebuilt out of the Android
  tree's own copy (`device/motorola/amogus_doha_mainline-kernel/`):
  `Image.gz` cut from `Image.gz-dtb` (sha256 `f2f0ebde...`, as in
  `kernel.mk`), the DTB, `.config` from the image's IKCONFIG, and
  `kernel.release`. Same kernel as `m8a-194a`. A new kernel needs
  `ANDROID=1 mainline/build.sh config kernel` again.

Test sequence, unattended, from LineageOS with USB adb (steps 1 to 4
and 6 play nothing):
1. `mainline/android/test-boot.sh run ~/doha/mainline/android/m8a-194b-adbkey <run> super`,
   wait for `sys.boot_completed`.
2. `mainline/android/test-boot.sh audioinit <run>`: all PASS in
   `~/doha/mainline/logs/<run>/audio-init.txt` (boot order,
   forced failure leaves the route off, normal restart, ADSP restart).
3. Read the boot block in that file: "gain cap set and verified" comes
   before "speaker route on", state `ok`, card 0.
4. If the ADSP stop/start oopsed (the `q6asm_read` race above) the
   phone reboots into LineageOS: keep `crash-console-ramoops-0.txt`.
5. **Sound, only with the owner's go-ahead:** `test-boot.sh audio
   <run>` (the #189 readback: 3 quiet tones, IMON/VMON at
   1 kHz), and after that the owner listening check below. Tones done
   2026-12-11 and heard by the owner, music checked by the owner
   (above).
6. `mainline/android/test-boot.sh back`, then CLAUDE.md's mobile-data
   steps.

## Sources

- Downstream: `arch/arm64/boot/dts/qcom/trinket-doha-audio-overlay.dtsi`,
  `trinket-audio.dtsi`, `trinket-audio-overlay.dtsi`,
  `techpack/audio/asoc/sm6150.c`, vendor image `etc/audio/sku_doha/mixer_paths.xml`
  and `firmware/`.
- Mainline: `sound/soc/qcom/sm8250.c`, `sound/soc/qcom/qdsp6/`,
  `arch/arm64/boot/dts/qcom/sm6115.dtsi` and `qrb4210-rb2.dts`,
  `Documentation/devicetree/bindings/sound/cirrus,cs48l32.yaml`,
  `cirrus,cs35l41.yaml`.
- cs48l32 series: [lkml v4](https://lkml.iu.edu/hypermail/linux/kernel/2504.1/11997.html),
  [commit e2bcbf99d045](https://code.amethyst.name/public-mirrors/linux/commit/e2bcbf99d045).
- q6voice: see section 5 links.
