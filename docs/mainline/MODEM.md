# doha on mainline Linux: the modem (rmtfs, tqftpserv, QRTR)

Ticket #150, part of #87. Done 2026-12-04: the modem boots and its
services, WLFW included, come up. Wi-Fi itself is #151.

## Result so far

Tested 2026-12-04 on `<test-unit>` (XT2019-1, no SIM, LineageOS in
airplane mode), `fastboot boot` only, four runs (logs in
`~/doha/mainline/logs/hw/`: `boot9-150a-*` first image,
`boot9-150-*` with the tuned log filters, `boot9-150b-*` with the
fixed rmtfs line filter, below, and `boot9-150c-*` after the review
fixes: carveout in the board DT, serial check passed). All ran the
whole 180 s and rebooted into LineageOS by themselves.

```
modem: rmtfs region phys 0x00000000f4201000 size 0x0000000000200000
remoteproc remoteproc0: powering up modem
remoteproc remoteproc0: Booting fw image qcom/sm6125/motorola/doha/modem.mdt, size 9100
remoteproc remoteproc0: remote processor modem is now up
modem: echo start > /sys/class/remoteproc/remoteproc0/state: ok (errno 0) after 3 s
rmtfs: [RMTFS] open /boot/modem_fs1 => 0 (0:0)
rmtfs: [RMTFS] open /boot/modem_fs2 => 1 (0:0)
rmtfs: [RMTFS] open /boot/modem_fsg => 2 (0:0)
rmtfs: [RMTFS] alloc 0, 2097152 => 0xf4201000 (0:0)
```

- **The modem boots** (0.8 s from "powering up" to "is now up") and
  stays `running` until the reboot: no crash, no SSR, no TZ/XPU reset.
- It opens its EFS through rmtfs (read-only copies, below) and asks
  tqftpserv for files: `wlanmdsp.mbn` (the WLAN PD image, served),
  `/readwrite/...` files (server_check.txt, mcfg.tmp, hob/dhob
  reports; created in RAM) and some it doesn't get:
  `/readonly/firmware/image/modem_pr/mcfg/configs/mcfg_{hw,sw}/mbn_{hw,sw}.dig`
  (the modem partition has these flat in `/image/`, not in a
  `modem_pr/` tree), `/readwrite/datablock/{id,slid}_00`,
  `mot_rfs/imei_sv`, `ota_firewall/ruleset`, `ticf.bin`. None stopped
  the boot.
- **QRTR services:** before the start only the in-kernel ones (node 1:
  service registry locator 64), the ADSP (node 5) and CDSP (node 10).
  10 s after the start the modem (node 0) announces about 45 services,
  among them NAS (3), WDS (1), DMS (2), UIM (11), Voice (9), WMS (5),
  IMS QMI priv (77), PDC (36), IPA control (49), Location (16), the
  modem EFS service (21), Time (22), Coexistence (34) and **WLFW (69,
  "ATH10k WLAN firmware service")**, i.e. the WLAN PD came up from the
  served `wlanmdsp.mbn`: the precondition for Wi-Fi (#151) is there.
  Full lists in the logs (`qrtr:` lines, 138 in `boot9-150-acm.txt`).
- After each run LineageOS still reports the baseband
  (`M6125_43.45.03.48R`) and the IMEI is readable: the real EFS
  partitions were not touched.
- New in the log: `Bluetooth: hci0: Frame reassembly failed (-84)`
  once, at the second BT power-on; hci0 still comes up and the address
  is right. Not looked into (garbage byte at chip power-on?).

## How it works

- **rmtfs region (patch 0038).** The stock DT has no address: the
  downstream `qcom,sharedmem-uio` node (`qcom,rmtfs_sharedmem@0`,
  `reg = <0 0x200000>`, `qcom,guard-memory`, `qcom,vm-nav-path`) makes
  `msm_sharedmem` allocate the buffer with `dma_alloc_coherent` plus a
  4 KiB guard page each side and hyp-assign it to HLOS, MSS_MSA (0xF)
  and NAV (0x2B). Read on the running LineageOS (read only, `adb root`):
  `/sys/class/uio/uio0` `rmtfs`, map0 `0xf4201000` size `0x200000`.
  Mainline needs a fixed carveout: `memory@f4200000`, `0x202000`,
  `qcom,use-guard-pages` (usable 0xf4201000/2 MiB, exactly the stock
  buffer), `qcom,vmid = <MSS_MSA NAV>`. Cross-checked: that range is
  System RAM in the stock `/proc/iomem` and no `sm6125.dtsi`/doha
  reserved region overlaps it (nearest: `adsp_mem` ends 0xf3c00000).
  The modem uses whatever address rmtfs hands it, so the exact place
  only has to be free RAM below 4 GiB. The node is in the doha board
  DT, not `sm6125.dtsi`: the address is doha's (a 2 GiB SM6125 board
  has no RAM there).
