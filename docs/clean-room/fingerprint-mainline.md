# Fingerprint on mainline: can it work at all? (#130 step 1)

Date 2026-12-04. Research only, no phone used. I could not read
lore.kernel.org or git.kernel.org sources, so claims marked **[unverified]**
come from search snippets or reasoning, not from reading the code.

## Verdict

- **Through `qcomtee`: ruled out for doha, on indirect evidence.** Its
  transport probably needs the SHM bridge, and doha's TZ has no working
  one for PAS calls (below). Its object-invoke calls probably also don't
  exist in this older TZ. Both points are **[unverified]**; the optional
  6.18 boot in the hardware test would confirm it.
- **Through the legacy QSEECOM SCM calls ("Route A"): possible in
  principle, unverified on mainline.** It already works on our 4.14 kernel.
  On mainline it needs an out-of-tree piece (below) and one hardware test.
- Step 2 (layer-2 doc) is not blocked by this verdict, but the mainline
  part of it waits on the test. Ticket #130 stays open.

## What the evidence says

### SHM bridge on SM6125

`docs/mainline/BOOT6.md` ("With DSP firmware", #148): with
`CONFIG_QCOM_TZMEM_MODE_SHMBRIDGE=y` this TZ accepts the bridge create call
but then rejects the PAS calls (`error -22` at `init_image` for ADSP, CDSP
and the GPU zap), the same as sdm670. Patch 0036 puts SM6125 on
`qcom_tzmem`'s list of machines without a working SHM bridge, and then
ADSP, CDSP and GPU zap boot. So on doha the bridge has to stay off for PAS. Whether the QSEECOM app
calls also fail with the bridge on was never tested; the hardware test
should try both settings.

I found no evidence either way for SM6115, SDM660, SM7125 or SM6150. The
sdm670 precedent points the same way (old TZ, no working bridge).

### qcomtee

- Mainline since 6.18 (`drivers/tee/qcomtee`, docs at
  https://docs.kernel.org/6.18/tee/qtee.html). Series:
  https://lists.freedesktop.org/archives/dri-devel/2025-July/514225.html
  (later versions: https://lists.openwall.net/linux-kernel/2025/09/10/15).
- It is the object-invoke (Mink/smcinvoke) interface:
  `QCOM_SCM_SMCINVOKE_INVOKE` and callback responses over shared buffers.
  Userspace is `libqcomtee` (https://github.com/quic/quic-teec), a callback
  server `qtee_supplicant`, and the test client `smcinvoke_client` in
  https://github.com/qualcomm/minkipc.
- Platforms named in the series: sm8650 (mtp/qrd/hdk) and sm8550-qrd. The
  test TA is Qualcomm's sample `tzecotestapp`. This is the SM8550-era
  interface, not the legacy QSEECOM one doha's TZ speaks.
- **[unverified]** The series exports SHM bridge create/delete from tzmem
  for qcomtee's use, so it depends on the bridge. I did not read the code.
- I found no mainline device running a closed fingerprint, Widevine or
  keymaster TA through qcomtee or any other upstream path. The only
  upstream QSEECOM user is `uefisecapp` (in-kernel, machine allow-list):
  https://lkml.indiana.edu/hypermail/linux/kernel/2303.0/04049.html.

### Route A: legacy QSEECOM

- On 4.14 it works today: the clean-room Rust `qseecom` crate and
  `fpc-probe` (qcom-open-daemons PR #9) loaded `fpctzapp` (app id 5, QSEE
  version 0x14) and got the expected build-info reply (#130, comment 8196).
- Mainline `drivers/firmware/qcom/qcom_scm.c` already has
  `qcom_scm_qseecom_get_version`, `_app_get_id` and `_app_send`, using
  `qcom_tzmem` buffers (should work with the bridge off after patch 0036
  **[unverified]**: I did not read mainline, and these helpers sit behind
  the machine allow-list used for `uefisecapp`, so SM6125 may not be on
  it and the in-tree calls may not be initialised there).
- Missing in mainline: app load and unload, listeners, modfd/whitelist
  commands, and a character device. The device would be an out-of-tree GPL
  module derived from our 4.14 `qseecom.c`, plus dma-heap buffers in place
  of ion. Upstream would not take it.
- A Class 3 fingerprint also needs `keymaster64` loaded the same way
  (`fingerprint-keymaster.md`, PR #134).
- See also "ion and qseecom" in `MAINLINE-ANALYSIS.md` and
  `docs/mainline/ANDROID-USERSPACE.md`.

### What others do

Nothing shipped. I found no postmarketOS device with working TZ-based
fingerprint.

- "Fingerprint sensors on tuxified Android phones: Impossible?" (2021):
  https://emainline.gitlab.io/2021/12/12/fingerprint_P1.html. It says
  mainline lacks a QSEECOM driver and that a kernel driver plus a userspace
  replacement for the HAL daemon would be needed. That is Route A.
- sdm845-mainline issue 30, a question with no answer:
  https://gitlab.com/sdm845-mainline/linux/-/issues/30.
- postmarketOS SM7150 page says the fingerprint/NFC GPIOs are TZ-secured:
  https://wiki.postmarketos.org/wiki/SM7150_Mainlining.
- Sony's Apache-2.0 HAL drives an Egis TA over QSEECom on SM6125 `seine`
  (cited in `MAINLINE-ANALYSIS.md`). I found no mainline-targeted QSEECOM
  character-device patch from anyone.

## Proposed hardware test

Goal: show that a TA loads and answers on mainline with the SHM bridge off.
No modem, no `persist` writes.

0. Check whether SM6125 is on the QSEECOM allow-list; if not, use the
   out-of-tree module in step 1.
1. Boot the BOOT6 mainline kernel (DSP firmware, SHM bridge off). From the
   initramfs, either call the in-tree `qcom_scm_qseecom_app_get_id("fpctzapp")`
   path, or use a small out-of-tree module that issues the app-start call
   (`TZ_OS_APP_START_ID`) with the `.mdt`/`.bNN` image in a `qcom_tzmem` or
   CMA buffer, following the Rust probe's sequence. Then send one
   `app_send` with the 64-byte build-info command.
2. Pass: an app id comes back and the build-info reply matches the 4.14
   probe (reference bytes: take them from a fresh `fpc-probe` run on 4.14,
   qcom-open-daemons PR #9 / #130 comment 8196, and record them with the
   result). Repeat once with the bridge on to see whether the app calls
   depend on it. That settles that TA loading works on mainline with the bridge off.
3. Optional, to close the qcomtee question for the record: boot 6.18 or
   later with `CONFIG_QCOM_TEE=y` and read the dmesg of the qcomtee probe.
   Expect an SCM error or `-EOPNOTSUPP` on this TZ **[unverified]**.

What it needs to build: the `fpctzapp` firmware files in the initramfs, a
mainline kernel config with qseecom SCM support, and the small out-of-tree
module (app start with an image buffer, then `app_send`) if the in-tree
calls alone can't load an app. The fingerprint HAL must stay stopped
(Android isn't running in this test anyway).

What a pass does not cover: `keymaster64` and the auth-token path
(`fingerprint-keymaster.md`) are not exercised, and neither are the other
variants (an Egis unit, or the 32-bit app arch). Those need their own
checks before "fingerprint works on mainline" can be claimed.

## Hardware test, 2026-12-05 (Route A on mainline)

### How it runs

- Kernel: patches 0051 (qcom_scm: app start/shutdown, services image load
  for `cmnlib`, sends with physical buffers, the whitelist send) and 0052
  (`drivers/firmware/qcom/doha_ta_test.c`, built in, inert unless
  `doha.tatest=1`). SHM bridge off, as on every doha mainline boot (patch
  0034). The test runs in a kthread from a late initcall: lookup (expect
  not loaded), load `cmnlib` (`TZ_OS_LOAD_SERVICES_IMAGE_ID`; a 32-bit TA
  needs it, `cmnlib64` comes from the boot loader), load `fpctzapp`
  (`TZ_OS_APP_START_ID`), lookup cross-check (by file name and, since
  run 2, by the metadata name `fingerprint`), build-info (group 0x0C,
  command 1) with the whitelist send (`TZ_APPS/0/6`, buffer table entry
  `{BIT(31) | 4, 0x1000}`, as 4.14 does: its dmesg says
  `whitelist_support = 1`), the same command with the plain send
  (`TZ_APPS/0/1`), shutdown, lookup again. Images and buffers are in the
  `qseecom_mem` carveout (0x5e400000, write-combined): `cmnlib` at +0,
  `fpctzapp` at +4 MiB, the shared page at +16 MiB, command buffer
  +16 MiB+4 KiB, buffer table +16 MiB+8 KiB.
- Image: `NAME=boot-tatest-130 CMDLINE_EXTRA="msm.separate_gpu_kms=1
  doha.tatest=1" FW_DSP=0 FW_MODEM=0 FW_BT=0 FW_TATEST=1
  mainline/build.sh all`. `FW_TATEST=1` stages `cmnlib.*` and
  `fpctzapp.*` from the modem partition backup into the initramfs at
  build time (never committed). With `doha.tatest=1` the init reboots
  30 s after its first report, skipping GPU, audio and radios.
- Run: `fastboot boot boot-tatest-130.img`, then read the `TATEST:` lines
  from `/sys/fs/pstore/console-ramoops-0` on LineageOS.
- Never called: any other FPC command, listener registration,
  `keymaster64`/`gatekeeper`, key provisioning, RPMB, partition hash or
  fuse calls, the app region notification, `cmnlib` unload.

### 4.14 reference (`fpc-probe`, LineageOS 24.0-20261201, same day)

`fpc-probe` from qcom-open-daemons (built with the AOSP Rust toolchain
and the tree's bionic crt objects), `vendor.fps_hal` stopped, root:

```
qseos version: 0x14
image: fpctzapp, Elf32, mdt 7260 bytes, total 2220141 bytes
loaded: app id 5
response (64 bytes): all 0x0
build info: group 0xc cmd 1 features 0x6 log buffer 0 max templates 5 text length 0x288
build info text: {"buildid_md5":"41a30ed4c9ab4a9298305bff7b83e55d", ... "host":"andy-VirtualBox","date":"2019-09-04T11:01:39+0800","FPC_BUILD_TYPE":"release", ...}
unloaded
```

The HAL came back afterwards. 4.14 dmesg: `qsee_version = 0x1401000`,
"qseecom clocks handled by other subsystem" (so no crypto-engine clock
vote is needed from Linux), "Unable to register bus client",
`whitelist_support = 1`. Full output: `~/doha/mainline/logs/130-fpc-probe-4.14.txt`.

Note for later sessions: `adb root` needs "Rooted debugging" on in
Developer options; on 2026-12-05 it was off and the setup wizard was
open, so the session set `device_provisioned`/`user_setup_complete` to 1
and turned the toggle on through the UI (`uiautomator dump` + `input tap`).

### Result

**Pass** (2026-12-05, test unit <test-unit>, three `fastboot boot` runs;
both came back to LineageOS by themselves about a minute later, the
fingerprint HAL running again). Against the pass criteria in the test
plan:

1. `qcom_scm: qseecom: found qseecom with version 0x1401000`, SHM
   bridge "not supported" (off): yes.
2. `cmnlib` services image load (`TZ_OS_LOAD_SERVICES_IMAGE_ID`): ret 0,
   about 57 ms.
3. `fpctzapp` app start: ret 0, **app id 4** (5 on 4.14, where
   `keymaster64` and others are loaded first), about 110 ms. Lookup
   cross-check: QSEE registers the app under the name in its metadata
   segment, `fingerprint` (`n=fingerprint` in `fpctzapp.b03`), not the
   file name. Run 1 looked up only `fpctzapp` and got `-ENOENT` right
   after the load. Run 2 (image `boot-tatest-130b`, lookup by both
   names): `"fpctzapp"` -ENOENT, `"fingerprint"` ret 0 app id 4, match.
4. Build-info (group 0x0C, command 1): the whitelist send (`TZ_APPS/0/6`)
   and the plain send (`TZ_APPS/0/1`) both return 0 with the 64-byte
   response all zeros and the command buffer holding group 0xc, cmd 1,
   features 0x6, log buffer 0, max templates 5, text length 0x288. The
   647-byte JSON text is identical to the 4.14 `fpc-probe` reference for
   both sends (`buildid_md5` 41a30ed4..., host `andy-VirtualBox`,
   2019-09-04). No `INCOMPLETE`/`BLOCKED_ON_LISTENER`, no `-EBUSY`.
5. App shutdown: ret 0; lookups by both names then say -ENOENT.

What it implies:

- Route A works on this TZ with the mainline SCM convention: app load,
  the services image, both send variants with a modfd-style second
  buffer (32-bit physical address patched in at offset 4) and unload.
- Not needed, at least for these calls: the SHM bridge (off), a
  crypto-engine clock or bus vote from Linux (none was made), listeners,
  the app region notification. The plain send is enough for build-info;
  whether other FPC commands need the whitelist send is open (the real
  driver can keep using it, as 4.14 does).
- A Route-A driver must look the TA up by its metadata name
  (`fingerprint`), or keep its own name-to-id table as downstream
  `qseecom.c` does; the HAL's file name `fpctzapp` is not the QSEE name.
- Still untested (step 2 onward of #130, needs the owner's finger):
  sensor init, capture, enrolment and the template commands, which go
  through the TA's secure file system and may need a listener
  (`qseecomd`: RPMB/persist), plus the userspace interface and the
  `fpc1020` IRQ/reset driver.

Run 3 (image `boot-tatest-130c`, after the PR review's fixes: listener
replies now `-EPROTO`, an unexpected app-start `resp_type` only warns,
stricter pre-load guard and image slots) gave the same lines, app id 4
and the identical build-info text.

Logs: `~/doha/mainline/logs/130-tatest-run1/`, `130-tatest-run2/` and
`130-tatest-run3/` (`console-ramoops-0`, `grep -a TATEST`). Images:
`~/doha/mainline/boot-tatest-130.img` (run 1, sha256 c2d840bf...),
`boot-tatest-130b.img` (run 2, bba2f6d0...), `boot-tatest-130c.img`
(run 3, 05ee7e9d...), not published (they hold the stock TA blobs).

Note: on the run day `adb root` was refused again ("disabled by system
setting"): `/data` had been wiped since the morning, so the setup
wizard was back. Same fix as above: provisioning settings (plus
`device_provisioning_mobile_data 0`, `svc data disable`) and the
Rooted debugging toggle through the UI.
