# doha on mainline Linux: Wi-Fi (WCN3950, ath10k snoc)

Ticket #151, part of #87. In the Android product the modem and with
it `wlan0` come up since M7b (#184, `MODEM.md` "Android"); Wi-Fi in
Android (HAL, supplicant, scans) since M7c (#186, section "Android"
below). Needs the modem (#150, `MODEM.md`): on
SM6125 the WLAN firmware runs in the modem as a protection domain and
talks to the host over QMI (WLFW, QRTR service 69); the WLAN core's
copy engines sit at 0xc800000 and are driven by `ath10k_snoc`.

## Result

Tested 2026-12-04 on `<test-unit>` (XT2019-1, no SIM), `fastboot boot`
only; every run took its 180 s and rebooted into LineageOS by itself.
Logs in `~/doha/mainline/logs/hw/` (`boot10-151a` ... `boot10-151f`):

| image | change | result |
|---|---|---|
| `151a` | first try | modem XPU violation once ath10k sent the board data, ~160 modem crash/recovery loops |
| `151b` | patch 0039 (MSA hyp-assigned) | `wlan0` registers; the WLAN firmware crashes at interface up |
| `151c` | 151b with `ATH10K_DEBUG` and the WMI debug mask (diagnostic only) | last command before the crash: `WMI_PDEV_SET_QUIET_MODE` |
| `151d` | patch 0040 (no quiet mode) | interface up, passive scan: 2 BSSes |
| `151e` | active scan (wildcard SSID) | interface up, scan done in 3 s, 2 BSSes |
| `151f` | after the review fixes (log filter, time budget, counts, cooling states) | scan done in 3 s, 3 BSSes (2412 MHz: 2, 2437 MHz: 1), strongest -81 dBm |

```
ath10k_snoc c800000.wifi: qmi chip_id 0x120 chip_family 0x4007 board_id 0xff soc_id 0x40670000
ath10k_snoc c800000.wifi: qmi fw_version 0x302e01d3 fw_build_timestamp 2021-07-28 22:56 fw_build_id QC_IMAGE_VERSION_STRING=WLAN.HL.3.0.2-00467-...
ath10k_snoc c800000.wifi: firmware ver  api 5 features wowlan,mgmt-tx-by-reference,non-bmi crc32 b3d4b790
ath10k_snoc c800000.wifi: htt-ver 3.79 wmi-op 4 htt-op 3 cal file max-sta 32 raw 0 hwcrypto 1
doha5: wifi: wlan0 up (SIOCSIFFLAGS IFF_UP), errno 0
doha5: wifi: scan 1: done (0) after 3 s
doha5: wifi: scan results: 2 BSS(es): 2 at 2.4 GHz, 0 at 5 GHz, 0 at 6 GHz; 0 hidden; strongest -80 dBm
doha5: wifi: channels (MHz:BSSes) 2412:2
```

- `wlan0` exists about 4.5 s after the modem start (ath10k probes
  the firmware once at registration), so it's there when the init
  looks, 10 s after the start.
- **The scan matches LineageOS.** Right after the run, LineageOS on the
  same spot listed 3 BSSes: 2 on 2412 MHz too (-76/-77 dBm) and
  one on 5520 MHz. Mainline doesn't scan 5520 MHz: with no regulatory
  database and `ath` mapping the empty EEPROM regdomain to US without
  DFS, only 5180-5320 and 5745-5845 MHz are enabled.
- No modem crash, no `PDM:` line, no XPU fault in 151d-151f; after
  each run LineageOS reports the baseband as before.
- The MAC address is random at every boot (`invalid MAC address;
  choosing random`): on Android, cnss-daemon asks the modem (DMS) for
  it, and that failed on LineageOS too. Fine for a scan.
- `chan info: invalid frequency 0 (idx 41 out of bounds)` twice per
  scan: the firmware sends a channel info event without a frequency;
  only survey data is affected.
- `cfg80211: failed to load regulatory.db`: none in the initramfs.

Not done: association (needs wpa_supplicant and credentials, kept out
of these images on purpose), a stable MAC address, DFS channels,
regulatory.db.

## Which chip and which files

- **The chip is a WCN3950** (as for Bluetooth, `BLUETOOTH.md`): WLFW
  reports `chip_id 0x120 chip_family 0x4007 board_id 0xff soc_id
  0x40670000`; the same values are in the downstream driver's
  `/sys/kernel/debug/icnss/stats` on LineageOS. ath10k has no separate
  WCN3950 entry: `qcom,wcn3990-wifi` covers the family, as on the
  QRB2210 RB1 (also a WCN3950).
- **WLAN firmware**: Motorola's `wlanmdsp.mbn` from the modem
  partition (`WLAN.HL.3.0.2-00467`), served to the modem by tqftpserv
  since #150. It must match the modem firmware, so linux-firmware's
  `wlanmdsp.mbn` (HL.2.0 for SDM845, HL.3.3.7 for QCM2290) isn't used.
- **`firmware-5.bin`**: for this family it holds no code, only the
  WMI/HTT interface versions and feature flags. linux-firmware's
  generic `ath10k/WCN3990/hw1.0/firmware-5.bin` (WMI TLV, HTT TLV,
  features WOWLAN, MGMT_TX_BY_REF, NON_BMI), as the SM6115 boards use.
  The `qcm2290/` variant adds SINGLE_CHAN_INFO_PER_CHANNEL, which only
  changes how channel survey events are paired; not needed for a scan.
  Staged from the host's `/lib/firmware` (`LINUX_FIRMWARE`).
- **`board-2.bin`**: ath10k downloads the board data itself (QMI BDF
  download), as Motorola's `cnss-daemon_moto` does on Android. The
  daemon picks `bdwlan_<ro.boot.device>_<...>.bin` from the modem
  partition; its table maps `doha` to `ipa` (internal PA), so
  `bdwlan_doha_ipa.bin`. The four doha files (`_ipa`, `_Argentina`,
  `_Brazil`, `_India`) are byte-identical, so the region of a unit
  makes no difference. `stage-firmware.sh` wraps it with
  `ath10k-board2.py` under the name ath10k looks for first:
  `bus=snoc,qmi-board-id=ff,qmi-chip-id=120,variant=Motorola_doha`
  (`qcom,calibration-variant` in the doha DT). The partition also
  holds the board files of other trinket phones (`rav`, `sofia*`,
  `bdwlan.<board id>`), which aren't used.

## Changes

- **Patch 0039** (`sm6125.dtsi`): drop `qcom,msa-fixed-perm` from the
  Wi-Fi node. With it, ath10k leaves the 2 MiB MSA region
  (`wlan_msa_mem`, 0x53300000) with HLOS; on doha the boot firmware
  doesn't hand it to the modem (it does on SM6115), so the modem died
  with `EX:kernel:0x0:modem_sec_xpu_I:0x19c` (an XPU violation) right
  after ath10k sent the board data, and again on each of ~160
  recoveries until the reboot (`boot10-151a`). The downstream trinket
  node has no `qcom,hyp_disabled`, i.e. icnss hyp-assigns the region
  to MSS_MSA, WLAN and WLAN_CE itself; without the property ath10k
  does the same.
- `config-doha.fragment`: `CFG80211`, `MAC80211`, `ATH10K`,
  `ATH10K_SNOC` built in (`=m` in defconfig; the init loads no
  modules).
- `stage-firmware.sh` (`FW_WIFI=1`, default with `FW_MODEM=1`):
  `ath10k/WCN3990/hw1.0/firmware-5.bin` and `board-2.bin`, above.
  Like all staged firmware, never in git.
- `init.c`, `wifi_up()` after the modem start: waits up to 30 s for
  `wlan0`, sets it up with `SIOCSIFFLAGS` (that starts the WLAN
  firmware), runs one nl80211 scan (`TRIGGER_SCAN`, waits for
  `NEW_SCAN_RESULTS` on the `scan` group, then `GET_SCAN`) and takes
  the interface down again. It reports counts only: BSSes per band,
  hidden SSIDs, the strongest signal and BSSes per channel; never an
  SSID or BSSID (the neighbours'). It configures no network and the
  image holds no credentials, so it can't associate. No `iw`: the
  init speaks nl80211 itself, so there's no libnl to build. The scan
  carries one wildcard SSID, so it's active (probe requests on the
  channels that allow it), like `iw scan`; without it nl80211 scans
  passively (151d).
- **Patch 0040** (`ath10k/thermal.c`): `ath10k_thermal_set_throttling()`
  returns early on WCN3990-family chips. At every interface up
  `ath10k_start()` sends `WMI_PDEV_SET_QUIET_MODE` (period 100,
  duration 0, disabled), and this firmware died 12 ms later with
  `EX:wlan_process:0x1:WLAN RT:0x208f:PC=0xb0006480`; the modem
  restarted the WLAN PD and the vdev create failed with -108. A
  OnePlus 7T (SM8150, WCN3990, WLAN.HL.3.2.0.c2) shows the same crash
  on quiet mode ("ath10k: skip quiet mode for WCN3990 to prevent
  firmware crash", ath10k list, April 2026). Its cooling device now
  offers no throttle states (max 0), so the thermal core doesn't count
  on throttling that can't happen. This covers every WCN3990-family
  chip; firmware that handles quiet mode can't be told apart.

## Variant safety

Tested on one unit (`<test-unit>`, XT2019-1). The modem, and with it
Wi-Fi, only starts on the phone whose EFS is in the image (serial
check, `MODEM.md`), so other units haven't run any of this. The board name depends
on the chip id the firmware reports: a G8 Plus with another WCN39xx
revision would find no board data and ath10k would stop there (no
Wi-Fi, nothing worse). The board file itself is the same for every
doha region (above). The MSA fix is SoC-level (downstream trinket.dtsi).

In the Android product (M7c) nothing Wi-Fi-specific is per unit: the
HAL, supplicant and regulatory database are generic, the modem reads
each phone's own EFS (`MODEM.md` "Android"), and the board data is the
same for every region. Untested on other units.

**Never publish a `boot10-151*` image:** like `boot9-150*`, the
ramdisk holds the test unit's EFS (IMEI, calibration).

## Android (M7c, #186)

Wi-Fi in the mainline Android product (`mainline/android/`,
ANDROID-USERSPACE.md section 19), on top of the modem under Android
init (M7b, `MODEM.md` "Android").

Tested 2026-12-05 on `<test-unit>` (XT2019-1, no SIM), builds
`m7c-186b` and `m7c-186c` (review fixes: the HAL waits for `wlan0`;
kernel unchanged from M5, `Image.gz` `f2f0ebde...`), unattended:
`test-boot.sh run ... super`, then after `sys.boot_completed`
`test-boot.sh wifi <run>` (runs `m7c-186b-run1..3`, `m7c-186c-run1`;
2, 1, 1 and 2 off/on cycles). Logs in
`~/doha/mainline/logs/m7c-186*/wifi.txt`. From `m7c-186c-run1`:

```
55.5 s  ath10k_snoc c800000.wifi: htt-ver 3.79 ...    (wlan0 registered)
56.1 s  doha-wifi-hal: wlan0 present (waited 11 s), starting the Wi-Fi HAL
        android.hardware.wifi-service: Wifi HAL started, Adding interface handle for wlan0
96   s  sys.boot_completed=1, "Wi-Fi is enabled"
set-wifi-enabled disabled: reached after 670 ms
set-wifi-enabled enabled: reached after 1429 ms
scan results: 3 BSS(es): 2 at 2.4 GHz, 1 at 5 GHz, 0 at 6 GHz; 3 fresh (age < 15 s); strongest -71 dBm
channels (MHz:BSSes) 5520:1 2412:2
kernel's own BSS list (iw scan dump): 3
```

- **Wi-Fi comes on at boot** (LineageOS's `def_wifi_on`, through the
  setup wizard) and with `cmd wifi set-wifi-enabled enabled` in
  1.3-1.7 s; off (state `disabled`, not just `disabling`) in 0.4-0.7 s.
  `cmd wifi status` can't tell `disabling` from `disabled`, so
  `wifi-check.sh` reads the state from `dumpsys wifi`; the first
  `m7c-186b` runs went by `cmd wifi status` and measured ~0.25 s, the
  start of `disabling`. `dumpsys wifi`: "Wi-Fi is enabled", client
  mode on `wlan0`, supplicant feature set (WPA3-SAE, OWE, DPP, ...).
- **Scans work through the framework**: `cmd wifi start-scan` then
  `list-scan-results` gave 3 BSSes (once 5, two more on 2437 MHz, one
  hidden), all fresh (age < 15 s), the same 3 the 4.14
  LineageOS sees on this spot (WIFI.md "Result"), **including the
  5520 MHz DFS channel** that the test init couldn't scan without a
  regulatory database. `iw reg get`: `country US: DFS-FCC` for the
  global domain and phy0, i.e. regulatory.db loaded and ath10k's hint
  (empty EEPROM regdomain mapped to US) applied; no "failed to load
  regulatory.db" line any more. The framework has no country code
  (`get-country-code` null: no SIM, no location source), so US stays.
- **Stable**: eight off/on cycles over the four runs, each with a
  fresh scan; the HAL kept its pid from boot to the end (~5 min), wpa_supplicant is
  a oneshot that exits with status 0 at each off and restarts at each
  on, as on any Android. No crash-buffer entry, no tombstone, no
  service killed by a signal, no WLAN firmware or modem crash.
- **MAC address** (#188, fixed by patch 0059): without it ath10k picks
  a random address at each boot (`invalid MAC address; choosing random`)
  and the framework stores that as the factory MAC
  (`wifi_sta_factory_mac_address`, read from the wiphy). Motorola's
  bootloader puts the phone's own addresses on the command line
  (`androidboot.wifimacaddr=<wlan0>,<second>`, ro.boot.wifimacaddr) and
  doesn't touch the DT, so patch 0059 parses the first one from
  `/chosen/bootargs` in `ath10k_core_probe_fw()` when
  `device_get_mac_address()` found none (a DT `local-mac-address` or NVMEM
  cell still wins). Every phone gets its own address from its own
  bootloader, nothing is hard-coded, and a missing or malformed argument
  falls back to the random one. Tried first and dropped: `ip link set
  wlan0 address` in `doha-wifi-hal` works for wlan0 but not for the
  wiphy's permanent address, which is what the framework stores as the
  factory MAC (stayed random). Checked on the test unit (build `w188c`,
  after a `/data` wipe): kernel log "using the MAC address from the
  bootloader's command line", wiphy and wlan0 `==` the bootloader's
  first address (`addr_assign_type` 0, permanent), the framework's
  factory MAC `==` the wiphy's, scans find networks and three Wi-Fi
  off/on cycles each scan again. Not tested on other units; the second
  address of the property is unused (no second interface). Android
  randomizes the MAC of each connection anyway (`MacRandomizationSetting
  = 2`). `wifi-check.sh` prints the verdicts only.
- **No neighbour data in the logs**: `wifi-check.sh` looks for every
  scanned BSSID and SSID in logcat and dmesg. Only the platform's
  `PasspointManager` debug line ("ANQP entry not found for:
  <BSSID>:...", 5-11 lines per run) holds one; `test-boot.sh` now drops
  it from every logcat it saves (and masks every MAC address there), and
  the saved `logcat.txt` files of these runs (taken at ~60 s, before the
  first scan) had none. The check runs at the end over the patterns of
  every scan of the run, and also over its own report (lines that would
  match are left out of it). The boot's own supplicant start (`-dd`
  until the framework lowers its level) was still in the buffer when
  the checks ran at ~100 s and showed no match.
- Noise, harmless: `setSuspendModeEnabled failed` from the supplicant
  at each screen change (a Qualcomm/Broadcom private driver command;
  our stub driver library has none), `Failed to get chip capabilities
  from legacy HAL: NOT_SUPPORTED` and `Failed to set DFS flag` from the
  goldfish legacy HAL, and ath10k's `chan info: invalid frequency 0`
  twice per scan (see "Result").

First build `m7c-186a` had the HAL but no wpa_supplicant rc: the
supplicant's init rc is only installed with
`WIFI_HIDL_UNIFIED_SUPPLICANT_SERVICE_RC_ENTRY := true` (the 4.14
product gets it from `device/motorola/common`). Without it
system_server's Wi-Fi thread waited forever for `ISupplicant/default`
and `cmd wifi` refused every command ("boot is not complete").

Not done (owner checks and follow-ups):
- **Connecting to a network**: failed at first (every station vdev
  start refused); fixed by patch 0058, see "Connecting (#190)" below.
- Hotspot (hostapd is installed, AP mode untested), Wi-Fi Direct and
  Passpoint (features not declared), suspend with Wi-Fi on (the
  product still holds a wake lock), SELinux (permissive).
- SELinux: policy written in #231 (ANDROID-USERSPACE.md section 24), not
  tested enforcing.

Owner check (connect): on the phone, Settings > Network & internet >
Internet, pick a network and type its password on the phone (never
over adb, and not into any file); check that it connects and a web
page loads; then "Forget" the network if it shouldn't stay. Tell the
agent only whether it connected, the band (2.4/5 GHz) and roughly how
fast pages load, not the network name.


### How it works

- **Wi-Fi HAL**: AOSP's AIDL `android.hardware.wifi-service`
  (`/vendor/bin/hw`, service `vendor.wifi_hal_legacy`, class hal),
  the same package the 4.14 product ships. Its vendor part, the
  "legacy HAL" `libwifi-hal.so`, is picked by `BOARD_WLAN_DEVICE`:
  unset it is `libwifi-hal-fallback`, whose init returns
  NOT_SUPPORTED, so `IWifi.start()` would always fail; Qualcomm's
  `qcwcn` speaks qcacld's `cld80211` vendor commands, which ath10k
  doesn't have. `BOARD_WLAN_DEVICE := emulator` links goldfish's
  `libwifi-hal-emu` (`device/generic/goldfish/wifi/wifi_hal`, ~1300
  lines), as Cuttlefish does: it lists `wlan0` (and `wlan1`) if
  `/sys/class/net/<name>` exists when Wi-Fi is started, reads link
  stats over rtnetlink and answers the rest with stubs (feature set 0,
  country code accepted and ignored, valid channels 2.4 GHz only for
  soft AP, packet filter (APF) kept in memory only). Nothing in it is
  specific to mac80211_hwsim. Scans and connections don't go through
  it: wificond (system) scans over nl80211, wpa_supplicant connects.
  `container-build.sh` checks that `libwifi-hal.so` carries the goldfish
  code (a stale Soong config would link the fallback silently).
- **The HAL waits for `wlan0`**: goldfish's legacy HAL lists the
  interfaces that exist when Wi-Fi is started and never looks again,
  and `wlan0` only appears once the modem's WLAN firmware is up. On a
  phone whose modem came up later than the framework's boot-time
  enable, Wi-Fi would fail until toggled. `rootdir/wifi/doha-wifi.rc`
  (`/vendor/etc/init/doha-wifi.rc`, parsed after the HAL's own rc in the
  same directory) redefines `vendor.wifi_hal_legacy` with `override`,
  `disabled`, and starts it when `doha-wifi-hal` is done: that waits up
  to 90 s for `/sys/class/net/wlan0` and logs one line to the kernel log.
  (Until #231 the script `exec`ed the HAL; the platform's SELinux rules
  let only init start one.) Meanwhile the framework waits for `IWifi`. Without
  `wlan0` after 90 s (no modem) the HAL starts anyway.
- **wpa_supplicant** and **hostapd** from `external/wpa_supplicant_8`
  (`/vendor/bin/hw`, started on demand through their AIDL `interface`
  lines), driver NL80211, no private driver library (stub;
  `BOARD_WPA_SUPPLICANT_DRIVER`, `BOARD_HOSTAPD_DRIVER`,
  `WPA_SUPPLICANT_VERSION` in BoardConfig.mk). Config: AOSP's template
  as `/vendor/etc/wifi/wpa_supplicant.conf` (copied to
  `/data/vendor/wifi/wpa/` on first start) and our
  `wpa_supplicant_overlay.conf` (`p2p_disabled=1`,
  `disable_scan_offload=1`). `init.doha.rc` makes
  `/data/vendor/wifi/wpa{,/sockets}`; hostapd's rc makes its own.
- **Features**: `android.hardware.wifi` only. Without it SystemServer
  doesn't start the Wi-Fi service at all. No `wifi.direct` (P2P untested
  on this firmware; ath10k would need a P2P-device interface) and no
  `wifi.passpoint` (needs a Passpoint network to test). The HAL's
  default interface combinations (STA + P2P, or AP) are left as they are.
- **Regulatory database**: `regulatory.db` and `regulatory.db.p7s` from
  upstream wireless-regdb, fetched by `mainline/firmware/fetch-regdb.sh`
  at `build.sh sync` time (release `2026.09.03` from
  `mirrors.edge.kernel.org/pub/software/network/wireless-regdb/`,
  sha256 pinned from that directory's signed `sha256sums.asc`, cached
  in `~/android/wireless-regdb`). Open data (ISC licence), not from the
  phone. The kernel has `CFG80211_REQUIRE_SIGNED_REGDB` with its
  built-in keys; this release is signed by wens, whose certificate is
  in `net/wireless/certs/` (checked with `openssl smime -verify` against
  the tarball's `wens.x509.pem` too). cfg80211 asks for the file once,
  at its `late_initcall` (~1 s), and if that fails it keeps the world
  domain until `iw reg reload`; so it goes into the ramdisk's
  `/lib/firmware` (like the Bluetooth firmware) and, for a reload, into
  `/vendor/firmware`. `stage-firmware.sh` takes it with `REGDB_DIR`.
- **Test**: `test-boot.sh wifi <run> [cycles]` pushes
  `mainline/android/wifi-check.sh` and runs it on the phone as root
  (output `wifi.txt`). It prints counts and yes/no verdicts only: no
  SSID, no BSSID and none of the phone's MAC addresses (those are
  compared on the phone), and it checks that no scanned BSSID or SSID
  appears in logcat or dmesg. It configures no network.

## Connecting (#190)

**Fixed on 2026-12-11** by patch 0058 (`ath10k`: start WCN3990 station
vdevs after the BSS peer), kernel branch `wifi-190-fix`, test unit
<test-unit>. Until then Wi-Fi scanned but never connected (owner check
2026-12-05): wpa_supplicant logged "SME: Authentication request to
the driver failed" and the kernel "vdev-start-response reports status
error: -1 (unknown)" and "failed to start vdev 0 ... -22".

### What was wrong

- **Only station vdevs fail.** On the same firmware a monitor vdev
  (`iw ... type monitor`, 2412 and 5180 MHz) and an AP vdev (`cmd wifi
  start-softap`, 2437 MHz 11ng-ht20) start without error. A station
  vdev fails in every phymode mac80211 tries: VHT80, HT40, HT20 and
  plain 11g on 2437 MHz (desktop test AP), VHT80 down to 11a on 5280 MHz
  (the owner's network). ath10k's warnings are rate-limited, so a log
  can look as if the last, legacy attempt worked: it didn't.
- **The order.** mac80211 assigns a station's channel context (ath10k
  starts the vdev there) before it adds the AP as a station (ath10k
  creates the peer there). qcacld, the vendor driver for this firmware,
  does it the other way round: `lim_process_mlm_post_join_suspend_link()`
  creates the BSS peer with `wma_add_bss_peer_sta()`, and only its
  callback switches the channel, i.e. sends the vdev start. This
  firmware (`WLAN.HL.3.0.2-00467`) refuses a station vdev start without
  that peer. ath11k has the same rule for its HL-family chips
  (`hw_params.vdev_start_delay`).
- **The fix**: `hw_params.start_sta_vdev_after_peer` (set for WCN3990):
  assigning a station's channel context only marks the start as
  pending, and `ath10k_sta_state()` starts the vdev right after it has
  created the BSS peer (not for TDLS peers). A context removed while the
  start is pending has nothing to stop.
- Other WCN3990-family firmware connects with ath10k's normal order
  (SDM845's HL.2.0 for years; SM8150's HL.3.2 per the ath10k list,
  March 2026). qcacld uses the peer-first order with all of them, so
  the flag covers the family; only doha's firmware has run it.
  Kernel bugzilla 217748 (Qualcomm RB1, QRB2210) shows the same chip
  (`chip_id 0x120 chip_family 0x4007 board_id 0xff soc_id 0x40670000`)
  working with ath10k's normal order on WLAN.HL.3.3.7, so the rule
  comes with the older HL.3.0.2 firmware, not with the WCN3950 itself.
  That bug's one complaint is our "chan info: invalid frequency 0 (idx
  41 out of bounds)" line; linux-firmware's `qcm2290/` firmware-5.bin
  answers it with SINGLE_CHAN_INFO_PER_CHANNEL (untested here; branch
  `wifi-190` can try it with `ath10k_core.fw_features_set=0x100000`).

Ruled out on the way (kernel branch `wifi-190`, test-only switches
under `/sys/module/ath10k_core/parameters/`, none made a difference):
the random MAC address (with the boot loader's address, #188, it
fails the same), the regulatory domain sent to the firmware
(`eeprom_rd`, `skip_pdev_regdomain`), the per-band tx/rx streams
qcacld sends at vdev create (`txrx_streams`), preferred streams in the
vdev start (`start_streams`), and the beacon interval and DTIM, which
ath10k sends as 0 for a station (`sta_bcn_fallback`; qcacld sends the
AP's). The fix itself was first tried as `sta_peer_first` there.

### Result (image `w190f`, kernel `Image.gz` sha256 `3e564849...`)

`wifi-connect-check.sh`, run `w190f-run1` (`~/doha/mainline/logs/`):

| check | result |
|---|---|
| owner's network after boot | connected, 5280 MHz VHT80 NSS 1, rx 130 Mbit/s (VHT-MCS 3), validated by Android's connectivity check |
| Wi-Fi off/on, 3 cycles | reconnected after 6, 6 and 8 s, VHT80 each time |
| desktop test AP (open, 2437 MHz HT20) | DHCP address after 12 s, ping to the host 5/5, rx MCS 3 |
| soft AP (`cmd wifi start-softap`) | still starts and stops |
| vdev start errors | 0 |

`https://example.com` in the browser got as far as the TLS lock in the
address bar, but the page area stayed black: a WebView drawing
problem, not Wi-Fi (Android's own HTTP check passed, and so did a
ping to 1.1.1.1).

Left over:
- ~~Each disconnect takes 3 s longer~~ ("failed to install key for
  vdev 0 peer ...: -110"): fixed by patch 0060, see "Disconnect delay
  (#206)" below.
- Only tested on this unit and one firmware version; patch 0058 changes
  nothing outside the WCN3990 family.

### How to test without anyone's password

- **Test AP on the build host**: `mainline/android/wifi-ap/run-ap.sh
  start` runs hostapd and dnsmasq in a `--net=host` container with
  `NET_ADMIN` (no sudo) on the host's otherwise unused Wi-Fi card
  (`IFACE`, default `wlp11s0`, a RTL8852BE): open network
  `doha190test`, 2437 MHz HT20, DHCP 192.168.190.10-50, host
  192.168.190.1. `run-ap.sh stop` removes it and puts the card back in
  managed mode. On the phone: `cmd wifi connect-network doha190test
  open`; ping the host with `ping -I wlan0` (Android doesn't route to a
  network without internet by default). A phone can't use its own soft
  AP for this: its station never hears its own beacons.
- **A saved network survives test kernels** if they are booted with
  plain `fastboot boot` (no `test-boot.sh run`, which erases
  userdata). The owner typed the password once on the phone; every
  later kernel reconnected by itself. Keep the screen on (`svc power
  stayon true`): with it off, Android barely scans and didn't rejoin
  within 2 minutes.
- **Kernel-only images**: to test a kernel against an existing
  product build, unpack its `boot.img` (`system/tools/mkbootimg/
  unpack_bootimg.py --format mkbootimg`) and repack it with the new
  `Image.gz` and DTB and the same arguments; `w190*` were c203a's
  ramdisk and command line with this kernel. The super images on slot
  B stay as they are.
- `mainline/android/wifi-connect-check.sh` (push and run as root):
  auto-connect, off/on cycles, the test AP, a soft AP start and the
  kernel log, printing timings and link rates only (no SSID or
  address).
- The debug kernel (`ATH10K_DEBUG`, `ath10k_core.debug_mask=0x602832
  log_buf_len=8M`) logs every WMI command; its logs contain the owner's
  network name and the AP's address: keep them local
  (`~/doha/mainline/logs/w190d-*`).

## Disconnect delay (#206)

**Fixed on 2026-12-13** by patch 0060 (`ath10k`: complete pairwise key
removal on the WMI TLV event), kernel branch `wifi-206` (= `wifi-188`
+ 0060), test unit <test-unit>. Until then every disconnect stalled for
3 s and logged "failed to install key for vdev 0 peer <mac>: -110" and
mac80211's "failed to remove key (0, <mac>) from hardware (-110)". The
same message is reported for QCA6174 and QCA9379 on the ath10k list
(thread "ath10k 'failed to install key for vdev 0 peer <mac>: -110'",
2024-2025), where a shorter timeout or no wait at all were proposed and
a root cause was asked for.

### Cause

- **The order is fine.** With the WMI and HTT debug mask (`0x1a`, run
  `w206a-run1`) a disconnect goes: deauth, then mac80211 removes the
  station's keys while the peer and the vdev are still up. Only one
  removal reaches the firmware, the pairwise key (index 0); the peer
  delete, vdev down and vdev stop come only after the 3 s timeout.
- **The firmware answers, ath10k doesn't listen.**
  `WMI_VDEV_INSTALL_KEY_COMPLETE_EVENTID` for the removal (vdev 0,
  index 0, status 0) arrives ~10 ms after the command. ath10k only
  logged that event: `ath10k_install_key()` waits for
  `install_key_done`, which only the HTT security indication
  (`HTT_T2H_MSG_TYPE_SEC_IND`) completes. The firmware sends that when
  it sets a peer's security type, i.e. for each key install (seen for
  the pairwise and the group key at connect, each followed by the WMI
  event), but not for a pairwise removal, which ath10k sends as cipher
  NONE.
- **qcacld never removes keys.** In the 4.14 vendor driver
  (`~/android/doha-kernel/drivers/staging/qcacld-3.0`)
  `__wlan_hdd_cfg80211_del_key()` just returns 0, the crypto component
  registers no `delkey` tx op (`target_if_crypto.c` sets only
  `set_key`), and the peer delete drops the keys. For its installs it
  takes `WMI_VDEV_INSTALL_KEY_COMPLETE_EVENTID` as the answer
  (`target_if_crypto_install_key_comp_evt_handler()`), not the HTT
  indication. So the WMI event is the firmware's real acknowledgement,
  and a removal is a path the vendor driver never exercises.

### Fix

ath10k records the pairwise removal it is waiting for (vdev, key
index, peer address, under `data_lock`), and a new TLV handler for
the install key completion event completes `install_key_done` when the
event matches it. Key installs still wait for the HTT indication;
non-TLV firmware is unchanged (its event handler still only logs). The
group key removal is a re-install with random key bytes, which gets
its HTT indication as before. Not just a shorter timeout: the wait now
ends on the firmware's answer, ~10 ms after the command.

### Verification

WPA2 test AP on the host (`mainline/android/wifi-ap/run-ap.sh start
wpa2.conf`, network `doha206test`, 2437 MHz; an open network installs
no keys and can't show the bug) and `mainline/android/wifi-key-check.sh
<cycles>` on the phone. Kernel-only images: w188c's `boot.img`
repacked with the new `Image.gz` and DTB, super images of w188c on slot
B. Logs in `~/doha/mainline/logs/w206*-run1/` (MACs masked).

| run | kernel | cycles | key timeouts | link gone after off | wlan0 down |
|---|---|---|---|---|---|
| `w206base-run1` | w188c (master, no 0060) | 2 | 2 | 3.47, 3.37 s | 3.74, 3.59 s |
| `w206d-run1` | 0060 + `ATH10K_DEBUG` | 3 | 0 | 0.61, 0.64, 0.97 s | 0.80, 0.73, 1.22 s |
| `w206e-run1` | 0060 (Image.gz `c59819a8...`) | 4 | 0 | 0.36, 0.26, 0.42, 0.32 s | 0.58, 0.41, 0.61, 0.51 s |

In the debug run the kernel's deauth-to-vdev-stop time fell from 3.52 s
(`w206a-run1`) to 0.42-0.44 s. Each cycle reconnected (WPA2 4-way
handshake, DHCP, ping to the host 3/3); no ath10k warning, no kernel
`WARNING:`. Android doesn't rejoin the test network by itself after
Wi-Fi on (no internet there), with or without the patch, so the script
reconnects with `cmd wifi connect-network` after 20 s; the owner's
network (with internet) rejoins by itself (#190). Not tested: other
WCN3990-family firmware and QCA6174/QCA9379, which use the same TLV
event path.

## adb over Wi-Fi from suspend (#220)

Goal: `adb connect <phone>:5555` works while the phone is suspended, so a
test phone needs no USB cable. Mainline ath10k has WoWLAN pattern wake
(`iw phy phyN wowlan`), but nothing in Android arms it. The pieces are
kernel patches 0075-0077 and the vendor helper `doha-adbwifi.sh` / `.rc`
(`mainline/android/device/motorola/amogus_doha_mainline/rootdir/test/`;
test builds only since #231, see ANDROID-USERSPACE.md section 24).

### Enable

As root: `setprop persist.vendor.doha.adbwifi 1` (kept across boots) and
`adb tcpip 5555` (adbd must listen on 5555). `setprop persist.vendor.doha.adbwifi 0`
disarms: init stops the helper and runs `doha-adbwifi.sh off`. The helper
only runs when the property is 1. It runs in the permissive `su` domain,
like `doha_timeout`, until it gets its own sepolicy.

### What the helper arms

Once wlan0 has an IPv4 address (re-armed when it changes), WoWLAN wakes on
(offsets are 802.3 frame offsets, ath10k converts them; full explanation in
the script header):

- disconnect (deauth/disassoc), so a missed group rekey doesn't strand the phone;
- `36+15:b3`: TCP destination port 5555 in IPv4 without options (SYNs and data);
- `12+08:06:-x6:00:01:-x16:<ip>`: ARP request for our address (no ARP offload);
- `12+88:8e`: EAPOL, the AP's group key handshake (no GTK rekey offload).

While `/proc/net/tcp*` shows an established socket on port 5555 it holds
wakelock `adbwifi`, and releases it 60 s after the last one is gone.

### Kernel patches

- 0075: handle the HTC suspend NACK and the wakeup control messages (fast
  fail instead of a timeout);
- 0076: log the WoW wake reason at info level;
- 0077: keep the system awake 2 s after a WoW wake, long enough for the
  helper's 1 s poll to see the new connection and take the wakelock.

### Results (runs 5-7, #220 comments 10120-10147)

Early runs showed a wake storm. Cause: the host's adb server reconnecting
over and over, not the phone. Run 7: connect from sleep took 0.19 s, the
session was held, and the wakelock was released 60 s after disconnect.

### Limits

- No ARP/NS offload and no GTK rekey offload in mainline ath10k: ARP and
  EAPOL wakes are patterns, and every such frame wakes the phone.
- The ARP and EAPOL patterns are armed but have not fired on hardware yet
  (run 7 skipped the ARP phase); only the adb port pattern is tested.
- The adb pattern is IPv4 only (IPv6 would be `56+15:b3`, not armed).
- Pending: the 10-minute idle check (suspend current and wake count over 10
  minutes with the helper armed and no host connected).
- Only tested on the XT2019-1 test unit (WCN3950 firmware).