- `CONFIG_QCOM_RMTFS_MEM=y` (the init loads no modules).
- **Userspace** (`mainline/userspace/build-userspace.sh`, called by
  `build.sh initramfs`): static arm64 `rmtfs` (linux-msm b30a3eb, built
  `-DANDROID` for the sysfs path without libudev), `tqftpserv`
  (eb4b9a0, v1.1.1, no xz/zstd) and `qrtr-lookup` (qrtr 29e36ae), with
  Debian 12's aarch64 cross gcc and static glibc in a container (the
  host has no arm64 emulation). ~0.7 MB each. QRTR name server and PD
  mapper are in the kernel (`CONFIG_QRTR`, `CONFIG_QCOM_PD_MAPPER`).
- **Firmware** (`stage-firmware.sh`, `FW_MODEM=1`, default):
  `modem.mdt` + `.b00-.b29` (60.7 MB), `mcfg_hw/sw.mbn`, `mbn_*`,
  `modemr/modemuw.jsn`, `wlanmdsp.mbn` from the `modem_a` backup, and
  EFS copies `/efs/modem_fs1`, `modem_fs2`, `modem_fsc`, `modem_fsg`
  from `modemst1`, `modemst2`, `fsc`, `fsg_a` (`~/doha/backup-20261110-<test-unit>`).
  Ramdisk 44.9 MB xz (118 MB unpacked), `boot9-150.img` 58.2 MB; ABL
  accepted it.
- **EFS safety.** rmtfs runs `-r -v -o /efs`. Checked in the source:
  with `-r`, `storage.c` `fd_open()` only calls
  `storage_populate_shadow_buf()`, which opens the file `O_RDONLY` into
  a malloc'd buffer; `storage_pwrite()` writes into that buffer and
  `storage_sync()` is a no-op. Without `-P` the path is `<-o dir>/<name>`,
  never `/dev/disk/by-partlabel`. The files themselves are in the
  initramfs (RAM). The init mounts no storage.
- **init.c** (after report 2, before Bluetooth): checks the rproc,
  `/dev/qcom_rmtfs_mem1` and `modem.mdt`, lists QRTR services, starts
  tqftpserv and rmtfs (output to the report through a pipe; rmtfs'
  per-sector, per-packet and del_client lines only counted), writes
  `start` to the modem's remoteproc `state`, waits for `running`, lists
  the services 10 s later and again before the reboot.
  `doha.nomodem` on the command line skips all of it. So does any
  phone other than the one whose EFS is in the image:
  `stage-firmware.sh` writes that phone's serial (`EFS_SERIAL`, default
  from the `backup-<date>-<serial>` folder) to `/efs/serial`, and the
  init starts the modem only if the bootloader's `androidboot.serialno`
  matches. Otherwise a `fastboot boot` test on another G8 Plus (the
  Himax unit, say) would put the test unit's IMEI on the network.

**Never publish a `boot9-150*` image or the staged firmware
directory:** the ramdisk holds the test unit's EFS (IMEI, calibration).

## Notes

- Run 2 lost some rmtfs lines (`open modem_fs2`, the `alloc` line):
  `log_lines()` in `init.c` matched its "quiet" filters against the
  whole read buffer, so a sector line later in the same `read()` hid
  the current line. Fixed (match one line only); `boot9-150b` shows all
  three opens and the alloc at the carveout's address.
- WLFW (service 69, version 1, instance 0) is on node 0, port 103 in
  `boot9-150b`. ath10k snoc's QMI client looks for exactly that
  service, so for #151 the remaining pieces are on the host side. The
  `wifi@c800000` node with `wlan_msa_mem` and `qcom,msa-fixed-perm` is
  in patch 0011 already, enabled in the doha DT (0014). Done in #151
  (`WIFI.md`): firmware files, ath10k built in, and two fixes
  (`qcom,msa-fixed-perm` dropped, no quiet mode).
