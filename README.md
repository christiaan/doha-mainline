# doha-mainline

Work in progress: a **mainline Linux kernel** with **Android 17 (LineageOS 24.0)
and open HALs** on the Motorola Moto G8 Plus (codename `doha`, SM6125 /
"trinket", XT2019-1/-2).

This is a snapshot of the `mainline/` and `docs/mainline/` folders of
the development repo. The development repo and its issue tracker are not
public, so ticket numbers like `#225` in the docs refer to issues you can't
open; the docs themselves carry what was found. Serial numbers in the docs
are replaced by `<test-unit>` (XT2019-1, Tianma FT8719 panel with FocalTech
touch, FPC fingerprint) and `<himax-unit>` (Dongshan HX83112A panel with Himax
touch).

## Where things stand (2026-12-18)

This snapshot goes with our image p1221z. The pinned radio service is newer
than any image (it was tested on the PC only, see below). Reached, on the
Tianma/FocalTech unit:

- Kernel: mainline with 174 patches (`mainline/patches/`; 173 in this copy,
  0158 is private, see the camera below): SM6125 interconnect, DSI panels, SPI touch (FocalTech and Himax), PMI632 charger,
  remoteprocs (ADSP, CDSP, modem), Wi-Fi fixes, CPU idle states, microphones,
  call audio (the q6voice series by its upstream authors), and more.
- Android boots to the home screen: SurfaceFlinger on drm_hwcomposer, Mesa
  freedreno on the Adreno 610, touch and keys, Bluetooth, Wi-Fi, the modem,
  speaker playback, USB adb/MTP, and the sensors over the ADSP (accelerometer,
  light, proximity, ...).
- With a SIM: LTE registration, outgoing calls with sound both ways on the
  earpiece and the loudspeaker, incoming calls ring, sending an SMS
  (`MODEM.md`, `AUDIO.md` section 5; on call audio, `AUDIO.md` is newer than
  the session log in `MODEM.md`).
- Mobile data worked once (IPv4 on LTE, 2026-12-17) with an earlier version of
  the radio service; see below for the switch.
- The phone survives a crash of the audio DSP: 40 forced crashes on image
  p1221j without a freeze, and sound, microphone and sensors come back. The
  crash at every suspend is fixed. An alarm rang from sleep on p1221d, but
  suspend and alarms weren't tried again with the crash recovery that came
  after it, nor was a crash during a call.
- Android shows a battery level, estimated from the voltage (first seen on
  p1221f).
- Memory runs at full speed (p1221o): the CPUs vote DDR bandwidth (patches
  0170-0172), and `ssbd=force-off` in `cmdline-doha.txt` removes a firmware
  call on every big-core kernel entry. Big-core copy went from 581 to 5206
  MB/s (`INTERCONNECT.md`).
- The front camera works in Android (Aperture, images p1221o to p1221z):
  preview at 30 fps, photos at 2872x2160, 720p and 1080p video, photo/video
  switches, upright and not mirrored. 3-minute 1080p recordings no longer have
  1 s gaps (patch 0174, p1221x). A GPU software ISP is opt-in
  (`persist.vendor.doha.camera.gpu_isp=1`, p1221y); the CPU path stays the
  default. Colours and lens shading aren't calibrated (`CAMERA.md`).
  **This copy can't build its driver**: the sensor's register settings
  (patch 0158) are the vendor's tuning and aren't published, so this copy
  sets `persist.vendor.doha.camera=0` and leaves `s5k2x5.ko` out. The
  scripts in `mainline/camera/` need that driver too.
- Hardware H.264 encoding through Venus (p1221u): 1080p recordings at
  29.9 fps with the codec service at 18 % CPU instead of 272 % (`VIDEO.md`).

In the tree, but not or only partly tested on the phone (the docs say which):
answering and rejecting calls, the earpiece as the default and the volume
keys in a call, the screen going off at the ear, receiving SMS (fixed after
a first test failed), the mobile data switch in Settings with a SIM in, approving
mobile data for a new SIM through a property (PC only), the
fix for recordings that went silent (patch 0126), hotspot, hardware H.264
decode. Images boot with SELinux permissive by default; `SELINUX=enforcing` builds one that enforces, which
ran on the phone (`ANDROID-USERSPACE.md` section 24).

**Know before you use it:**

- **You can't call emergency services with this. Never rely on it as a
  phone.** Since image p1220c the radio service refuses emergency numbers
  and every number of up to 6 digits. The pinned radio service now has code
  that dials an emergency call (`MODEM.md`, "Emergency calls"), but the
  guard still refuses it, and it never ran on a phone. With the guard off it
  would really call the emergency services: never test that.
- **Don't test calls with an older snapshot** (p1219c,
  `qcom-open-daemons` `78eb00b` or older): it has no such guard, so dialling
  112 or 911 there can really reach the emergency services. Leave the guard
  on (`allow-real-emergency-calls` in `crates/qmi` switches it off). It only
  covers calls made through the radio service, not SIM toolkit calls, eCall
  or other programs that talk to the modem.
