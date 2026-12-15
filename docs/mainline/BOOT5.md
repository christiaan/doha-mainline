# doha on mainline Linux: boot 5 (firmware and a readable report)

Ticket #87. Boot 5 is boot 4's kernel (`BOOT4.md`) with two changes to
the initramfs:

1. it carries the firmware boots 2-4 ask for: touch, GPU SQE and zap
   shader, ADSP and CDSP;
2. the init writes a compact, bounded report into the **kernel log**, so
   it ends up in ramoops' console record and can be read on LineageOS
   after the phone reboots out of a `fastboot boot` test.

Built and run on qemu, **not booted on the phone** (2026-12-01).

## Images

| File | What |
|---|---|
| `~/doha/mainline/boot-mainline-5.img` | boot 5 |
| `~/doha/mainline/boot-mainline-5-fb.img` | same, with `msm.modeset=0` (no DRM, so no touch and no GPU node either) |
| `~/doha/mainline/boot-mainline-5.sha256` | checksums of both |
| `~/doha/mainline/boot-mainline-5/` | `Image.gz-dtb`, DTB and `initramfs-doha.cpio.xz` that went into them |

`mainline/build.sh` now defaults to `NAME=boot-mainline-5` and refuses
the names of boots 1-4; their images and sha256 files are unchanged.
Kernel: patches 0001-0031 as for boot 4, plus two config lines
(`config-doha.fragment`): `CONFIG_QCOM_SOCINFO=y` (a module in arm64
defconfig; the report reads `/sys/devices/soc0`) and
`CONFIG_LOG_BUF_SHIFT=18` (256 KiB log buffer, so the init's log scan
still sees the early boot with `ignore_loglevel`). Same command line as
boot 4.

## Firmware in the initramfs

`mainline/firmware/stage-firmware.sh DEST` copies the blobs at build
time; `build.sh initramfs` runs it into
`~/android/doha-mainline-kernel-out/doha-firmware/` and appends its
`cpio.list` to the `gen_init_cpio` list. `DEST/MANIFEST` lists size,
sha256 prefix, path and source of every file. **Nothing is in git**:
the staging dir is outside the repo, and the script only reads its
sources (the modem image is decompressed to a temporary file and read
with `debugfs`, never mounted).