- The rest of the modem's wishes (missing mcfg `.dig` files,
  `datablock`, `imei_sv`, firewall ruleset) are listed above; none
  stops the boot. Mobile data needs IPA (done in #197, below), calls and SMS QMI
  userspace: not part of #150.

## IPA (mobile data path, #197)

Mobile data on SM6125 goes through the IPA (IP Accelerator, v4.2),
which sits between the modem and the `rmnet` network devices. Patches
0062 (binding), 0063 (SoC node) and 0064 (enable it on doha). The mainline
driver is reused through the `qcom,sc7180-ipa` compatible; the SM6125
compatible comes first in the list.

Node `ipa@5840000` (`sm6125.dtsi`), where the values come from:

- Registers, from the downstream DT: IPA register block at 0x5840000,
  shared RAM at 0x5847000 (size 0x2000), GSI at 0x5804000.
- Interrupts: IPA 257 and GSI 259 (downstream numbers), the trigger
  types are copied from SC7180 (edge rising for the IPA, level high for
  the GSI), because downstream sets none.
- SMMU stream ids 0xe0 (AP) and 0xe2 (microcontroller), the clock
  `RPM_SMD_IPA_CLK`, interconnect paths (EBI, OCIMEM, config) and the
  SMP2P entries: all from the downstream DT.
- Memory region `ipa_fw_mem`. `qcom,gsi-loader = "self"`: the AP loads
  the firmware, as downstream's `ipa_fws` PIL node did (PAS id 0xf).
- The modem's tables sit in IMEM at 0xc123000, size 0x2000 (the
  downstream IPA SMMU mapping), described as a partial `sm6125-imem`
  node because the start of IMEM is not known.

Values that were guesses before the hardware test and are now
confirmed (m9c-197a, 2026-12-13, `<test-unit>`, logs in
`~/doha/mainline/logs/m9c-197a/`): both interrupts fire (they are in
`/proc/interrupts` and the probe runs), the firmware authenticates, and
the IMEM table address works, because the modem completed the IPA
handshake (`received modem starting event`, then `modem running event`,
then `remoteproc0: modem is now up`). QRTR lists service 49 (IPA control).
`rmnet_ipa0` appears and is DOWN. No modem crash or restart.

Not tested: an actual data session. That needs a SIM with a data plan and an
explicit go-ahead (mobile data rules in `CLAUDE.md`), plus the userspace
side (QMI WDS, rmnet setup).

Firmware: `ipa_fws.mdt` and `.b00`-`.b04` come from the stock modem
partition's `/image`, like the modem's own files. `stage-firmware.sh`
stages them (with `FW_MODEM=1`) into
`lib/firmware/qcom/sm6125/motorola/doha/`. They are Qualcomm/Motorola
firmware and are never committed. Config: `CONFIG_QCOM_IPA=y` and
`CONFIG_RMNET=y` in `config-doha.fragment` (the arm64 defconfig has them
as modules, and the initramfs does not load modules).

## Android (M7b, #184)

The modem under Android init in the mainline product
(`mainline/android/`, ANDROID-USERSPACE.md section 18), the same
services as the test init above, with one difference that matters: **no
EFS in the image**. rmtfs reads each phone's own EFS partitions.

Tested 2026-12-05 on `<test-unit>` (XT2019-1, no SIM), build
`m7b-184a` (kernel unchanged), unattended: `test-boot.sh run ... super`,
then `test-boot.sh modem m7b-184a-run1` at 71 s (logs in
`~/doha/mainline/logs/m7b-184a-run1/`: `modem.txt`,
`qrtr-lookup.txt`, `logcat.txt`, `dmesg.txt`).

```
36.0 s  init: processing action (post-fs-data) from (/vendor/etc/init/doha-modem.rc:35)
38.5 s  doha-rmtfs-prep: EFS partitions read-only, slot b
49.2 s  init: starting service 'vendor.rmtfs'...
49.8 s  remoteproc remoteproc0: powering up modem
51.7 s  remoteproc remoteproc0: remote processor modem is now up
        rmtfs: [RMTFS] open /boot/modem_fs1 => 0 (0:0)
        rmtfs: [RMTFS] open /boot/modem_fs2 => 1 (0:0)
        rmtfs: [storage] failed to open '/dev/block/by-name/fsg' ... (then fsg_b:)
        rmtfs: [RMTFS] open /boot/modem_fsg => 2 (0:0)
        rmtfs: [RMTFS] alloc 0, 2097152 => 0xf4201000 (0:0)
54.1 s  ath10k_snoc c800000.wifi: qmi chip_id 0x120 chip_family 0x4007 board_id 0xff soc_id 0x40670000
57.0 s  ath10k_snoc c800000.wifi: htt-ver 3.79 wmi-op 4 htt-op 3 cal file max-sta 32 raw 0 hwcrypto 1
```