- **The battery doesn't charge while mainline Android runs**, also with the
  cable in: the level only goes down, and test builds (`ADB_KEY`) don't shut
  down at 0 %. Reboot to your normal ROM to charge (`PMI632-CHARGER.md`).
- **Mobile data can cost money.** It was off on a freshly wiped phone
  (p1221h, no SIM in) and is meant to follow the switch in Settings. A new SIM
  needs the switch on, off and on again with that SIM in; the pinned radio
  service also takes an approval through `vendor.radio.open.approve_sim`
  (as root, with the switch on; `ANDROID-USERSPACE.md`). None of this was
  tried on a phone with a SIM in yet, only on the PC, so don't count on it to
  protect you from costs. Roaming is on once the switch is on. Remove the value of
  `persist.vendor.radio.open.data_sim` from logs you share: it can identify
  your SIM.
- Builds made with `ADB_KEY` (test builds) have a debug hook: `setprop
  debug.doha.return 1` from any adb shell **erases userdata** and reboots to
  the other slot. Their bring-up timer does the same by itself when the kernel
  command line has `androidboot.doha.timeout=<seconds>` and that time is up.
  Builds without `ADB_KEY` have neither.
- The kernel command line has `ssbd=force-off`: the big cores run without
  Spectre v4 protection (the 4.14 kernel had none either).
- Most hum measurements in `AUDIO.md` (runs 8-25) were made while the
  microphones had no bias voltage; read the correction at the top of that
  doc first.

Open (rough order of the work):

- Headset jack (WCD937x), VoLTE/IMS
- Charging from Android, battery fuel gauge (PMI632 QG), thermal, suspend and
  battery drain
- GNSS and haptics (open HALs are in the tree; the docs here record no
  working result on the phone yet)
- NFC, notification LED, camera flash
- Fingerprint and hardware KeyMint (needs the TrustZone path)
- The three rear cameras (desk study in `REAR-CAMERAS.md`), colour
  calibration of the front camera
- **HX83112A (Himax) panel and touch: written, but never tested on Android**,
  because our only Himax phone is a borrowed daily-use phone
- SELinux enforcing by default, packaging/OTA (plan in `PACKAGING.md`)

The newest phone results are in the list above; some docs still say "not run
yet" about the same work.

Start with:

- `docs/mainline/ANDROID-USERSPACE.md`: the Android side, milestone by
  milestone (section 9 has the milestone table, sections 12 onward the
  results)
- `docs/mainline/SM6125-STATUS.md`: kernel subsystem status
- `docs/mainline/FIRST-BOOT.md`: how the kernel and boot image are built
- `docs/clean-room/`: interface documents for the closed Qualcomm/Motorola
  daemons (radio, GNSS, sensors, netmgrd, fingerprint, ...), written so
  open replacements can be built without reading the binaries. Read its
  README for the clean-room rules before you write code from it.
- one doc per subsystem: `TOUCH.md`, `PANEL-SELECT.md`, `AUDIO.md`,
  `MODEM.md`, `WIFI.md`, `SENSORS.md`, `PMI632-CHARGER.md`, ...

## How you can help

### 1. Tell us which variant you have

doha shipped with different panels, touch controllers and fingerprint
sensors. On your phone's current ROM, with adb:

```
adb shell getprop ro.boot.hardware.sku
adb shell getprop ro.boot.radio
adb shell cat /proc/cmdline | tr ' ' '\n' | grep -i -E 'panel|mdss'
adb shell getevent -p | grep -A1 -i name
adb shell ls /dev | grep -i -E 'fpc|goodix|fingerprint'
```

Or from fastboot: `fastboot getvar all 2>&1 | grep -i -E 'sku|hw|carrier'`.

A Himax (HX83112A, "dsi_hx83112a_ds_video") unit is the most valuable,
because that path has never run on Android.

### 2. Review and research

Useful without touching the phone:

- read the patches in `mainline/patches/` against upstream Linux and point
  out bugs or upstream work we missed
- the open items above: find existing upstream or postmarketOS work for
  SM6125/SM6115 (PMI632 QG gauge, WCD937x headset jack, NQ-NCI NFC)

### 3. Test on the phone

There are no prebuilt test images, and there won't be while the images
carry Qualcomm/Motorola firmware: that firmware isn't ours to share. Phone
tests have to wait until the image loads the firmware from the phone's own
partitions (as stock Android does), or until you build it yourself with
`mainline/firmware/extract.sh` on your own phone. For reference, a mainline test run currently **erases userdata and
flashes the B slot's system and vendor**, then `fastboot boot`s the mainline
kernel; the active slot stays A, so a plain reboot returns to your installed
ROM (whose data is gone). Only do this on a phone whose data you don't need.

### 4. Testing with your own firmware (kernel-only boot)

The full Android image is heavy to build (a LineageOS 24.0 tree, ~100 GB
of memory plus swap). The light route is the **kernel-only test boot**:
a mainline kernel with a small initramfs that probes the hardware and
writes a report to the kernel log. You start it with `fastboot boot`: it
runs from RAM, writes nothing to the phone, and the next reboot is back on
your installed ROM. This is how our first boots were tested
(`docs/mainline/FIRST-BOOT.md`, `BOOT2.md` ... `BOOT6.md`), and it's
enough to check e.g. the Himax panel and touch.

