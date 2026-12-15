# doha on mainline Linux: Bluetooth (WCN3950 on uart9)

Ticket #152, part of #87 (`SM6125-STATUS.md` step 5). Bluetooth needs
no modem and no remoteproc: the connectivity chip's Bluetooth core
talks HCI over a UART, and the mainline `hci_qca` driver powers it,
loads its patch and NVM files and registers `hci0`.

**The chip is a WCN3950, not a WCN3990**, although the downstream DT
node is called `bt_wcn3990` and every doc here said WCN3990. See
"Which chip" below.

## Result

Tested 2026-12-04 on `<test-unit>` (XT2019-1), `fastboot boot` only,
four runs of `boot8-152` plus one of `boot8-152adv`; each ran its 200 s
and rebooted into LineageOS by itself. Logs in `~/doha/mainline/logs/hw/`:
`boot8-152a` (compatible `wcn3990-bt`, wrong firmware name),
`boot8-152b` (`wcn3950-bt`, inquiry), `boot8-152` (final, discovery),
`boot8-152adv` (with the host adapter, below), `boot8-152r` (the
final image, after the review fixes: same result).

```
Bluetooth: hci0: setting up wcn399x
Bluetooth: hci0: QCA Product ID   :0x0000000f
Bluetooth: hci0: QCA SOC Version  :0x40070120
Bluetooth: hci0: QCA ROM Version  :0x00000102
Bluetooth: hci0: QCA Downloading qca/cmbtfw12.tlv
Bluetooth: hci0: QCA Downloading qca/cmnv12.bin
Bluetooth: hci0: QCA setup on UART is completed
doha5: bt: unconfigured controllers: 1 (status 0), hci0 unconfigured
doha5: bt: set public address F8:1F:32:..: status 0
doha5: bt: HCIDEVUP hci0: ok (errno 0)
doha5: bt: hci0 name hci0 bdaddr F8:1F:32:.. flags 0x5 (UP RUNNING) type 3, matches the command line
```

- **`hci0` is up with the phone's own BD address** (Motorola OUI
  `F8:1F:32`), the same one LineageOS uses (`settings get secure
  bluetooth_address` equals `ro.boot.btmacaddr` on this unit).
- `hci0` registers 1.13 s into the boot; the patch download over the
  UART takes 0.73 s and the setup is done at 2.1 s. `hci_qca` powers
  the chip off when idle and downloads the firmware again at each
  power-on: after setting the address (the configuration power-on) and
  at `HCIDEVUP`, 0.45 s each.