- **The modem runs under Android init**: remoteproc0 `running` with
  `qcom/sm6125/motorola/doha/modem.mdt` from `/vendor/firmware`, still
  `running` a minute later and at 267 s; no crash, SSR or `PDM:` line.
  rmtfs and tqftpserv kept their pids. ADSP and CDSP stay offline (no
  firmware in the product; their own tickets).
- **rmtfs served the EFS from the phone's partitions**: the three opens
  and the allocation at the carveout, as with the test init; rmtfs ran
  as `rmtfs -r -P -o /dev/block/by-name -S b -s -v`. `fsg` resolved to
  `fsg_b` (the boot slot; identical to `fsg_a`).
- **EFS untouched**: `blockdev --getro` is 1 for modemst1, modemst2,
  fsc, fsg_a and fsg_b, and their sha256 didn't change over the test
  minute (compared on the phone, not printed). No write requests reached
  rmtfs in that time.
- **tqftpserv served** `wlanmdsp.mbn` (asked as
  `/readonly/vendor/firmware_mnt/image/wlanmdsp.mbn`, 3 times) and the
  `/readwrite` files (`dhob_report.txt`, `mcfg.tmp`; created under
  `/data/vendor/tmp/tqftpserv`). It doesn't have what it didn't have
  for #150 either (the `modem_pr/mcfg/...dig` paths, `datablock/*`,
  `mot_rfs/imei_sv`, `ota_firewall/ruleset`, `ticf.bin`, the first
  read of each `/readwrite` file); none stopped the boot.
- **QRTR**: `qrtr-lookup` lists 43 services, 40 on node 0 (the modem):
  NAS, WDS, DMS, UIM, Voice, WMS, IMS QMI priv, PDC, IPA control,
  Location, the modem EFS service, Time, Coexistence and **WLFW (69, port
  103)**, plus the kernel's own (service registry locator on node 1).
- **wlan0 appears** from ath10k_snoc 2.3 s after the modem is up
  (`/sys/class/net/wlan0`, device `c800000.wifi`, down: nothing brings
  it up yet, no Wi-Fi HAL; M7c). Same firmware and board data lines as
  WIFI.md; random MAC as there.
- No mobile data: no RIL talks to the modem, no `rmnet` interface, no
  address except `dummy0`'s link-local, `dumpsys connectivity` lists no
  mobile network.
- `sys.boot_completed=1` by 151 s, as in M5/M7a.
- `m7b-184b` (review fixes: `stdio_logcat.c` drains its pipes at exit,
  stricter EFS check in `container-build.sh`), run `m7b-184b-run1`:
  the same, modem up at ~50 s, rmtfs' three opens and the alloc, EFS
  ro=1 and unchanged, 40 modem services with WLFW, `wlan0`, no crash.
  An early-exit test (`rmtfs -Z`, `tqftpserv -Z` with stdio on
  `/dev/null`) put their error lines in logcat.

Timing note: init ran the `efs_ro && tqftpserv=running` trigger 10 s
after both were true (probably queued behind the rest of
`post-fs-data`; not looked into); the modem is still up long before
anything needs it.

**Variant safety and publishing.** The EFS comes from each phone, so
the image holds no IMEI or calibration and has no serial check: on
another doha it serves that phone's own EFS, read only. Untested on
other units. The modem firmware in `/vendor` is the test unit's
(`modem_a` backup); every doha should run the same Motorola firmware
with its own EFS, but a unit on a different modem firmware release would
pair its EFS with this firmware (untested; with `-r` nothing it does is
written back). Mounting each phone's `modem_<slot>` instead, like the
4.14 build's `/vendor/firmware_mnt`, would remove that and the firmware
from the image; not done. The images still carry Qualcomm/Motorola
firmware (as since M5): don't publish them.

### How it works