| Files | Bytes | Path in the initramfs | Source |
|---|---|---|---|
| `focaltech-ft8719-a0-0000-doha.bin` | 64920 | `/lib/firmware/qcom/sm6125/motorola/doha/` | `vendor/motorola/amogus_doha/proprietary/vendor/firmware/` (24.0 tree) |
| `ds_Himax_firmware.bin` | 131072 | same | same |
| `a630_sqe.fw` | 32136 | `/lib/firmware/qcom/` (name from `a6xx_catalog.c`, A610 entry) | `vendor/motorola/amogus/proprietary/vendor/firmware/` |
| `a610_zap.mdt`, `.b00`-`.b02` | 15816 | `.../motorola/doha/` (DT `firmware-name`) | the test unit's `modem_a` backup, `/image/` |
| `adsp.mdt`, `.b00`-`.b27` | 15165063 | same | same |
| `cdsp.mdt`, `.b00`-`.b06`, `.b08`, `.b10` | 2666252 | same | same (`.b07`/`.b09` don't exist on the phone either: empty segments) |
| **total** | **18075259** (46 files) | | |

The modem image is `~/doha/backup-20261110-<test-unit>/partitions/modem_a.img.zst`
(the firmware actually on the test unit), falling back to the stock
`~/doha/stock-reteu-417/fw/NON-HLOS.bin`; `MODEM_IMG=` picks another.
The ADSP and CDSP load ranges in the `.mdt` program headers are
exactly `adsp_pil_mem` (`0x55300000`, `0x1e00000`) and `cdsp_mem`
(`0x53500000`, `0x1e00000`) of `sm6125.dtsi`; the zap image (`0x830`
bytes, relocatable) fits `gpu_mem` (`0x2000`).

**Left out**, on purpose:

| What | Size | Why |
|---|---|---|
| `modem.mdt`, `.b00`-`.b29` | 60.7 MB | the modem PAS doesn't auto-boot (`sc8180x_mpss_resource`), and a running modem needs `rmtfs` (EFS partitions) and `tqftpserv`, which boot 5 doesn't have. Also the biggest blob by far |
| `wlanmdsp.mbn` | 3.7 MB | served to the modem by `tqftpserv`; no modem, no use |
| `bdwlan.*` board files | 0.8 MB | need packing into `ath10k/WCN3990/hw1.0/board-2.bin`, and `ath10k_snoc` is a module our init doesn't load |
| `firmware-5.bin` (ath10k host side) | | linux-firmware, not on the phone; same reason |
| `dsp_X` partition (Hexagon libraries) | | ADSP sensors PD, needs `hexagonrpcd` |

Switches: `FW_DSP=0` leaves ADSP and CDSP out (then they only probe, as
in boot 4), `NO_FIRMWARE=1` builds the initramfs without any firmware,
`FW_ALLOW_MISSING=1` stages whatever exists instead of failing.

### Sizes

| | Bytes |
|---|---|
| initramfs (cpio, uncompressed) | 18102784 |
| `initramfs-doha.cpio.xz` | 5317964 (gzip -9 would be ~9 MB) |
| `Image.gz` / `Image` | 12924037 / 33880576 (header `image_size` 34734080) |
| `boot-mainline-5.img`, `-fb.img` | 18395136 each, 27% of the 64 MiB `boot_a`/`boot_b` (GPT, `~/doha/backup-20261110-<test-unit>/partitions.txt`) |

The ramdisk is now **xz** (`--check=crc32`, 32 MiB dictionary;
`CONFIG_RD_XZ=y`), not gzip as in boots 1-4, to keep it small.

What really limits a `fastboot boot` image is not the partition but
ABL's load window: CodeLinaro ABL (`BootLinux.c`, `UpdateBootParams`)
places the ramdisk at the top of a `KernelSizeReserved` window above the
kernel load address and the DTB 2 MiB + a page below it, and fails with
"Not Enough space left to load kernel image" or "Ramdisk size is over
the limit" when they collide. The window comes from the UEFI variable
`KernelSize`, else the `RamdiskEndAddress` PCD (`0x05600000`, 86 MiB, in
`QcomModulePkg.dec`). The kernel's 34.7 MB `image_size` + 2 MiB DTB slot
+ 5.3 MB ramdisk is ~42 MB, so it fits the PCD default with ~44 MB to
spare; doha's `KernelSize` variable is unknown (**guess** that it's not
smaller). With the modem blobs (~20 MB more as xz) it would still fit,
but they'd be useless (above).

## The report

`mainline/initramfs/init.c`, still nolibc, ~18 KB static. Boot 1's
behaviour stays: devtmpfs/proc/sysfs/configfs, ACM gadget with the
kernel log on `/dev/ttyACM0`, reboot (PSCI warm reset) after 180 s
(since #176 a PMIC hard reset: the pwrkey driver sets the reset type;
ramoops survived it on the Android product, `ANDROID-USERSPACE.md`
section 15, not yet checked with the test init).
New: debugfs is mounted at `/sys/kernel/debug`, and every line the init
prints goes to `/dev/kmsg` with the prefix `doha5: `, so it's in the
kernel log, on the screen (fbcon) and in ramoops. Writing to
`/dev/console` alone (boots 1-4) shows on screen but **never reaches
ramoops**.

Timeline from the moment `/init` starts:

