# Which closed daemons break on a mainline kernel (#117)

Phase 1a of [PLAN.md](PLAN.md), part of #115. Goal: mainline Linux on doha
(#87). Facts only, written under the clean-room rules in
[README.md](README.md): no disassembly, no copied log strings.

## Method

- Test unit `<test-unit>`, LineageOS 24.0 test build, downstream msm-4.14
  kernel (4.14.357 `lts`), 2026-12-01, no SIM inserted.
- *(observed)*: `ls -l /proc/<pid>/fd` of every running daemon, plus a
  25 s `strace -f -e trace=%file,%network,ioctl,mmap` of a restart of the
  daemon. One more experiment: `port-bridge` restarted with an empty directory
  bind-mounted over `/sys/bus/msm_subsys`. The `unshare -m` used was
  meant to keep that mount private, but toybox's `unshare -m` doesn't
  make mounts private, so it reached init's namespace and every service
  started from 13:31 to about 13:44 that day saw no `msm_subsys` (found
  and undone during #122). Safe form: `unshare -m sh -c 'mount
  --make-rprivate / && ...'`, then check `/proc/1/mountinfo`.
- *(spec)*: public source. Mainline column cites Linux at 19cc08c
  (v7.4-rc, 2026-11-30); downstream column cites msm-4.14.
- *(binary, unverified)*: only the layer-1 page in
  [interfaces/](interfaces/INDEX.md) (imported functions, path strings);
  not seen at run time, e.g. daemon not running on the phone, or the code
  path not reached.

Verdicts: **runs** = runs unchanged, **replace** = needs replacing,
**drop** = not needed on mainline. `runs (+shim)` = it is in the `libmdmdetect` closure or reads
`/sys/bus/msm_subsys`, so it only runs if the problem below is solved.

## Verdicts

| Daemon | Verdict | Deciding interfaces | Mainline source | Label |
|---|---|---|---|---|
| `ATFWD-daemon` | runs (+shim) | AF_QIPCRTR, unix sockets; `libmdmdetect` in closure | `net/qrtr/af_qrtr.c` | observed |
| `adpl` | drop | `/dev/dpl_ctrl`, `/dev/ipa_odl_ctl` (IPA on-device logging), `/dev/diag`; QMI DPM, WDA | none; `drivers/net/ipa/` has no ODL node | observed |
| `capsense_reset` | drop (until a capsense driver exists) | `/sys/class/capsense/reset`, `/dev/input` | none (sx933x is a downstream driver) | binary, unverified |
| `cnd` | runs | AF_QIPCRTR, AF_INET, NETLINK_GENERIC, `/dev/diag`; QMI DMS, VOICE | `net/qrtr/`, `net/netlink/genetlink.c` | observed |
| `embmsslServer` | drop | not installed on the build | - | spec (INDEX) |
| `garden_app` | drop | GNSS test app, only started by hand | - | binary, unverified |
| `fingerprint@2.1-service-ets` | replace (mainline: Route A, #130) | `/dev/esfp0`, `/sys/devices/platform/egis_input/navigation_event` (in `libets_fp_et5`), Egis TA `egtzappf` through `libQSEEComAPI` | same TZ path as the FPC HAL (see "ion and qseecom"); Sony's Apache-2.0 HAL already drives an Egis TA over QSEECom on SM6125 (`seine`) | binary, unverified |
| `fingerprint@2.1-service-fpc` | replace (mainline: Route A, #130); layer 2: [fingerprint-fpc.md](fingerprint-fpc.md) | `/dev/qseecom` (app load, modfd commands), `/dev/ion` qsecom heap + `DMA_BUF_IOCTL_SYNC`, `/dev/uinput`, `/sys/class/fingerprint/fpc1020/irq` | `drivers/firmware/qcom/qcom_scm.c` has the legacy QSEECOM SCM calls for app lookup and send only, behind a machine allow-list; no app loading, no listeners, no char device; dma-heap instead of ion; no `fpc1020` driver | observed |
| `gnss@2.1-service-qti` | runs (+shim) | AF_QIPCRTR, unix, binder; reads `/sys/bus/msm_subsys/*/name` and `/sys/devices/soc0/{soc_id,hw_platform,images}` | `drivers/soc/qcom/socinfo.c` (has `soc_id`; no `hw_platform` or `images`) | observed |
| `egis_ident` | replace (folded into the Egis HAL; not started on this build) | dlopen plugin; sets `vendor.hw.fps.ident` | - | binary, unverified |
| `fpc_ident` | replace (folded into the FPC HAL; not started on this build) | `QSEECom_start_app`/`send_modified_cmd`, ion, `/sys/class/fingerprint`; sets `vendor.hw.fps.ident` | as the FPC HAL. On doha the sensor variant comes from `/proc/hw/fps_id` (Motorola `utags` driver reading the `hw` partition), not from these tools | observed (no init service, property empty) + binary, unverified |
| `qcrild` (3 instances) | runs (+shim) | AF_QIPCRTR (129 sockets), NETLINK_KOBJECT_UEVENT, `/dev/diag`, input event (headset jack, standard), `/sys/bus/msm_subsys`; also reads `/sys/module/wlan/parameters/sar_*` and `/sys/module/pil_q6v5_mss/parameters/ssr_reason` (ENOENT here already) | `net/qrtr/`; `drivers/input/` | observed |
| `ims_rtp_daemon` | runs | AF_QIPCRTR, unix, `/dev/diag`; QMI OTT, WDS | `net/qrtr/` | observed |
| `imsdatadaemon` | runs (+shim) | AF_QIPCRTR, unix, `/dev/diag`; QMI DMS, QOS, WDS | `net/qrtr/` | observed |
| `imsqmidaemon` | runs | AF_QIPCRTR, unix, `/dev/diag`; QMI DMS, DSD, NAS, VOICE, WDS | `net/qrtr/` | observed |
| `imsrcsd` | runs | AF_QIPCRTR, unix; QMI IMSA, IMSS, VOICE | `net/qrtr/` | observed |
| `ipacm-diag` | drop | `/dev/diag`, unix log socket; logging for `ipacm` | none | observed |
| `irsc_util` | drop | one-shot at boot; reads `/vendor/etc/sec_config` (per-QMI-service client-group ACL) and calls `ioctl` on a socket; QRTR has no such ACL, only standard `TIOCOUTQ`/`TIOCINQ`/`SIOCGIFADDR` | `net/qrtr/af_qrtr.c` (`qrtr_ioctl`) | binary, unverified (the ioctl number was not traced; one-shot) |
| `loc_launcher` | runs | AF_QIPCRTR, NETLINK_GENERIC, NETLINK_ROUTE, NETLINK_USERSOCK, unix | `net/qrtr/` | observed |
| `lowi-server` | drop | NETLINK_GENERIC (family of the downstream `qcacld` WLAN driver, "cld80211") and NETLINK_USERSOCK; function is Wi-Fi-assisted positioning | WLAN on mainline is `ath10k` (`drivers/net/wireless/ath/ath10k/snoc.c`, nl80211) | observed (fds) + binary, unverified (family name) |
| `mlid` | runs | NETLINK_GENERIC family lookup of `nl80211`; unix socket; dlopen plugins | nl80211 in `net/wireless/` | observed |
| `mutualex` | runs | AF_QIPCRTR only; QMI COEX | `net/qrtr/` | observed |
| `netmgrd` | replace | `rmnet_ipa0` private ioctls `0x89FD` (EXTENDED), `0x89F2` (SET_LLP_IP), `0x89F8` (OPEN); `/sys/bus/msm_subsys`; `rps_cpus` of `rmnet_ipa0`, `rmnet_data*`; SIOCETHTOOL, NETLINK_ROUTE, NETLINK_XFRM, execs `iptables`, `ip6tables`, `tc`; QMI DFS, DMS, DPM, DSD, QOS, WDA, WDS | `drivers/net/ipa/ipa_modem.c` (`rmnet_ipa%d` has only open/stop/xmit, no private ioctls); `drivers/net/ethernet/qualcomm/rmnet/rmnet_config.c` (rtnetlink kind `rmnet`, `IFLA_RMNET_*`) | observed |
| `pd-mapper` | drop | AF_QIPCRTR | `drivers/soc/qcom/qcom_pd_mapper.c` (in kernel) | observed + spec |
| `pm-proxy` | drop | binder, `/sys/bus/msm_subsys`; talks to `pm-service` | none; remoteproc handles boot votes | observed |
| `pm-service` | drop | holds `/dev/subsys_modem` (closing it shuts the modem down); AF_QIPCRTR | none; `drivers/remoteproc/qcom_q6v5_mss.c` boots the modem | observed (fds) |
| `port-bridge` | drop | `/dev/at_mdm0`, polls missing `/dev/at_usb0` (AT commands over USB), `/sys/bus/msm_subsys` | none | observed |
| `qmi_motext_hook` | runs (+shim) | AF_QIPCRTR; `/dev/mot_hob_ram`, `/dev/block/bootdevice/by-name/dhob`, `/sys/module/pil_q6v5_mss/parameters/ssr_reason`, `/sys/module/subsystem_restart/parameters/modem_restarts` (the last two absent here already, so tolerated); Motorola-specific reboot-reason logging | `net/qrtr/` | observed (fds, QRTR) + binary, unverified (paths) |
| `qrtr-cfg` | drop | tool for the `qrtr-ns` in this Android image; its netlink/ctrl messages go to the daemon | `net/qrtr/ns.c` (in-kernel name service) | binary, unverified |
| `qrtr-lookup` | runs | tool; AF_QIPCRTR lookups. Linaro `qrtr` ships an equivalent | `net/qrtr/af_qrtr.c` | binary, unverified |
| `qrtr-ns` | drop | AF_QIPCRTR | `net/qrtr/ns.c` | observed + spec |
| `qti` | drop | `/dev/rmnet_ctrl`, `/dev/mhi_*_pipe_*` (missing here), `/dev/diag`; QMI DFS, DPM, WDA, WDS; USB RmNet tethering | none | observed |
| `rmt_storage` | replace (Linaro `rmtfs`) | `/dev/uio0` (uio name `rmtfs`) + `modemst1/2`, `fsg` partitions; AF_QIPCRTR | `drivers/soc/qcom/rmtfs_mem.c` (`/dev/qcom_rmtfs_memN`, sysfs `phys_addr`, `size`, `client_id`) | observed |
| `shsusrd` | drop | NETLINK_GENERIC lookup of family `RMNET_CORE` (44 retries, never found here), `/proc/shs/*`, `/sys/bus/msm_subsys`; the downstream `rmnet_shs` module | none (`rmnet_shs` is not in mainline) | observed |
| `tftp_server` | runs (Linaro `tqftpserv` is the plan anyway) | AF_QIPCRTR only, `/sys/power/wake_lock` | `net/qrtr/` | observed |
| `vl53l1_daemon` | drop | NETLINK to the downstream `stmvl53l1` module (`/sys/module/stmvl53l1/parameters/netlink_protocol_type`) | `drivers/iio/proximity/vl53l1x-i2c.c` (no daemon needed) | binary, unverified |
| `xtra-daemon` | runs (+shim) | unix sockets under `/dev/socket/location/`; reads `/sys/devices/soc0/{images,nproduct_id,serial_number}` | `drivers/soc/qcom/socinfo.c` (only some soc0 attributes) | observed (fds) + binary, unverified (soc0 reads) |
| `xtwifi-client` | runs (+shim) | `/dev/socket/location/mq/location-mq-s`, `/dev/random`, network only | - | binary, unverified (not running) |
| `xtwifi-inet-agent` | drop | not installed on the build | - | spec (INDEX) |

Tally: runs 9, runs (+shim) 7, replace 6 (ets, fpc, egis_ident,
fpc_ident, netmgrd, rmt_storage), drop 17; 39 in all.

## Cross-cutting findings

- **QRTR ABI.** Every QMI daemon opens only `AF_QIPCRTR`, `SOCK_DGRAM`
  sockets *(observed)*. Mainline `net/qrtr/af_qrtr.c` is the same socket
  family and the same sockaddr. Name service (`net/qrtr/ns.c`), pd-mapper
  (`drivers/soc/qcom/qcom_pd_mapper.c`) and the modem's QMI IPA exchange
  (`drivers/net/ipa/ipa_qmi.c`) move into the kernel, so those daemons
  drop. The downstream per-service ACL (`irsc_util`, `sec_config`) has no
  mainline equivalent.
- **`libmdmdetect` (the main risk).** 14 daemons pull it in (adpl, ATFWD,
  pm-proxy, port-bridge, xtwifi-client, pm-service, garden_app,
  xtra-daemon, rmt_storage, imsdatadaemon, qti, qcrild, netmgrd,
  shsusrd) and it walks `/sys/bus/msm_subsys` and `/sys/bus/esoc`
  *(binary, unverified)*; both exist only downstream (mainline exposes
  `/sys/class/remoteproc/`). gnss and qcrild also read
  `/sys/bus/msm_subsys/*/name` *(observed)*. Experiment: `port-bridge`
  with `/sys/bus/msm_subsys` replaced by an empty directory logs one error
  from `libmdmdetect` and keeps running *(observed)*. Tolerance of the
  others is unverified. If some do exit, a small replacement library or a
  directory of fake `subsysN/name` entries from a boot script is cheaper
  than rewriting daemons. Testing it per daemon on the phone with the same
  mount-namespace trick is cheap (with the mount made private first, see
  Method). Done in #122: see [libmdmdetect.md](libmdmdetect.md).
- **`/dev/diag`.** Opened by about ten daemons (adpl, cnd, ims*, ipacm-diag,
  netmgrd, qcrild, qti) *(observed)*. It is downstream `diagchar`
  logging; mainline has no such node. **Tolerated by all of them**
  *(observed, #87/#117, 2026-12-01)*; see the next section.
- **ion and qseecom: fingerprint is possible on mainline with work
  (#130, 2026-12-01); TZ loads and runs `fpctzapp` on mainline
  (hardware test, 2026-12-05).** A test kernel (patches 0051/0052) loaded
  `cmnlib` and `fpctzapp` through the legacy calls with the SHM bridge
  off and no crypto-engine clock vote, got the TA's build-info reply
  byte for byte as on 4.14 (whitelist and plain send) and unloaded it;
  no listener was asked for. Details: [fingerprint-mainline.md](fingerprint-mainline.md),
  "Hardware test, 2026-12-05". The FPC sensor's SPI bus belongs to TrustZone:
  Linux only has the `fpc_fpc1020` node with the IRQ (GPIO 92), reset
  (GPIO 93) and two LDO-enable pins (GPIO 127, 128) set by pinctrl
  (`trinket-doha-fps-overlay.dtsi`; `fpc1020_tee.c` has no SPI code), so
  capture and matching run in the TA `fpctzapp`, which the HAL loads
  through `/dev/qseecom` *(observed)*. Two kernel routes to that TA:
  - **Route A, legacy QSEECOM SCM calls (chosen).** doha's TZ speaks the
    legacy protocol (our 4.14 `drivers/misc/qseecom.c`, which the HAL
    uses today). Mainline already implements part of the same protocol in
    `qcom_scm.c`: `qcom_scm_qseecom_get_version()` (owner SIP, svc INFO 6,
    cmd 3), `qcom_scm_qseecom_app_get_id()` (owner QSEE_OS 50, svc
    APP_MGR 1, cmd 3 = downstream `TZ_OS_APP_LOOKUP_ID`) and
    `qcom_scm_qseecom_app_send()` (owner TZ_APPS 48, svc 0, cmd 1 =
    `TZ_APP_QSAPP_SEND_DATA_ID`), with buffers from `qcom_tzmem`. The
    `qcom_qseecom` platform device (in-kernel clients such as uefisecapp)
    is only created for machines in `qcom_scm_qseecom_allowlist`, because
    `qcom_scm_qseecom_call()` does not handle `INCOMPLETE` or
    `BLOCKED_ON_LISTENER` results (it only warns). What the FPC stack
    needs on top, compared with downstream `qseecom.c` and
    `include/soc/qcom/qseecomi.h`:
    1. **App load**: `TZ_OS_APP_START_ID` (QSEE_OS/APP_MGR/1) with the
       `.mdt` and `.b00`-`.b07` files concatenated in one physically
       contiguous buffer (2.2 MB for `fpctzapp`), plus `mdt_len`,
       `img_len` and its physical address; and unload,
       `TZ_OS_APP_SHUTDOWN_ID` (APP_MGR/2). `fpctzapp` is a 32-bit ELF,
       so before the first 32-bit app downstream loads `cmnlib` with
       `TZ_OS_LOAD_SERVICES_IMAGE_ID` (APP_MGR/7); `cmnlib64` is loaded by
       the bootloader (`qcom,commonlib64-loaded-by-uefi`), and the app
       region notification is skipped (`qcom,appsbl-qseecom-support`).
    2. **Commands with a second buffer** ("modfd"): the HAL's command
       (64 bytes) carries the physical address of a separate 4 or 8 KiB
       buffer that the kernel patches in at offset 4 *(observed)*. Mainline
       `app_send` takes only one request and one response buffer, which
       must come from `qcom_tzmem`. Needed: a way to hand TZ the address of
       a user-visible, physically contiguous buffer (dma-heap or a
       driver-owned `qcom_tzmem` buffer mapped to userspace), and, where TZ
       has the whitelist feature, `TZ_APP_QSAPP_SEND_DATA_WITH_WHITELIST_ID`
       (TZ_APPS/0/6) with the scatter list.
    3. **Re-entrancy and listeners**: `INCOMPLETE` handling, listener
       register/deregister/response (`TZ_OS_REGISTER_LISTENER_ID`,
       `..._DEREGISTER_...`, `..._LISTENER_RESPONSE_HANDLER_ID`, QSEE_OS/
       LISTENER 1/2/3/5) and `TZ_OS_CONTINUE_BLOCKED_REQUEST_ID` (4), only
       if `fpctzapp` or the keymaster TA call a listener (`qseecomd`
       serves them on 4.14: RPMB, secure file system). Load, build-info
       and unload need none (2026-12-05); the template and enrolment
       commands are not tested yet.
    4. **A userspace interface**: a character device, either
       ABI-compatible with downstream `/dev/qseecom` (so the closed HAL
       and `libQSEEComAPI.so` run unchanged on a libion shim over
       dma-heap) or a new, smaller one for an open HAL.
    5. **Memory**: the HAL's buffers come from the downstream `qsecom`
       ion heap (heap 27, type DMA, on `qseecom_mem`, a 20 MiB
       `shared-dma-pool` at `0x5e400000`; `trinket-ion.dtsi`,
       `trinket.dtsi`). A mainline CMA dma-heap on the same region can
       stand in. Mainline `qcom_tzmem` allocates
       TZ-shared memory with `dma_alloc_coherent()` on the SCM device into
       a `genpool`; without SHM bridge (`QCOM_TZMEM_MODE_SHMBRIDGE` off, or
       TZ says not supported) that plain contiguous memory is what TZ gets,
       the same as on 4.14.
    6. **Clocks and bus votes** for the crypto engine around app load and
       commands (downstream `qcom,msm-bus` "qseecom-noc" and CE clocks);
       on mainline interconnect and `gcc` CE clocks. Not needed for
       load and build-info: the 2026-12-05 test voted for none, and 4.14
       logs "qseecom clocks handled by other subsystem".
    7. **Allow-listing doha** (its machine compatible, in a mainline DT
       that doesn't exist yet) once re-entrant calls are handled or shown
       not to occur.
    This is out-of-tree work at first. Upstream has accepted the
    QSEECOM SCM calls only for in-kernel clients so far.
  - **Route B, `qcomtee` (unlikely on doha).** `drivers/tee/qcomtee`
    selects `QCOM_TZMEM_MODE_SHMBRIDGE` and talks to QTEE through
    `QCOM_SCM_SMCINVOKE_INVOKE` (owner TRUSTED_OS 50, svc 6, cmd **2**).
    Our 4.14 tree only has the older `smcinvoke.c` (cmd 0x32000600/601,
    that is cmd **0**/1, mainline's `..._INVOKE_LEGACY`), disabled in
    `amogus_doha_defconfig` though `trinket.dtsi` has a `qcom,smcinvoke`
    node, and no SHM bridge code. So a missing `/dev/smcinvoke` proves
    nothing, but doha's TZ probably predates the cmd-2 interface. Even if
    it worked, `fpctzapp` is a legacy QSEE app, not a QTEE object service.
    A first mainline boot answers it from `dmesg`: `qcom_tzmem` logs "SHM
    Bridge not supported" when `QCOM_SCM_INFO_IS_CALL_AVAIL` for SVC_MP
    0xc cmd 0x1c fails (`qcom_tzmem_init()` → `qcom_scm_shm_bridge_enable()`);
    `qcom_scm_qtee_init()` registers the `qcomtee` device only when the
    probe call does not return `-EIO`, and `qcomtee_probe()` then logs the
    QTEE version. `qcom_scm_qseecom_init()` logs the QSEECOM version even
    on machines not on the allow-list.
  - **Elsewhere.** No mainline Qualcomm phone is known to run a closed
    fingerprint TA. The open userspace side exists for 4.x kernels:
    Sony's Apache-2.0 HAL drives FPC and Egis TAs over QSEECom, including
    an Egis TA on SM6125 (`seine`).
  - **Also needed outside the TZ path:** a sensor driver for the IRQ
    (sysfs `irq` with `poll` notification, wakeup source), reset and the
    two LDO enables, following our DT and the GPL `fpc1020_tee.c`
    (upstream needs a DT binding for `fpc,fpc1020`); the variant pick
    (`/proc/hw/fps_id` comes from the downstream `utags` driver); and the
    QSEE keymaster TA, because the FPC TA gets its auth-token key from
    `keymaster64` (command 0x205) during start-up *(observed)*. A software
    KeyMint can't supply that key *(inferred)*.
  - **Userspace, two options:** (a) shim: keep the closed HAL and
    `libQSEEComAPI.so` on an ABI-compatible `/dev/qseecom` plus a libion
    shim over dma-heap; (b) clean-room HAL (AIDL fingerprint in Rust)
    over an open QSEECom client, from [fingerprint-fpc.md](fingerprint-fpc.md)
    and the public Sony HAL. (b) also drops the HIDL extensions, which
    don't register on this build anyway.
- **Data path.** doha has IPA v4.2 (`qcom,ipa-hw-ver = <16>` in
  `trinket.dtsi`); mainline has `drivers/net/ipa/data/ipa_data-v4.2.c`.
  The mainline modem netdev `rmnet_ipa%d` plus rtnetlink-created rmnet
  links replace the downstream private ioctls, so `netmgrd` can't just
  be rerun: its replacement must create rmnet links and do the WDS
  bind/start-network exchange itself.
- **soc0 sysfs.** Mainline `socinfo.c` provides `soc_id`, `family`,
  `revision`, `machine`, `serial_number`; `hw_platform` and `images` are
  downstream-only. gnss and xtra-daemon read them *(tolerance
  unverified)*.
- **Out of the 39.** `ipacm` (open source, not in this list) talks to
  `/dev/ipa` and `rmnet_ipa` ioctls, so it also breaks on mainline; it
  needs its own analysis.

## Sensors stack (#129)

Not in the 39 (its daemons come from `vendor/qcom/common` or AOSP), so
it has its own pages: [interfaces/sensors/](interfaces/sensors/INDEX.md)
and the layer-2 doc [sensors.md](sensors.md). Short form:

| Piece | Verdict | Deciding interfaces | Mainline source | Label |
|---|---|---|---|---|
| `sensors.qti` | drop | `/dev/diag` only (SSC diag logging); sensors work with it stopped | - | observed |
| `adsprpcd sensorspd` | replace (hexagonrpcd) | `/dev/adsprpc-smd-secure`, 4.14 `FASTRPC_IOCTL_INIT` with `ATTACH_SENSORS`; serves registry/config files to the sensors PD | `drivers/misc/fastrpc.c` (`FASTRPC_IOCTL_INIT_ATTACH_SNS`), hexagonrpcd `-s` | observed + spec |
| sensors HAL (`sensors.ssc.so`, `libssc`, `libsnsapi`) | runs (to be tested) | AF_QIPCRTR to QMI svc 400 on the ADSP, `/dev/diag`, persist files | `net/qrtr/` | observed |
| `sensors.moto.so`, ToF (`sensors.tof.vl53l1.so`, `vl53l1_daemon`) | drop | not loaded on our build; ToF is on an AP I2C bus | `drivers/iio/proximity/vl53l0x-i2c.c` / `vl53l1x-i2c.c` | observed |

The blocker is in the kernel, not in userspace: mainline `sm6125.dtsi`
has no ADSP remoteproc, glink edge or fastrpc node yet *(spec)*.

## `/dev/diag` missing: daemon tolerance test

Method *(observed)*: on the test phone (no SIM) `/dev/diag` (tmpfs, `crw-rw----
system vendor_qti_diag u:object_r:vendor_diag_device:s0`) was renamed away
for everyone, then each init service whose daemon links libdiag was
restarted through init (`setprop ctl.restart`), so every daemon started
with `open("/dev/diag")` failing with ENOENT. `vendor.shsusrd` and
`vendor.mutualex` (normally stopped) were started too. After about 4
minutes: service state, pids, logcat and tombstones were checked, and
`strace -f -e trace=open,openat` was attached for 8 s to the long-running
ones. Then the node was renamed back, the services restarted and the full
`init.svc.*` list compared with the one before (identical).

| Daemon (init service) | Result without `/dev/diag` | Notes |
|---|---|---|
| `adpl` (`vendor.dataadpl`) | keeps running | no `diag` fd afterwards; no retries in strace |
| `cnd` (`vendor.cnd`) | keeps running | same |
| `ims_rtp_daemon` | keeps running | same |
| `imsdatadaemon` | keeps running | same |
| `imsqmidaemon` | keeps running | same |
| `ipacm-diag` | keeps running | same; its only purpose is diag logging, so it idles |
| `netmgrd` (`vendor.netmgrd`) | keeps running | same |
| `qti` (`vendor.dataqti`) | keeps running | same |
| `qcrild`, `qcrild2` | keep running | both IRadio/IRadioConfig slot HALs stayed registered in `lshal`; telephony `phone`/`isub` services present |
| `port-bridge`, `ATFWD-daemon`, `lowi-server` | keep running | held no diag fd even with the node present, so libdiag does not open it there at start |
| `shsusrd` | runs, one exit | exited with status 0 once about 3 min after start and init restarted it; not shown to be diag-related (it is normally stopped, so there is no baseline) |
| `mutualex` | stops at once | its normal state; not attributable to diag |

Across the run: pids did not change after the restarts (no restart loop),
no new tombstone (newest is from 2026-11-27), and no strace hit on "diag"
for adpl, cnd, ims_rtp_daemon, imsdatadaemon, imsqmidaemon, ipacm-diag,
netmgrd, qti (the two qcrild strace runs were cut short, but their
services and HALs were up). With the node present, those eight each hold
one `diag` fd; without it they hold none. Not tested: a SIM and a call or
data session with no diag (nothing tested here exercises it; the daemons
only use diag for logging as far as the node is concerned), and a
daemon-side message on the failed open (logcat showed none). So no stub
is needed for `/dev/diag`: a mainline userspace can omit it.

## Open questions

1. Do the `runs (+shim)` daemons tolerate a missing `/sys/bus/msm_subsys`?
   Only `port-bridge` was tested. (`/dev/diag` is settled, below.)
2. ~~Does SM6125's TZ support the SHM bridge `qcomtee` needs?~~ Answered
   in #130 step 1 (`fingerprint-mainline.md`). Fingerprint verdict: **Route A
   possible, unverified; qcomtee ruled out (indirect evidence).** BOOT6.md:
   this TZ accepts the SHM bridge but then rejects the PAS calls, so
   `qcomtee` probably has no usable transport here (not tested). Route A (legacy QSEECOM SCM
   calls, partly in mainline `qcom_scm.c`) is the path: it needs app
   loading, modfd buffers, possibly listeners, a char device and a sensor
   driver (see "ion and qseecom"). It works on 4.14 today; whether it
   works on mainline with the SHM bridge off needs one hardware test
   (described in `fingerprint-mainline.md`).
3. Which interface does `irsc_util` call? Not traced (one-shot at boot):
   a boot-time strace is needed to settle `drop`.
4. `lowi-server` and `xtwifi-client`: does positioning work without
   Wi-Fi assistance (GNSS-only)? Not tested.
5. What does `netmgrd` do when `rmnet_ipa0` ioctls fail? Not tested on
   the phone (no SIM; rmnet links already existed, so link creation was
   not observed).
6. Does the modem boot and register QMI services under mainline
   remoteproc (`qcom_q6v5_mss.c`) without `pm-service`? Belongs to #87.