- **Binaries** (`mainline/android/modem/Android.bp`): rmtfs, tqftpserv
  and qrtr-lookup from linux-msm, built by Soong as vendor binaries at
  the commits in `mainline/userspace/pins.txt` (the same pins as the
  test init's static builds; `build-userspace.sh` reads that file too).
  Note: `pins.txt` points `qcom-open-daemons` at the LAN Forgejo URL
  (`<private-forgejo>/...`), so it only resolves on the build host.
  `build.sh sync` puts `modem/` and the sources (`git archive` of the
  pinned commits, from `~/android/doha-userspace-src`, cloned if
  missing) into `device/motorola/amogus_doha_mainline-modem/` of the
  tree, without upstream's `Android.bp` files: ours links libqrtr
  statically (`libqrtr_doha`, so no generic `libqrtr.so` name in
  `/vendor/lib64`), sets `-DANDROID` (rmtfs takes the sysfs path to
  `/dev/qcom_rmtfs_mem1`; tqftpserv serves `/vendor/firmware` and keeps
  `/readwrite` in `/data/vendor/tmp/tqftpserv`) and adds
  `stdio_logcat.c`: a constructor that, only when stdout is `/dev/null`
  (i.e. under init), sends stdout and stderr to logcat line by line,
  tagged `rmtfs` / `tqftpserv`; at exit it waits for the pipes to drain,
  so a daemon's last error isn't lost. A Soong namespace keeps the names local.
  qrtr-ns and pd-mapper aren't needed: both are in the kernel.
- **Init** (`modem/doha-modem.rc`), at `post-fs-data` (tqftpserv needs
  `/data`): `mkdir /data/vendor/tmp`, start `vendor.tqftpserv` and the
  oneshot `vendor.doha_rmtfs_prep`; once tqftpserv runs and the prep
  has set `vendor.doha.efs_ro=1`, start `vendor.rmtfs`:
  `rmtfs -r -P -o /dev/block/by-name -S <slot> -s -v`. With `-s` rmtfs
  finds the MPSS remoteproc itself (modalias `-mpss-pas`), writes
  `start` once it serves, and `stop` when it exits on SIGTERM/SIGINT.
  init's `stop` and a crash kill it with SIGKILL: the modem then keeps
  running without an EFS server until init restarts rmtfs, whose
  `start` fails harmlessly (already running). All three run as
  root, as Qualcomm's `rmt_storage` and `tftp_server` do on stock;
  SELinux domains come with enforcing.
- **EFS safety, two layers.**
  1. `-r`: as checked for #150, `fd_open()` then only calls
     `storage_populate_shadow_buf()`, which opens the partition
     `O_RDONLY`, reads it whole into a `calloc`'d buffer and closes it;
     `storage_pwrite()` writes into that buffer, `storage_sync()` is a
     no-op. With `-P -o /dev/block/by-name` the path is
     `/dev/block/by-name/<partlabel>` (modemst1, modemst2, fsc, fsg; fsg
     is tried as `fsg`, then `fsg_<slot>`). Nothing else in rmtfs opens
     a block device.
  2. `doha-partition-ro` (`modem/doha-partition-ro.sh`, at
     `post-fs`) sets the kernel's read-only flag (`blockdev
     --setro`) on persist, modemst1, modemst2, fsc, fsg_a and fsg_b, and
     `vendor.doha.ro.<name>=1` for each that took it. init mounts persist
     and fsg only then: on a writable device even a `ro,noload` ext4
     mount writes when there are orphan inodes.
     `doha-rmtfs-prep` checks it with `--getro`; only then does it set
     `vendor.doha.efs_ro=1`, so if any partition isn't read-only
     rmtfs and the modem stay off. With the flag the block layer refuses
     writes (`EPERM`), should rmtfs ever run without `-r`. The flag
     lasts until the next reboot. It also passes the slot to `-S`
     (`ro.boot.slot_suffix` without the underscore).
  `fsg_a` and `fsg_b` are identical on the test unit (backup hashes),
  as are `modem_a` and `modem_b`.
- **Firmware**, staged by `build.sh sync` like the zap shader
  (`stage-firmware.sh` with `FW_MODEM=1 FW_EFS=0 FW_WIFI=1`; the new
  `FW_EFS=0` leaves out the EFS copies and the serial, and `sync` stops
  if an `efs/` directory shows up anyway): `modem.mdt` + `.bNN`, the
  files tqftpserv serves (`mcfg_*.mbn`, `mbn_*`, `modemr/modemuw.jsn`,
  `wlanmdsp.mbn`) in `/vendor/firmware/qcom/sm6125/motorola/doha/`
  (the DT's `firmware-name` directory; tqftpserv looks in modem.mdt's
  directory under `firmware_class.path`), and ath10k's `firmware-5.bin`
  and `board-2.bin` in `/vendor/firmware/ath10k/WCN3990/hw1.0/`.
  `container-build.sh` checks they are in the build, and that no file
  named like an EFS image (`modem_fs*`, `modemst1`, `fsg_*`, `efs`) is.
- **Kernel:** unchanged (M5's `Image.gz` `f2f0ebde...`): rmtfs memory,
  QRTR, PD mapper and ath10k_snoc were built in since #150/#151.

### Bringing the modem online (#222)

Problem: the modem booted and published its QMI services, but reported
operating mode "offline" (3) right after start-up, refused Set Operating
Mode to online (QMI error 52) and so `mRadioPowerState` stayed 0.

**Cause: SMEM item 134.** Motorola's modem firmware reads a "unit info"
structure from SMEM vendor item 134 (device and radio name, carrier,
baseband, hardware revision, power-up reason, serial number). Motorola's
downstream kernel allocates and fills it before the modem starts; mainline
leaves it missing. Kernel patch 0072 (`CONFIG_QCOM_MMI_UNIT_INFO=y`, ported
from Motorola's `mmi_unit_info.c`, GPL-2.0) allocates 1024 bytes for item
134 and fills version 3 from `/chosen` and the command line, at
late_initcall (before the userspace start of the modem). The serial number
and barcode are never logged. With it the modem goes online; image
m9a-222i is the first one built from the clean series, tested without SIM.

What else is in place (each is needed on its own merits, none was the
cause):
- **persist rfs copy** (`doha-modem-rfs`): the modem asks tqftpserv for
  `/readwrite/` files, which on stock and LineageOS are persist's
  `rfs/msm/mpss/`. `doha-modem-rfs` (run from `doha-modem.rc` before
  `start vendor.tqftpserv`, as uid 2903, the files' owner) copies that directory from the phone's own
  persist into tqftpserv's directory, only when it is empty (first boot
  after a wipe). Upstream precedent: linux-msm/tqftpserv #41/#55,
  postmarketOS `moto-modem-rfs-setup`.
- **FSG image via rmtfs**: `fsg_a`/`fsg_b` are ext4 filesystems holding
  gzipped images `<device>[_dsds]_<radio>.img.gz`; stock's rmt_storage
  serves the gunzipped image as `/boot/modem_fsg`, while rmtfs served the
  raw ext4. `doha-modem.rc` mounts `fsg_<slot>` at `/mnt/vendor/fsg`;
  `doha-rmtfs-prep` picks the image from `ro.boot.device`, `ro.boot.dualsim` (adds `dsds_`)
  and `ro.boot.radio` (lower-cased; `ro.boot.fsg-id` variant first) and
  puts the unpacked image (a RAM copy, ~110 KB) in `/mnt/vendor/rmtfs`
  next to symlinks for `modemst1`, `modemst2`, `fsc`; rmtfs runs
  `-r -P -o /mnt/vendor/rmtfs -s -v`. Unknown radio or no match is logged
  and the raw partition stays; no other region's image is guessed.
  `modem/tqftpserv-fsg.patch` (applied by build.sh to the pinned tqftpserv)
  makes `/readonly/vendor/fsg/<x>` open `/mnt/vendor/fsg/<x>` read-only,
  after the usual `..` check, for the customer MBNs the modem asks for.

Tried and dropped:
- **MBN digests, then the whole mcfg tree under `modem_pr/`** (m9a-222d,
  -222e). The modem asks for `modem_pr/mcfg/configs/mcfg_{hw,sw}/` digests
  and lists, then every MBN the lists name. The partition holds them flat
  (`mcfg_hw.mbn`, `mcfg_sw.mbn`, no per-carrier MBNs), so
  `stage-firmware.sh` copied the one generic MBN to about 400 list paths.
  The modem opened them all and stayed offline: it was a guess and did not
  address the cause. Removed once item 134 brought the modem online
  without it. If a SIM run shows the modem needs carrier configurations
  it will ask for them again (tqftpserv logs the misses); a variant's
  carrier files would then be served from its own partition.
- **Mounting NON-HLOS** at `/vendor/firmware_mnt`: the pinned tqftpserv
  only reads the remoteproc firmware directory, so it would serve
  nothing without a patch.
- `ota_firewall/ruleset`, `ticf.bin`, `datablock/slid_00` are not on the
  modem partition nor in persist's top level (names only checked); the
  misses are expected and harmless.

Safety (persist holds per-device calibration and IDs, EFS the IMEI):
- `blockdev --setro` on persist, modemst1, modemst2, fsc, fsg_a, fsg_b,
  each checked with `--getro` before use; if one can't be made read-only,
  `vendor.doha.efs_ro` stays unset and rmtfs and the modem stay off. The
  flag lasts until reboot; the block layer refuses writes (EPERM).
- init mounts persist `ext4 ro,noload,nosuid,nodev,noexec` (`noload`:
  no journal replay, which would write) at `/mnt/vendor/persist-ro`
  (0700), `doha-modem-rfs` copies, init unmounts. fsg is mounted
  `ro,noload`. Since #231 only init mounts: the platform's SELinux rules
  forbid it to vendor services, as they do `CAP_DAC_OVERRIDE`.
- SELinux (#231): a neverallow in `sepolicy/vendor/doha_modem.te` stops
  the build if any domain (except `su` on test builds) may write persist
  or the EFS partitions.
- rmtfs always runs with `-r`: it reads the EFS partitions into RAM and
  its writes never reach storage.
- `doha-modem-rfs` logs only the entry count, never names or contents.

Variants: each phone reads its own persist and fsg, so XT2019-1/-2,
single/dual SIM and ROW/ROWN/LATAM pick their own files; the unit-info
fields come from the boot loader's own `/chosen` and command line. Only
the test unit (XT2019-1, ROWN, dual SIM) is tested.

SIM provisioning (#222, qcom-open-daemons `radio-hal-222e`): once the modem
is online, radio-hal-open activates the USIM application itself through a
UIM provisioning session (logical channels and PIN lock included), because
nothing else on mainline does it; without it the modem reports no SIM.

## SIM session of 2026-12-16 (#222, #228, #251, #267, #268)

Image p1216d, test unit, with the owner and a SIM in. Logs:
`~/doha/mainline/logs/sim-session-2026-12-16/` (`results.txt`). Mobile data
stayed off throughout. The session script (`sim-session/`) reported its own
brightness check as FAIL because it read the wrong level; that check was
redone by hand (see `LCDB.md`). The table is what was seen; the owner's
ear and eye were the instrument for the call and SMS lines.

**Update, later on 2026-12-16 (image p1219c):** calls have sound both ways,
on the loudspeaker and on the earpiece, and hanging up on this phone works.
The table below stays as the record of p1216d; for call audio, go by
`AUDIO.md`, "Call audio on Android".

| Area | Result | Note |
|---|---|---|
| Registration (#222) | **works** | Home LTE about 2 s after the USIM became active; still registered minutes later. The modem reports data-centric usage after Android pushes the overlay value `config_default_cellular_usage_setting=2` (it was voice-centric before). |
| Outgoing call (#267) | **works** | The other phone rang, the call connected, and it ended here within half a second after the other side hung up. |
| Incoming call (#267) | **rings** | Rings, stops when the caller hangs up. Not answered. |
| Network during a call | as expected | Falls back from LTE to UMTS/HSPA for the call and returns to LTE. |
| Hearing the other side (#268) | **works** | On the loudspeaker. |
| The other side hearing us (#268) | **failed, twice** | Confirmed in a second call. Cause found afterwards: no microphone bias (`AUDIO.md` section 11). **Works since p1219c**, see the update above. |
| SMS send (#228) | **works** | Sent from the Messaging app, arrived on the owner's phone, marked as sent. |
| SIM inserted while running (#251) | **works** | No "restart device" dialog; card state error, absent, present; LOADED with the SIM's name about 20 s later. |
| SIM removed while running (#251) | **works, with a flaw** | No dialog, card absent at once, name cleared, no crash. 13 s later the modem reports card state error code 3 with no applications and Android shows `CARD_IO_ERROR` instead of `ABSENT`. The same happens when the phone starts without a SIM. Code 3 is probably "no ATR received" in libqmi (to check). Proposed: report that combination as absent; downside, a dead SIM would also show as absent. |
| Network name | **flaw** | `gsm.operator.alpha` has garbage bytes, probably a text-encoding fault in the radio service. The SIM's own name is fine. |

**Not tested in this session** (a list, not a failure):

- answering an incoming call, rejecting one;
- receiving an SMS, and sending to a non-existing number;
- alarm and keys (#256). Mobile data works since p1221a (#229); when it is
  allowed: ANDROID-USERSPACE.md, section 26;
- putting the SIM back after removing it (#251);
- registration with another SIM (the earlier LTE drop after about 16 s),
  and after 15 minutes or airplane mode on and off;
- the card-state-to-absent fix.

Done since, on p1219c: the far side hearing us, hanging up on this phone,
the earpiece and the speakerphone button.

Only the test unit (XT2019-1, dual SIM) and one SIM were used.

## Emergency calls (#295)

**Cause of "112 doesn't work".** Android sends every emergency number
(112 with or without a SIM, 911, and the SIM's own) through
`IRadioVoice.emergencyDial`, never through `dial`. Up to qcom-open-daemons
`1d33776` (the pin of images up to p1221f) that request was a generated
stub answering `REQUEST_NOT_SUPPORTED` (`daemons/radio-hal/src/hal/generated.rs`
line 547 there). `GsmCdmaCallTracker` only polls the call list after a dial
error, so the call simply looks ended; there is no retry and no fallback to
`dial`. The modem itself does camp without a SIM (`NotRegMtSearchingOpEm`
in `logs/p1219c`, `m224-run25`), which is why Android offered the
emergency dialer. Design: `~/doha/mainline/m5-orchestration/research/emergency-267.md`.

**Fix, on qcom-open-daemons branch `ecall-295`** (`3463793`, `c9456e1`;
pinned since p1221w): `emergencyDial` sends QMI Voice Dial Call with
the bare number (no `*31#`) and call type TLV 0x10 = 9 (libqmi
`QMI_VOICE_CALL_TYPE_EMERGENCY`). A test call from Android's emergency
number test mode (`isTesting`) is always a normal call, and refused for
emergency or short numbers. If the modem refuses the request format it
dials once more without the type; after a timeout the call list decides.
`dial` no longer puts a CLIR prefix in front of 112 or 911. Details:
`daemons/radio-hal/README.md` there, "Emergency calls".

