# Vendor firmware for the mainline images (#259, part of #87)

The mainline kernel boots the Moto G8 Plus's DSPs, modem, GPU, touch, amps
and radios from the phone's own vendor firmware. None of it is committed to
this repo and none of it is meant to be published: it is copied at build time
from the phone (or a LineageOS vendor tree).

## Extracting it: `mainline/firmware/extract.sh`

```
mainline/firmware/extract.sh --out ~/fw-stage \
    --vendor /path/to/vendor            `# mounted /vendor, or a LineageOS proprietary/vendor tree; repeatable` \
    --modem  /path/to/firmware_mnt      `# the modem partition: dir with image/, or a raw ext4 image (.zst ok)` \
    --bt     /path/to/bt_firmware       `# the bluetooth partition, same forms`
```

`--vendor`, `--modem` and `--bt` are all needed: leaving one out counts every
file of its section as missing (exit 1) unless you pass `--skip-vendor`,
`--skip-modem` or `--skip-bt` on purpose (`--skip-modem` also drops the
linux-firmware files that belong to it).

- Reads only: directories, or raw ext4 images through `debugfs` (no mount, no
  write). Never touches a phone; get the files off it yourself (a mounted
  `/vendor`, `/vendor/firmware_mnt`, `/vendor/bt_firmware`, or partition dumps
  as in `~/doha/backup-*/`). Sparse images (magic `3aff26ed`) are detected
  and refused: run `simg2img` first. Paths must not contain a newline or a
  double quote.
- A `.zst` image is decompressed to `${TMPDIR:-/tmp}` (the modem partition
  needs about 190 MB, bluetooth under 1 MB) and removed again on exit, also on
  failure. `zstd`/`xz` are only required when a source or linux-firmware file
  is compressed; `debugfs` (e2fsprogs) only for image sources; `python3` with
  `--modem`.
- No network. Refuses to run as root (`ALLOW_ROOT=1` overrides).
- `--out` must be empty. It gets the image's `/vendor/firmware` layout plus
  `MANIFEST.tsv` (sha256, size, staged path, source path, class, use,
  licence note). Class `P` = proprietary, extract only; `LF` = proprietary on
  the phone but linux-firmware ships a same-purpose file; `O` = open.
- Exits 1 when a file is missing (`--allow-missing` stages the rest), 2 on a
  bad argument, source path or missing tool (nothing is created then). The
  linux-firmware files are decompressed to a scratch file and checked (magic
  of `firmware-5.bin`, `regulatory.db`, DER header of `.p7s`) before they are
  moved into place; an empty or wrong file counts as missing.
- Not extracted by it, because they are per phone and personal: the EFS
  copies (IMEI) and the sensor registry (factory calibration). Those stay in
  `stage-firmware.sh`, which reads them from the phone's own partition images.

Relation to `stage-firmware.sh` (the build-time consumer, which writes the
initramfs `cpio.list`): since 2026-12-15 it no longer reads the modem and
bluetooth partition images or the vendor tree itself. It runs `extract.sh`
(`--vendor $VENDOR/amogus_doha --vendor $VENDOR/amogus`, `--modem
$MODEM_IMG`, `--bt $BT_IMG`, `--linux-firmware $LINUX_FIRMWARE`) into a
scratch dir under `${TMPDIR:-/tmp}`, or reuses one you made (`FW_STAGE=DIR`,
needs the `COMPLETE` marker extract.sh writes after a finished run; the
script prints its source labels, and `MODEM_IMG`/`BT_IMG`/`VENDOR` are then
ignored), and copies the subset the images use, selected by the same
`FW_DSP`/`FW_MODEM`/`FW_BT`/`FW_WIFI`/`FW_TATEST` switches. Only the EFS
copies and the sensor registry, which are per phone, are still read from the
partition images by `stage-firmware.sh`. Checked 2026-12-15 on the test
unit's backup: three configurations (default with EFS and sensors; Android's
`FW_SENSORS=0 FW_EFS=0 REGDB_DIR=...`; `FW_DSP=0 FW_BT=0 FW_MODEM=0
FW_TATEST=1`) give file trees, directory lists and `cpio.list` identical
(sha256) to the previous direct-read script. Not copied although
`extract.sh` stages them, because no image consumer uses them:
`cs35l41-*`, `cs48l32-*` (DSP firmware loading is off), `aw8695_haptic_doha.bin`
(device.mk takes it from the vendor tree) and `regulatory.db(.p7s)` (the
images take wireless-regdb's copy through `REGDB_DIR`, not linux-firmware's).
The old `ATH10K_FW5` variable is replaced by `LINUX_FIRMWARE` (a directory).

## Files

Sources: V = `/vendor/firmware` (LineageOS `amogus_doha` / `amogus` proprietary
tree), M = modem partition `/image`, B = bluetooth partition `/image`, LF =
linux-firmware on the host. "Variants" = hardware differences between G8 Plus
units.

| File(s) | Use (ticket) | Source | Licence / redistribution | Variants |
|---|---|---|---|---|
| `qcom/sm6125/motorola/doha/focaltech-ft8719-a0-0000-doha.bin` | touch, FocalTech (TOUCH.md, #13) | V | Motorola proprietary, no | Tianma panel units only; both touch files are staged for every unit |
| `.../ds_Himax_firmware.bin` | touch, Himax (TOUCH.md) | V | Motorola proprietary, no | Himax panel units only |
| `aw8695_haptic_doha.bin` | haptics (#234) | V | Awinic/Motorola proprietary, no | none known |
| `cs35l41-dsp1-{prot,diag}.wmfw`, `cs35l41-dsp1-{spk,rcv}-{prot,cali}.bin` | speaker/earpiece amp DSP (#155, AUDIO.md). The kernel asks for them only with DSP firmware loading on; not required for speaker today | V | Cirrus Logic tuning for this phone, no. linux-firmware has `cirrus/cs35l41-dsp1-spk-prot-*` for other laptops, not doha's | none known |
| `cs48l32-dsp1-aox.wmfw` | codec always-on DSP (#155) | V | Cirrus proprietary, no | none known |
| `qcom/a630_sqe.fw` | A610 GPU command-processor microcode (#180) | V | Qualcomm. linux-firmware may carry `qcom/a630_sqe.fw` (LICENSE.qcom; licence unverified, check WHENCE) but its sha256 differs from Motorola's; untested on doha. A candidate only for a redistributable GPU file | none |
| `qcom/sm6125/motorola/doha/a610_zap.{mdt,b00-b02}` | GPU zap shader, secure GPU start (#180) | M | Qualcomm/Motorola, signed for this phone, no. linux-firmware has zaps for other SoCs only | none known |
| `.../adsp.{mdt,b00-b27}` | ADSP: audio, sensors (#155, #156) | M | Qualcomm/Motorola, signed, no. linux-firmware's sm8250 adsp is another SoC | none known |
| `.../cdsp.{mdt,b00-b10}` | CDSP (#87) | M | same, no | none known |
| `.../modem.{mdt,b00-b29}` | modem MPSS (#150, MODEM.md) | M | same, no | firmware differs per regional ROM build (reteu here); carrier configs follow it |
| `.../ipa_fws.{mdt,b00-b04}` | IPA GSI firmware (#197) | M | same, no | none known |
| `.../venus.{mdt,b00-b04}` | video codec (#223, VIDEO.md) | M | Qualcomm, signed for this phone, no. linux-firmware's `qcom/venus-5.4` is signed for other SoCs (sc7180) and will not load here | none known |
| `.../mcfg_hw.mbn`, `mcfg_sw.mbn`, `mbn_{hw,sw}.{txt,dig}`, `modemr.jsn`, `modemuw.jsn` | modem carrier config, served by tqftpserv (#150) | M | Qualcomm/Motorola, no | follow the ROM region (SIM carrier profiles) |
| `.../wlanmdsp.mbn` | WLAN firmware running on the modem (#151) | M | Qualcomm/Motorola, signed, no. linux-firmware's wlanmdsp.mbn are other boards | must match the modem firmware |
| `ath10k/WCN3990/hw1.0/board-2.bin` | Wi-Fi calibration, built by `ath10k-board2.py` from `bdwlan_doha_ipa.bin` (#151, WIFI.md) | M | Qualcomm/Motorola factory data, no. The wrapper is our script, but the data inside is theirs | regional `bdwlan_doha_{Argentina,Brazil,India}.bin` exist; only `_ipa` is staged. Open question: which variants need which |
| `ath10k/WCN3990/hw1.0/firmware-5.bin` | ath10k interface/feature flags, no code (#151) | LF | LICENSE.QualcommAtheros_ath10k; believed redistributable, licence unverified (check linux-firmware WHENCE) | none |
| `regulatory.db`, `.p7s` | cfg80211 regulatory data (#186) | LF | wireless-regdb, ISC licence; believed redistributable, licence unverified (check linux-firmware WHENCE) | none |
| `qca/cmbtfw{10,11,12}.tlv`, `cmnv{10,11,12}.bin` | WCN3950 Bluetooth patch and NVM; 12 is the one doha loads (#152, BLUETOOTH.md) | B | Qualcomm. linux-firmware may carry `qca/cmbtfw12.tlv`, `cmnv12.bin` (LICENSE.qcom; licence unverified, check WHENCE) but they differ from Motorola's (checked 2026-12-14); a candidate only, untested on doha. All `cm*` are staged so another ROM revision finds its own | other WCN3950 ROM revisions |
| `fpctzapp.*`, `cmnlib.*` (only `--tatest`) | FPC fingerprint trusted app, QSEE library, for the kernel TA load test (#130) | M | Fingerprint Cards/Qualcomm proprietary, no | FPC sensor units; other sensors use other TAs |

Counts of the 114 files from the test unit's backup (XT2019-1 reteu; all
three source flags, no `--tatest`; `--tatest` adds the FPC and cmnlib files):
104 proprietary-extract files (class `P`), 7 with a linux-firmware
counterpart that differs (`LF`: `a630_sqe.fw` and the six `cm*` files), 3
open (`O`).

## Licence position

- Everything with class `P` is Qualcomm, Motorola, Cirrus or Awinic
  proprietary, signed for this phone family, and not covered by a
  redistribution licence. This repo never contains it and a mainline image
  built with it must not be published. The only supported route for other
  owners is extraction from their own phone with `extract.sh`.
- Only `firmware-5.bin`, `regulatory.db` and the two linux-firmware-equivalent
  classes (`a630_sqe.fw`, `cm*`) could possibly be shipped; the last two are
  candidates only. The equivalents are different builds from Motorola's, so
  they would need a test on the phone first.
- The licence names above (LICENSE.qcom, LICENSE.QualcommAtheros_ath10k, ISC)
  come from memory of linux-firmware's WHENCE and are believed right, but
  unverified: the exact terms were not checked. Recheck them against the
  current linux-firmware tree before anything is bundled.

## Decision (owner, 2026-12-15): extract only

Nothing is bundled: every firmware file, including the ones that could be
redistributed, comes out of the phone's own partitions (and the host's
linux-firmware for the open files) at build time. No firmware is committed
or published.

## Open questions for the owner

1. (Decided 2026-12-15, see above: extract only, nothing bundled.)
2. Is "extract from your own phone" acceptable for the release instructions,
   given that the user needs a mounted `/vendor` and `/firmware` (root, or a
   partition dump) to do it?
3. Wi-Fi board data for non-`ipa` regional variants (`Argentina`, `Brazil`,
   `India`): not tested; needs a unit of that region or a design that picks
   the BDF at run time.