| Time | Lines |
|---|---|
| 0 s | `==== doha mainline boot 5: init reached ====`, `cmdline:`, `block:`, `input:`, `regulators:` (boot 1's lists), ACM gadget |
| +20 s | **report 1** (after interconnect `sync_state`, which comes ~10 s after late init) |
| +20 s | opens `/dev/dri/renderD128`-`131` once: `msm_open()` loads the GPU, i.e. `a630_sqe.fw` and the zap shader through SCM. Skipped with `doha.nogpu` on the command line |
| +30 s | **report 2**: states again, plus GPU, firmware, remoteproc and error lines logged since report 1 |
| +45 ... +165 s | `init: alive at +N s` every 15 s |
| +180 s | **report 3** (same as report 2, since report 2), `init: rebooting` |

Report 1 contents, in order (label in front of each line):

| Label | Source |
|---|---|
| `version:`, `cmdline:` | `/proc/version`, `/proc/cmdline` (`msm_drm.dsi_display0=` there?) |
| `chosen:` | property names in `/proc/device-tree/chosen` |
| `chosen mmi,panel_name:` | its value, or `(missing ...)`: the main question from `PANEL-SELECT.md` |
| `model:` | DT model (ABL's overlay must not have changed it) |
| `variant:` | the `doha-variant` selector's line(s) from the kernel log |
| `soc0 ... =` | `/sys/devices/soc0/*` (machine, family, soc_id, revision, ...; `serial_number` left out) |
| `mem:` | MemTotal, MemAvailable |
| `rproc remoteprocN name= state= fw=` | `/sys/class/remoteproc/*`: `running`, `offline`, `crashed`... |
| `thermal N <type> <temp> mC` | every thermal zone |
| `cpufreq policyN ...` | affected CPUs, `scaling_cur_freq`, `cpuinfo_cur_freq` (what OSM reports), governor, and `scaling_available_frequencies` (the OSM table guess in `BOOT2.md`) |
| `block:`, `drm:`, `udc:`, `backlight ...` | class directories, backlight levels |
| `input:` | `/proc/bus/input/devices`, only `N:`/`P:`/`S:`/`H:` lines (touch registered?) |
| `deferred:` | debugfs `devices_deferred` (what never probed, and why), at most 30 lines |
| `icc:` | debugfs `interconnect/interconnect_summary` without the nodes and requests whose avg and peak are both 0, at most 70 lines |
| `fw:` | kernel log lines that mention firmware/`.mdt`/zap **and** fail/error/-2 (missing or rejected firmware) |
| `rproc log:` | remoteproc, q6v5, glink, sysmon, pd-mapper lines |
| `touch log:` | FT8719/HX83112A/spi2 lines (firmware download, chip ID) |
| `err:` | every kernel log record at `KERN_ERR` or worse, at most 40 |
| `warn:` | `WARNING:`/`Call trace`/`Unable to handle` lines |

Bounds: each line is cut at 200 characters; every section has a line
cap and says how many lines it dropped; all report lines together stop
at 24 KiB (`report budget used up, rest dropped`); the alive/reboot
lines don't count against it. ramoops' console record is 256 KiB
(`0x40000`), so the report takes under a tenth of it. (Since #150 the
budget is 32 KiB, plus up to 16 KiB each for the rmtfs and tqftpserv
loggers, `MODEM.md`: still under a third of the record.) A verbose
`ignore_loglevel` boot may still fill the rest and push the **start**
of the boot log out of the ring (the report, being the newest, stays).

Never read, on purpose: `/sys/kernel/debug/gpio` and the pinctrl debugfs
files (reading them rebooted the phone on 4.14, #132). The init mounts
no storage and writes no block device; the only files it writes are in
configfs (the gadget), `/dev/kmsg` and `/dev/ttyGS0` (since #150 also
the modem's remoteproc `state`, and tqftpserv writes the modem's
`/readwrite` files under `/var/lib/tqftpserv` in RAM).

## Procedure

`fastboot boot` only (RAM, writes nothing). On the Himax unit
`<himax-unit>` ask the owner first (`CLAUDE.md`).

```sh
adb reboot bootloader
fastboot boot ~/doha/mainline/boot-mainline-5.img
# watch the screen; after ~3.5 min the phone reboots into LineageOS by itself
adb wait-for-device
adb root
adb shell ls -l /sys/fs/pstore/
adb shell cat /sys/fs/pstore/console-ramoops-0 > ~/doha/mainline/logs/boot5-console-ramoops-0.txt
adb shell cat /sys/fs/pstore/dmesg-ramoops-0 > ~/doha/mainline/logs/boot5-dmesg-ramoops-0.txt  # only after a panic/oops
grep 'doha5:' ~/doha/mainline/logs/boot5-console-ramoops-0.txt
```

`console-ramoops-0` is the console of the **previous** boot, so read it
on the first LineageOS boot after the test; the next reboot replaces it
with LineageOS's own log. If the file isn't there at all, the mainline
kernel never got as far as pstore (or the reset wasn't warm: a long
power-button press may clear RAM).

Fallbacks: the `-fb` image if the screen dies at the msm handover; a
rebuild with `FW_DSP=0 mainline/build.sh initramfs bootimg` if the DSPs
take the phone down (see below); `CMDLINE_EXTRA="msm.separate_gpu_kms=1
doha.nogpu" mainline/build.sh bootimg` to skip the GPU open. Both need a
new `NAME` if `boot-mainline-5` should be kept.

## What to look for

| Report line | Good | Bad |
|---|---|---|
| `chosen mmi,panel_name:`, `variant:` | Tianma unit: `tm_ft8719_fhd_vid`, `doha-variant: Tianma FT8719 ... from /chosen/...` | `(missing ...)`: ABL doesn't write it into a mainline DTB; the selector then used the command line (fine) or the default |
| `rproc ... name=adsp state=running` (and cdsp) | `running` | `offline` plus `fw:` lines (`Direct firmware load ... -2` means a path problem; `-22`/PAS errors mean TZ rejected the image); `crashed` |
| `touch log:`, `input:` | the FT8719 firmware downloaded, `N: Name="FocalTech FT8719 Touchscreen"` | `failed to load ...: -2` (path), chip ID or CRC errors (`TOUCH.md` "Untested") |
| `gpu:` / `gpu log:` (report 2) | `opened /dev/dri/renderD128`, no zap errors | `zap` or `SQE` failures, a GPU hang (`hangcheck`) |
| `cpufreq policyN avail` | a plausible table (300 MHz up to ~2 GHz), no repeats or nonsense | frequencies above ~2 GHz or duplicates: the OSM table guess |
| `thermal` | 30-50 C everywhere | anything near the trips (90 C CPU), or nonsense values |
| `icc:` | `ebi` with BWMON/MDSS/eMMC votes, `qxm_mdp0` a few hundred MB/s | no lines at all (no provider) |
| `deferred:` | empty | anything listed: copy it to the ticket |
| `err:` | only the expected (e.g. Wi-Fi/modem absent) | the rest |

## Riskiest guesses

1. **ADSP and CDSP now really boot.** Until boot 4 they only probed and
   failed on `-2`; now the PAS driver hands the images to TrustZone,
   which authenticates them and starts the DSPs. If a DSP then crashes
   or touches memory it isn't allowed to (an XPU violation), the whole
   phone may reset. ramoops would then end at the remoteproc lines and
   the report would be missing. Fallback: `FW_DSP=0`.
2. **The GPU open.** First run of the A610 power-up, SQE microcode and
   zap shader on this SoC. A wrong GPU clock or GMU-wrapper detail could
   hang the bus. That's why it runs after report 1, and report 2 shows
   it (or its absence shows where it died).
3. **ABL's load window** (`KernelSize` UEFI variable) is unknown; the
   image needs ~42 MB of it (see Sizes).
4. **Pstore across the reset.** Same ramoops layout as 4.14 (no ECC), so
   4.14 should parse mainline's console record; checked only by reading
   both drivers, not on the phone.
5. **Firmware version mix**: ADSP/CDSP/zap come from the test unit's
   `modem_a`; the Himax unit's partitions may hold another version.
   Only the signature matters to TrustZone, and both units are retail
   XT2019 phones (**guess**: same signing).

## Validation done (2026-12-01)

Logs: `~/doha/mainline/logs/boot5/` (build logs, `qemu-console.log`, `qemu-budget-test.log`).

- Kernel: rebuilt with the two new config lines; no warnings; W=1 objects
  clean as for boot 4. `init.c`: no warnings (clang `-Wall`), 18248-byte
  static binary.
- `unpack_bootimg` of `boot-mainline-5.img`: header v2, page 4096, same
  command line as boot 4, ramdisk byte-identical to
  `boot-mainline-5/initramfs-doha.cpio.xz`, which `xz -t` accepts and
  whose cpio lists all 46 firmware files at their paths.
- qemu (`qemu-system-aarch64 -M virt -cpu cortex-a53 -m 1024`, Debian
  12's qemu 7.2 in a throwaway `debian:12` container; same recipe as
  boot 4) with the boot 5 `Image`, the real `initramfs-doha.cpio.xz`
  and a `virt` DTB with `motorola,doha` added to the root compatible and
  `mmi,panel_name = "tm_ft8719_fhd_vid"` in `/chosen`: the kernel
  unpacked the xz initramfs, the init ran its whole 180 s timeline
  (report 1 at +20 s, GPU step, report 2, alive lines, report 3,
  `init: rebooting`, `reboot: Restarting system`), with no oops or
  warning. On `virt` most sections are empty (no remoteprocs, thermal
  zones, cpufreq, interconnect, render node), and the empty and missing
  cases printed one line each. Report 1 + 2 + 3 used ~3.5 KiB of the
  budget there. A second build with `-DREPORT_BUDGET=1500
  -DHOLD_SECONDS=35 -DSETTLE_SECONDS=5` stopped at
  `report budget used up, rest dropped` and still printed the alive
  and reboot lines.
- Earlier images: the sha256 files of boots 1-4 still check.