**Still a no-go in test images.** The emergency call guard (`qmi::guard`)
stays on, so there `emergencyDial` still answers `OPERATION_NOT_ALLOWED`
and sends nothing; only a test-mode call to an ordinary number goes out.
112 can work only in a build with the guard off, which is the owner's
decision. Keep `config_dohaNoEmergencyCallsOnlyText` until then.

**Verified on the host only:** host tests of `qmi`, `ril-core` and
`radio-hal-open` (the plan table, the bytes `01 03 00 "112" 10 01 00 09`,
the fallback and timeout paths against a scripted dialer, and on the
simulated modem with the guard on: no emergency call and no emergency
number reach it); the Android type check (`gen/typecheck-android.sh`) passes.

**Open:**
- Waiting for service after the radio is switched on. From airplane mode
  Android dials as soon as the radio is on (`TelephonyConnectionService`
  `isOkToCall` leaves this to `emergencyDial` on radio HAL 1.4 and later),
  so the first dial may meet a modem without a cell.
- A Voice client of its own for emergencies: today the service waits for
  DMS, NAS, UIM and WMS before Voice attaches, and one lock serialises all
  requests (5 s each).
- `getLastCallFailCause`, so a failed 112 shows as failed.
- The SIM's EF_ECC numbers (none are sent; Android then uses 112/911 and
  its country database).