- **The radio works both ways** (`boot8-152adv`, with `doha.btadv` on
  the command line, and the host PC's USB adapter in a privileged
  Debian container with BlueZ 5.66's `hciconfig`/`hcitool`):
  - receive: with the host adapter discoverable and advertising, the
    phone's 10 s discovery found 1 LE device (2 reports). Without it
    (`boot8-152`) it found nothing, and the host adapter alone found
    no Bluetooth device in the room either: the room is quiet, so the
    one device was the host.
  - transmit: with the phone connectable, discoverable and advertising,
    the host's inquiry found the phone's address in 4 of 7 rounds
    (`hcitool scan`). The host's `hcitool lescan` didn't list the
    phone's LE advertising; not looked into.
- No new errors in the kernel log. Not tried: pairing, connections,
  audio (SCO/A2DP needs BlueZ and, for SCO, the slimbus `btfmslim`
  path).

## Hardware, from the downstream DT

`~/android/doha-kernel`, `trinket.dtsi` (Motorola's doha overlays
change nothing here):

- **UART**: `qupv3_se9_4uart` (`trinket-qupv3.dtsi`),
  `qcom,msm-geni-serial-hs` at `0x4c90000`, QUP wrapper 1 SE4
  (`GCC_QUPV3_WRAP1_S4_CLK`), SPI interrupt 312. Pins in
  `trinket-pinctrl.dtsi`, function `qup14`: gpio10 CTS, gpio11 RTS,
  gpio12 TX, gpio13 RX (gpio13 is also its wake-up interrupt). Mainline
  `sm6125.dtsi` only had this SE as `i2c9` and `spi9`.
- **Power**: node `bt_wcn3990` (`qca,wcn3990`) has **no GPIO**: no
  BT_EN, no SW_CTRL. Only four PM6125 LDOs, all shared with the Wi-Fi
  core:

  | downstream supply | LDO | downstream voltage | mainline supply |
  |---|---|---|---|
  | `qca,bt-vdd-io` | l9 | 1.7-1.9 V | `vddio` |
  | `qca,bt-vdd-xtal` | l16 | 1.7-1.9 V | `vddxo` |
  | `qca,bt-vdd-core` (RFA) | l17 | 1.304 V | `vddrf` |
  | `qca,bt-vdd-pa` (chain 0) | l23 | 3.0-3.4 V | `vddch0` |

  Without `enable-gpios`, `hci_qca` first asks for a power sequencer
  (`qcom,wcn3990-pmu`); there is none in our DT, so it falls back to
  driving the four supplies itself. A PMU node would also take these
  LDOs from ath10k, so we don't add one.
- The LineageOS build reports `persist.vendor.qcom.bluetooth.soc =
  cherokee`, Qualcomm's name for the WCN39xx family, without the
  model.

## Which chip

The first run used `qcom,wcn3990-bt`. The chip answered with SoC
version `0x40070120`, ROM `0x102`, and `btqca` asked for
`qca/crbtfw12.tlv`, which doesn't exist (the partition has
`crbtfw11/20/21`). Motorola's Bluetooth HAL
(`vendor/lib64/hw/android.hardware.bluetooth@1.0-impl-qti.so`) keeps a
table from a 64-bit version (SoC version, product ID, ROM version) to
file names. Disassembled, the entry for `0x40070120`/`0x000f`/`0x0102`
(this chip) loads **`cmbtfw12.tlv` and `cmnv12.bin`**: the `cm` prefix
is what mainline uses for the WCN3950 (`qcom,wcn3950-bt`, added for
the QRB2210 RB1). The same table pairs `0x40074130`/`0x40075130` with
`cmnv13t.bin`/`cmnv13s.bin`, matching mainline's
`QCA_WCN3950_SOC_ID_T`/`_S`, which confirms the reading. With
`qcom,wcn3950-bt` the driver asks for exactly those two files and the
setup completes. (`hci_qca` still prints "setting up wcn399x": the
WCN3950 shares the WCN399x code path.)

The Wi-Fi side (ath10k, `qcom,wcn3990-wifi`, patch 0011) is the same
chip; ath10k uses that compatible for the whole family, as RB1 does.

## Changes

- Patch 0036 (`sm6125.dtsi`): `uart9` (`qcom,geni-uart`, 0x4c90000)
  with its 4-pin state. Biases as sdm845's 4-pin UART: pull-down on
  CTS, pull-up on RX (the line idles high, no garbage while the chip is
  off). Only a `default` pin state: the downstream DT uses the same
  pin configuration for sleep.
- Patch 0037 (doha DT): `&qupv3_id_1` and `&uart9` enabled, alias
  `serial1`, child `bluetooth` (`qcom,wcn3950-bt`, the four supplies,
  `max-speed = <3200000>` as other WCN3990 boards). **l17 is now a
  fixed 1.304 V** (was 1.248-1.304 V): both downstream consumers ask for
  exactly 1.304 V (icnss `vdd-1.3-rfa` and the BT power driver), and
  with a range the regulator core applied the minimum, 1.248 V
  (`l17: Bringing 0uV into 1248000-1248000uV`). Neither ath10k nor
  hci_qca sets a voltage. This also changes the Wi-Fi supply, to what
  the stock kernel used.
- `config-doha.fragment`: `BT`, `BT_HCIUART` (serdev, QCA), `BT_QCA`,
  `RFKILL` built in (defconfig has them as modules; our init loads none).