**Your firmware stays with you.** The partitions and everything extracted
from them, and any boot image built with them, contain Qualcomm/Motorola
firmware (and your phone's own data): never share, upload or attach them,
not in an issue either. Send logs only.

1. **Copy three partitions off the phone.** Boot LineageOS recovery, turn
   on ADB there (Advanced > Enable ADB), and check the active slot
   (`adb shell getprop ro.boot.slot_suffix`, e.g. `_a`). Then, for that
   slot:

   ```
   adb exec-out "dd if=/dev/block/by-name/modem_a bs=1M 2>/dev/null" > modem_a.img
   adb exec-out "dd if=/dev/block/by-name/bluetooth_a bs=1M 2>/dev/null" > bluetooth_a.img
   adb exec-out "dd if=/dev/block/by-name/vendor_a bs=1M 2>/dev/null" > vendor_a.img
   ```

   This only reads. If `/dev/block/by-name` is missing, look under
   `ls /dev/block/platform/*/by-name/`. Compare `sha256sum` on the phone
   and on the PC to be sure the copy is complete.

2. **Extract the firmware** (`docs/mainline/FIRMWARE.md`):

   ```
   mainline/firmware/extract.sh --out ~/fw-stage \
       --vendor vendor_a.img --modem modem_a.img --bt bluetooth_a.img
   ```

3. **Build the kernel and boot image** (`docs/mainline/FIRST-BOOT.md`,
   "Build from scratch"): clone torvalds/linux, check out `693c2e04e3f1`
   (the series is against it), `git am mainline/patches/*.patch`, then

   ```
   KSRC=~/linux FW_STAGE=~/fw-stage FW_EFS=0 FW_SENSORS=0 \
       mainline/build.sh all
   ```

   `FW_STAGE` reuses step 2's output; `FW_EFS=0 FW_SENSORS=0` leave out
   the per-phone files (IMEI copies, sensor calibration) that would
   otherwise be read from the partition images. `build.sh` expects our
   AOSP tree for clang and `mkbootimg` (`~/android/doha-24.0`): point it at
   your own LLVM/clang and an `mkbootimg.py`, and adjust paths; patches
   for that are welcome.

4. **Boot it** from fastboot (power + volume down):
   `fastboot boot ~/doha/mainline/boot-mainline-7.img` (`OUTDIR` changes
   that folder). Don't use `fastboot
   flash`. The init runs its checks and reboots after a while; a long
   press on power also brings you back.

5. **Collect the report.** Back on your ROM, the kernel log of the
   mainline boot is in ramoops: with root adb (LineageOS: Developer
   options > Rooted debugging, then `adb root`),
   `adb pull /sys/fs/pstore/` right after the first boot back, before
   another reboot clears it. Attach those files to an issue, plus which
   variant you have and what you saw on the screen.

### Using an AI assistant (Gemini etc.)

The docs are plain markdown and were written to be self-contained: upload
`docs/mainline/ANDROID-USERSPACE.md` plus the subsystem doc for the area you
look at, and the relevant patches. Statements marked **guess** were not
verified; everything else was checked on hardware or in source. Please say
in a report what was tested on the phone and what came from the assistant.

## Reporting back

Open an issue in this repo with: your variant (step 1), what you did, and the
logs as attachments (`dmesg`, `adb logcat -b all -d`, `/sys/fs/pstore/*`
after a failed boot).

## Layout

- `mainline/patches/`: kernel patches, applied on top of Linux (see
  `mainline/build.sh`)
- `mainline/config-*.fragment`, `cmdline-doha.txt`: kernel config and
  command line
- `mainline/initramfs/`: the small initramfs used for kernel-only test boots
- `mainline/firmware/`: scripts that extract the firmware from your own
  phone's partitions (no firmware is in this repo)
- `mainline/android/`: the Android product (`device/`), patches to AOSP
  projects, Mesa build, the modem and sensor services, and the test scripts
- `mainline/userspace/pins.txt`: pinned userspace sources;
  `qcom-open-daemons` (clean-room radio, GNSS, sensors and other
  services) is at github.com/christiaan/qcom-open-daemons, pinned commit
  on its `main` branch

Build scripts assume our build host's layout (`~/android/...`, containers);
expect to adapt paths.

## License

- Kernel patches (`mainline/patches/`), kernel config fragments and the
  initramfs (`mainline/initramfs/`): GPL-2.0, like the Linux kernel
  (`LICENSES/GPL-2.0.txt`). Individual patches keep the license stated in
  the files they touch.
- The Android product, AOSP patches, services and scripts under
  `mainline/android/`, `mainline/firmware/` and `mainline/userspace/`, and
  the other scripts: Apache-2.0, like AOSP (`LICENSES/Apache-2.0.txt`).
  Patches to AOSP or other projects keep that project's license.
- Documentation (`docs/`, this README): CC-BY-4.0
  (`LICENSES/CC-BY-4.0.txt`).

No firmware is included; it stays under its owners' terms and is extracted
from your own phone.