- No 112 where only LTE is in reach, until VoLTE works.

**Phone test of image p1221w (2026-12-18, no SIM; logs
`logs/p1221w/phone/D-guard.txt`, `E/`):** pin `22201e6` (`1d33776` plus
`sim-approve-306` and `ecall-295`; 106 radio-hal tests). The guard message
`emergency call guard ON` is in the log, but only after a restart of the
radio service. At boot it is logged before logd is up, so a grep of the boot
log can miss it; step 1 of the test plan below must restart the service
(or look at its behaviour) instead of relying on the boot log. The
emergency dialer opens, nothing was dialled, and nothing went to the modem.
The owner-approved test plan with a SIM (steps 1 to 3) is still pending.

**Can't be shown safely:** that this modem accepts call type 9, that a
network takes the call (with or without a SIM), and that the emergency
centre hears the caller. Never dial an emergency number as a test, and
never run the radio VTS (it dials 911).

**Test plan (needs the owner's approval, guard on, any SIM,
no mobile data needed):**
1. Image with the new pin; check that the log has `emergency call guard ON`.
   Stop if it is missing.
2. `adb shell cmd phone emergency-number-test-mode -a <owner's own full
   number>` (a full number of the owner, at least 7 digits, never a short
   code), then dial it from the dialer. Expect the log line
   `emergency dial: plan normal, ... testing true` and the owner's phone
   ringing; the modem's call list must show call type 0. Any other plan or
   type: hang up and stop. Repeat from the lock screen's emergency dialer.
3. Hang up, then `cmd phone emergency-number-test-mode -c` and check with
   `-p` that the list is empty.
4. Without a SIM: dial nothing; only check that the registration is
   `..Em` and the emergency dialer opens.
A real 112 call (guard off) is not part of this plan; only the owner can
decide on it.