- `stage-firmware.sh`: the Bluetooth firmware, see below.
- `init.c`: `bt_up()` after report 2, see "BD address". It also runs a
  10 s mgmt discovery and reports only counts (the addresses are other
  people's devices). With `doha.btadv` on the command line it then
  leaves the phone connectable, discoverable and advertising until the
  reboot, for a test with another adapter (`CMDLINE_EXTRA=
  "msm.separate_gpu_kms=1 doha.btadv" NAME=boot8-152adv
  mainline/build.sh bootimg`; `build.sh` runs one step per call, so
  build the initramfs first if it changed).
- `dtbs_check` (`doha-dtschema:2026.9`, see `INTERCONNECT.md`) on the
  doha DTB: only the known `motorola,dtbo-stubs` complaint.

## Firmware

For the WCN3950 `btqca` asks for `qca/cmbtfw<rom>.tlv` (patch) and
`qca/cmnv<rom><variant>.bin` (NVM, the board's RF configuration);
here `cmbtfw12.tlv` (40679 bytes) and `cmnv12.bin` (2644 bytes). On
the phone they are on their own partition, `bluetooth_a`/`_b` (ext2,
4.5 MiB, files in `/image/`), not in `modem`. `stage-firmware.sh`
reads the test unit's backup (`bluetooth_a.img.zst`) or the stock
`BTFM.bin` (same files, same hashes) with `debugfs`, read only, and
stages every `cm*` (WCN3950) file into `/lib/firmware/qca/` in the
initramfs (`cmbtfw10-12.tlv`, `cmnv10-12.bin`, about 70 KB), so a
WCN3950 with another ROM revision finds its own. `hci_qca` picks the
name family from the compatible, so the `cr*` (WCN3990) and `ap*`
(WCN3988) files on the partition are left out.
linux-firmware also has a `cmbtfw12.tlv` (47307 bytes) and
`cmnv12.bin` (2690 bytes), but other versions than Motorola's. The NVM
holds the board's RF settings, so we use Motorola's files; the
linux-firmware ones haven't been tried. They are never committed
(`FW_BT=0` builds without them).

## BD address

The controller doesn't store an address. `cmnv12.bin` carries a
placeholder in NVM tag 2 (`39:50:12:00:40:02`), and when the chip
reports that address after the NVM download, `btqca` sets
`HCI_QUIRK_USE_BDADDR_PROPERTY`. The DT has no `local-bd-address`, so
the core leaves `hci0` **unconfigured** (mgmt's unconfigured index
list, `hciconfig` can't bring it up). Without firmware (run `a`) the
ROM's own placeholder `00:00:00:00:5a:ad` came up instead.

Where stock gets the address (read only, nothing written): **Motorola's
bootloader puts it on the kernel command line**,
`androidboot.btmacaddr=F8:1F:32:..`, which Android sees as
`ro.boot.btmacaddr`. Our mainline kernel gets the same command line
(the bootloader appends its `androidboot.*` arguments to ours), so no
`persist` file and no DT property is involved. The `wifimacaddr` comes
the same way.

The init does what `btmgmt public-addr` (or postmarketOS's `bootmac`)
would: parse `androidboot.btmacaddr=` from `/proc/cmdline` and send
`MGMT_OP_SET_PUBLIC_ADDRESS` for index 0. `hci_qca` writes it to the
controller with its vendor command (`qca_set_bdaddr`), `hci0` becomes
configured and `HCIDEVUP` brings it up with that address. A distro
needs the same step at boot (a `bootmac`-like script that reads the
command line). Alternatives considered: the bootloader doesn't fill in
`local-bd-address` (it only rewrites root properties and `console=`,
`BOOT6.md`); a kernel-side copy from the command line into the DT
(e.g. in `motorola-doha-variant.c`) would work for every userspace but
isn't upstreamable; `qcom,local-bd-address-broken` doesn't apply
(that's for firmware that writes the property byte-swapped).

## Android (M7a, #182)

Bluetooth works in the mainline Android 17 product
(`ANDROID-USERSPACE.md` section 17). Verified 2026-12-05 on
`<test-unit>`, builds `m7a-182a` and `m7a-182b` (review fixes),
unattended (`test-boot.sh bt`, logs
`~/doha/mainline/logs/m7a-182a-run1{,b}/bt.txt`, `m7a-182b-run1/bt.txt`):

- No crash loop: `com.android.bluetooth` starts once, comes up with the
  adapter on by itself (82 s into the boot) and keeps its pid; 0
  crashes in the crash buffer over 400 s (it gets a new pid only at
  each `disable`, which Android 17 does by design).
- `cmd bluetooth_manager disable`/`enable`: `STATE_OFF` in 0.6-0.9 s,
  `STATE_ON` in 1.5-1.7 s (each enable re-downloads the firmware over
  the UART, 0.65 s), six cycles over three runs.
- Address: `settings get secure bluetooth_address` (written by the
  stack from the controller's Read BD_ADDR) equals
  `ro.boot.btmacaddr`, and the masked address in `dumpsys
  bluetooth_manager` (`XX:XX:XX:XX:..:..`) ends the same. The test
  prints only the verdict.
- Discovery (Settings' "pair new device" page, 40 s, HCI snoop log
  counted by `btsnoop-count.py`): 4 `HCI_Inquiry` and 4 LE scan enables
  sent per run; 0 BR/EDR and 1-2 LE devices found (19-54 advertising
  reports).
  The room is as quiet as in the kernel test above. The snoop log is
  deleted after counting.
- Kernel: one `Frame reassembly failed (-84)` at a power-on during an
  off/on cycle, as seen in the kernel tests; nothing else.

### How it is put together

- **HAL:** AOSP's generic `android.hardware.bluetooth-service.default`
  (`hardware/interfaces/bluetooth/aidl/default`), as on Linaro's db845c:
  it unblocks rfkill, finds `hci0` through the mgmt socket and binds a
  raw `HCI_CHANNEL_USER` socket, so the kernel's `hci_qca` does the
  power, UART and firmware work and the Android stack talks HCI over
  that socket. The kernel powers the controller on (and downloads the
  firmware) when the HAL binds, and off when it closes. No Qualcomm HAL
  or vendor library.
- **BD address: `doha_btaddr`** (product `btaddr/`, a small C
  oneshot at `early-boot`, user `bluetooth` with `CAP_NET_ADMIN`): reads
  `ro.boot.btmacaddr` and sends `MGMT_OP_SET_PUBLIC_ADDRESS` to the
  unconfigured controller, the same step as the test init's `bt_up()`.
  It is needed because mgmt's `READ_INDEX_LIST` and `INDEX_ADDED` leave
  out unconfigured controllers (`net/bluetooth/mgmt.c`), and that is all
  the HAL looks at: without the address it waits for `hci0` forever. The
  kernel keeps the address in `hdev->public_addr` and programs it again
  at every power-on (`hci_dev_init_sync`), so it is set once per boot.
  It logs no address, and exits doing nothing if the controller is
  already configured (e.g. a future DT with `local-bd-address`).
  - Why userspace and not a kernel copy into `local-bd-address`: it is
    the upstream way (`btmgmt public-addr`, postmarketOS's `bootmac`), so
    the kernel series stays upstreamable and needs no rebuild; Android's
    init has already parsed the bootloader's `androidboot.btmacaddr`; and
    the address is each phone's own, never hard-coded. Cost: one more
    vendor daemon, which needs an SELinux domain before enforcing (init
    logs "no domain transition" for it while permissive).
- **Firmware:** `qca/cmbtfw10-12.tlv` and `qca/cmnv10-12.bin` (all
  WCN3950 files of the partition) in the **ramdisk** `/lib/firmware/qca/`,
  because `hci_qca` registers `hci0` and downloads them at 1.1 s, before
  first-stage init (if that first setup fails, `hci0` stays in setup and
  never shows up), and in **`/vendor/firmware/qca/`** for every later
  power-on (`firmware_class.path`). `build.sh sync` stages them from the
  `bluetooth_a` backup with `stage-firmware.sh` (`FW_BT=1`), like the GPU
  firmware; never committed.
- `/dev/rfkill` is `0660 bluetooth bluetooth` (`ueventd.doha.rc`; root
  only by default, and the HAL opens it as `bluetooth`).
- `android.hardware.bluetooth_le.xml` declared;
  `android.hardware.bluetooth` was already in `handheld_core_hardware.xml`.

### Profiles (#199)

On 2026-12-05 the owner paired a speaker with `m7a-182b`: SSP bonded,
SDP found its headset, handsfree, A2DP sink and AVRCP UUIDs, and the
link dropped right after. Nothing was wrong with the controller: the
stack starts a profile service only when its
`bluetooth.profile.<name>.enabled` property is true
(`btservice/Config.java`), the product set none, so only the two that
default to on ran, GATT and ASHA (hearing aids), and no classic profile
was there to connect after pairing.

Since #199 `device.mk` sets, in `vendor/build.prop` (the properties are
`bluetooth_config_prop`, a vendor config property):

| Property | Service | Why |
|---|---|---|
| `hid.host` | `HidHostService` | keyboards, mice; through `/dev/uhid` |
| `a2dp.source` | `A2dpService` | music to headsets and speakers |
| `avrcp.target` | `AvrcpTargetService` | their play/pause/skip buttons and volume |
| `hfp.ag` | `HeadsetService` | call controls and volume of a headset (signalling only, see below) |
| `opp` | `BluetoothOppService` | file transfer |
| `pan.panu`, `pan.nap` | `PanService` | network over Bluetooth (NAP = Bluetooth tethering) |
| `bas.client` | `BatteryService` | LE devices' battery level |

plus `bluetooth.device.class_of_device=90,2,12` (smartphone; telephony,
object transfer, capturing and networking services), all as
Cuttlefish's phone product. Left off: HID device, MAP/PBAP server (need
SMS and contacts, and add nothing without a car kit) and the LE audio
set (BAP, CSIP, VCP, HAP, MCP, CCP: no LE audio ports in the policy).
ASHA (`HearingAidService`) stays at its default, on, as before #199;
untested, no hearing aids here.

- **A2DP is software-encoded.** The stack encodes SBC/AAC itself and
  takes the PCM from the example audio HAL's `bluetooth` module through
  `IBluetoothAudioProviderFactory/default`, which the audio HAL process
  registers (`ModuleBluetooth`; the provider library and its VINTF
  fragment are in `com.android.hardware.audio`, installed since M8a).
  The policy has included `bluetooth_audio_policy_configuration_7_0.xml`
  (module `bluetooth`: A2DP out, hearing aid out) since M8a, so nothing
  new on the audio side. No `ro.bluetooth.a2dp_offload.supported`: with
  it the stack asks the HAL for an offload session, which the example
  provider can't serve. ALSA and the ADSP aren't involved.
- **HFP: signalling, no call audio.** The stack opens SCO itself, on
  the controller's PCM/slimbus port, which mainline doesn't drive
  (`btfmslim`, downstream only), so SCO carries no audio. Expected: the
  headset connects for calls, volume and buttons work; a call or voice
  app routed to the headset is **silent** on both ends (switch the
  route back to the phone by hand). There are no modem calls yet (M11).
  - SCO over HCI, the only route that can work here, needs more than
    `bluetooth.hfp.software_datapath.enabled=true`, which the ticket
    named: `bta_ag_init_hfp_client_interface()` (`bta_ag_sco.cc`) reads
    it only when SCO is *managed by audio*
    (`bluetooth.sco.managed_by_audio=true` and the matching
    AudioDeviceBroker flags), and then the audio HAL opens SCO through
    `BT SCO` devices in the audio policy, which we don't have. Alone the
    property does nothing for the data path, but
    `btm_sco_hfp_hal.cc` reads it unconditionally and then offers
    super-wideband (LC3-SWB), which the stack can't carry on the PCM
    route. So #199 leaves it unset (found by the review of PR #202),
    and `container-build.sh` and `bt-profile-check.sh` fail if it is
    set. Whether the WCN3950 accepts SCO on HCI at all needs an HFP
    headset and the snoop log.
- **HID host** needs only `/dev/uhid` (`CONFIG_UHID=y` since M1), which
  core `ueventd.rc` gives to group `uhid`, and the stack gets that group
  through `BLUETOOTH_STACK` (`platform.xml`). The kernel's `BT_HIDP` is
  not used: with `HCI_CHANNEL_USER` all of L2CAP and HID run in the
  stack. `CONFIG_INPUT_UINPUT=y` was added to `config-android.fragment`
  for `/dev/uinput` (GKI has it; core `ueventd.rc` expects it); it comes
  with the next kernel build, `m7a-199b`/`-199c` still have the M1 kernel
  without it. HID host doesn't need it.
- `container-build.sh` checks the profile properties, that no build.prop
  turns on A2DP offload, and that the audio APEX carries the provider.

**Status (2026-12-10): unattended check passed on the test unit <test-unit> (`m7a-199c`), owner checks still open.**
`m7a-199c` is `m7a-199b` (review fixes; `m7a-199a` had the software
datapath property) with only the boot.img command line changed:
`m7a-199b` was built without `CMDLINE_EXTRA`, so it lacked
`androidboot.slot_suffix=_b androidboot.doha.timeout=1200` and
`test-boot.sh run` refused it. The `-m1` kernel output it was built
from is gone, so the two parameters were written into the v2 header's
cmdline field of a copy of its boot.img (439 of 511 bytes), and
`SHA256SUMS` regenerated; kernel and super images are unchanged.
**`CMDLINE_EXTRA` takes effect at `build.sh sync`** (it writes
`kernel.mk`), not at `build`.

Results (`~/doha/mainline/logs/m7a-199c-run1/`, `bt-profiles-2.txt`):
all nine profile services run (A2dp, AvrcpTarget, Battery, Opp, Gatt,
Headset, HearingAid, HidHost, Pan), also after two off/on cycles; the
provider factory is registered; the policy's `bluetooth` module is
loaded (handle 26, `a2dp output` port); `/dev/uhid` 660 uhid uhid and
the stack in group uhid; no crash of the stack, audioserver or audio
HAL; `verdict: PASS`. The first run (`bt-profiles.txt`) failed only on
the policy check: Android 17's `dumpsys media.audio_policy` numbers the
modules (`3. Handle: 26; "bluetooth"`), which the check's regex didn't
allow; fixed. The stack's process gets a new pid after off/on (2608 to
2911), as AOSP does on disable. `/dev/uinput` is still missing (M1
kernel, see above).

Test sequence, unattended and silent (no pairing, no sound):

```
cd ~/doha_android
mainline/android/test-boot.sh run ~/doha/mainline/android/m7a-199c-adbkey m7a-199c-run1 super
timeout 600 bash -c 'until [ "$(adb -s <test-unit> shell getprop sys.boot_completed | tr -d "\r")" = 1 ]; do sleep 5; done'
mainline/android/test-boot.sh bt m7a-199c-run1     # M7a regression (off/on, address, discovery)
adb -s <test-unit> root; sleep 3
adb -s <test-unit> push mainline/android/bt-profile-check.sh /data/local/tmp/
adb -s <test-unit> shell sh /data/local/tmp/bt-profile-check.sh 2 > ~/doha/mainline/logs/m7a-199c-run1/bt-profiles.txt 2>&1
adb -s <test-unit> shell rm /data/local/tmp/bt-profile-check.sh
grep -E 'FAIL|verdict' ~/doha/mainline/logs/m7a-199c-run1/bt-profiles.txt
mainline/android/test-boot.sh back                 # unless the owner checks follow
```

`bt-profile-check.sh` passes when the seven services above run (also
after two off/on cycles), `IBluetoothAudioProviderFactory/default` is
in `service list`, the policy's `bluetooth` module is loaded (non-zero
handle, `a2dp output` port), `/dev/uhid` is `0660 uhid uhid` and the
stack is in group `uhid`, neither A2DP offload nor the HFP software
datapath is on, and neither the Bluetooth stack nor audioserver nor the
audio HAL crashed or restarted. It also lists the Bluetooth audio
error lines in logcat (missing provider, failed capability query).

Owner checks afterwards (need the owner, the first makes sound):
1. Keyboard: Settings, Connected devices, Pair new device; pair a
   Bluetooth keyboard, type in a text field (e.g. Settings' search);
   screen off and on, type again.
2. Headset or speaker: pair it, check "Media audio" is on in its
   details, play music at a moderate volume (a pushed MP3 in Twelve).
   Report: sound, dropouts, volume keys, the device's play/pause/skip
   buttons (AVRCP); after Bluetooth off/on, does it reconnect (not
   after a reboot: that lands in LineageOS on slot A).
3. Same headset, "Phone calls" on: it connects (HFP). Call audio over it
   is expected not to work yet (silent, see above).

### Not done yet

- **Profiles beyond the table above** and **BT call audio** (SCO over
  HCI needs SCO managed by audio and `BT SCO` devices in the audio
  policy; the modem's voice path is M11). The profiles of #199 still need the
  hardware run and the owner's checks above.
- SELinux domain for `doha_btaddr` (and labels for the HAL's rfkill
  and Bluetooth sockets: `hal_bluetooth_default` exists in the platform
  policy).
- The firmware comes from the test unit's partition backup. The files
  are the same as in the stock `BTFM.bin`, so every doha should accept
  them; mounting each phone's own `bluetooth` partition would remove
  the copy (as for the GPU zap shader, `ANDROID-USERSPACE.md` section 16).

## Variant safety

Every G8 Plus should have the same Bluetooth hardware: the downstream
DT has one `bt_wcn3990` node for all doha revisions, the doha overlays
don't touch it, and XT2019-1/-2 differ in SIM and bands, not in the
connectivity chip. Checked only on the test unit (XT2019-1 reteu).
What could differ on another unit:

- The chip revision. A WCN3950 with another ROM version loads
  `cmbtfw<rom>.tlv`; the partition has `cmbtfw10/11/12`, all staged.
  A WCN3990 instead of a WCN3950 would need `qcom,wcn3990-bt` and the
  `cr*` files staged (`stage-firmware.sh` takes only `cm*`);
  Motorola's HAL decides at run time, the DT can't. A unit whose kernel log shows another SoC version than
  `0x40070120` should be reported.
- The BD address: read from each unit's own command line, so it is
  per phone. If a bootloader passed none, `hci0` would stay
  unconfigured and the init says `androidboot.btmacaddr (missing or
  invalid)`.
- l17 at a fixed 1.304 V also feeds Wi-Fi; that is what the stock
  kernel sets on every doha.

## Next

- Bluetooth call audio: downstream routes SCO over slimbus
  (`btfmslim_codec`, `trinket.dtsi`), which mainline lacks. The way
  out is SCO over HCI: `bluetooth.sco.managed_by_audio=true` with
  `bluetooth.hfp.software_datapath.enabled=true`, `BT SCO` devices and
  a stream for them in the audio HAL, then an HFP headset test with
  the snoop log (HCI 0x0428 with data path 0, H4 type 3 packets). Research:
  `~/doha/mainline/m5-orchestration/research/bt-sco.md`.
- `uart9`, like `i2c9`/`spi9` and the other SM6125 QUP nodes, has no
  `power-domains`/`operating-points-v2` (CX vote for the SE clock).
  At 3.2 Mbaud the SE clock is about 51 MHz; other SoCs' QUP OPP
  tables need only the lowest CX corner for that, and the runs showed
  no UART errors. To add for all SM6125 QUP nodes when upstreaming.
- Wake-up: the downstream UART uses gpio13 (RX) as a wake interrupt;
  needed once suspend works (`interrupts-extended` with the tlmm
  interrupt, as `qrb4210-rb2.dts`).
- Upstreaming: patch 0036 is generic SM6125; patch 0037 with the l17
  change. Both have no `Signed-off-by` yet (left to the owner, as for
  the rest of the series).
