# `libmdmdetect.so`: modem and subsystem discovery (#122)

Layer-2 document for the vendor library `/vendor/lib64/libmdmdetect.so`
(and its 32-bit twin `/vendor/lib/libmdmdetect.so`), part of #115.
Layer 1: [interfaces/lib/libmdmdetect.so.md](interfaces/lib/libmdmdetect.so.md).
Written under the clean-room rules in [README.md](README.md): what the
library reports and how callers use it, in our own words. No disassembly,
no reconstructed code, no copied log strings or tables.

Labels: *(observed)* = seen on the test phone (`<test-unit>`, LineageOS 24.0
test build, msm-4.14 `lts` kernel 4.14.357, no SIM, 2026-12-01);
*(spec)* = public source, linked; *(binary, unverified)* = read from the
blob or its callers' blobs, not confirmed at run time.

## Purpose

`libmdmdetect` answers one question for the Qualcomm vendor daemons: which
modems (internal Q6 modem, or external "eSoC" modems such as an MDM9x55 or
SDX55 attached over HSIC/PCIe) and which other remote processors does this
board have, and how is each one reached. It answers it by walking two
downstream-only sysfs buses, `/sys/bus/esoc/devices` (external modems) and
`/sys/bus/msm_subsys/devices` (subsystem-restart devices), and fills one
fixed-size C struct. It keeps no state, opens no device nodes and talks to
nobody: every call re-reads sysfs *(binary, unverified)*.

On doha the answer is always the same: no eSoC, one internal modem called
`modem` *(observed: sysfs; binary: how it's mapped)*. Most callers only
need it on boards with an external modem; on doha they fall back to
`ro.baseband` or ignore the result (see "How each caller uses the result").

## Exported API

The library exports eleven functions and one data object *(binary,
unverified: dynamic symbol table)*:

| Symbol | Used by anything on doha? |
|---|---|
| `get_system_info` | **yes: the only symbol any doha binary imports** |
| `get_subsystem_info`, `get_esoc_details`, `esoc_supported`, `esoc_framework_supported`, `get_peripheral_state`, `get_soc_name`, `get_soc_link`, `get_soc_extra_link_info`, `get_soc_port`, `get_soc_ramdump_path` | no importers |
| `supported_modems` (data, 9 pointers to eSoC names) | no importers |

Importers of `get_system_info`, from the dynamic symbol tables of every
ELF in the built `out/target/product/amogus_doha` *(binary, unverified)*:

- executables: `ATFWD-daemon`, `pm-proxy`, `pm-service`, `rmt_storage`,
  `cnss-daemon_moto` (running as service `cnss-daemon`; it comes from
  `device/motorola/common`, not from the amogus blob directory, so it has no
  layer-1 page) and `cnss-daemon` (installed, not started)
- libraries: `libdsutils.so` (in `ds_get_target`),
  `libril-qc-hal-qmi.so` (in `qcril_qmi_load_esoc_info`),
  `liblbs_core.so` (in `getLBSProxy`), `libperipheral_client.so`
  (in `pm_show_peripherals`, which nothing imports)
- the 32-bit copies of `libdsutils`, `libril-qc-hal-qmi` and
  `libperipheral_client` link the 32-bit library. No 32-bit process that
  loads them was seen running.

The other 10 of the 14 daemons on the layer-1 page only have the library
in their closure through `libdsutils` (`ds_get_target`), `liblbs_core` or
`libril-qc-hal-qmi`.

A replacement therefore needs `get_system_info` with the exact struct
layout below. The other symbols can be left out: no binary on doha would
fail to load (the dynamic linker only resolves imported symbols).

### Names from public sources

No public copy of the vendor header `mdm_detect.h` was found (web search,
2026-12-01). Public open-source code that calls the library does exist and
fixes the names used here:

- `hardware/qcom-caf/wlan/wcnss-service/wcnss_service.c` (BSD, in our tree
  and in AOSP/CAF): declares `struct dev_info`, calls
  `get_system_info(&info)`, treats a return value `> 0` as failure, reads
  `info.num_modems`, loops over `info.mdm_list[i].type` and compares it
  with `MDM_TYPE_EXTERNAL` *(spec:
  [wcnss_service.c](https://github.com/LineageOS/android_hardware_qcom_wlan/blob/lineage-21.0-caf/wcnss-service/wcnss_service.c);
  local copy `~/android/doha-24.0/hardware/qcom-caf/wlan/wcnss-service/wcnss_service.c`)*.
- AOSP `platform/hardware/qcom/audio` commit `ae9a10c` (2014) removed a
  call `get_system_info(&mdm_detect_info)` followed by a check of
  `mdm_detect_info.num_modems > 0`; its message says the library is
  binary-only *(spec:
  [ae9a10c](https://android.googlesource.com/platform/hardware/qcom/audio/+/ae9a10c%5E!/))*.
- `vendor/qcom/opensource/audio/.../audio_extn/pm.h` says a 32-byte name
  limit `MAX_NAME_LEN` comes from `mdm_detect.h` *(spec: file in our tree)*.
- The C++ symbol `qcril_qmi_copy_modem_info(mdm_info*, esoc_mdm_info*)` in
  `libril-qc-hal-qmi.so` names the per-entry struct `struct mdm_info`
  *(binary, unverified: mangled symbol name)*.

A GitHub repository with what looks like leaked Qualcomm proprietary
source of a client of this library came up in the search; it was not read
and must not be used.

### `int get_system_info(struct dev_info *info)`

- **Argument**: pointer to a caller-allocated `struct dev_info` (10808
  bytes, below). Every caller on doha zeroes the whole struct with
  `memset` before the call *(binary, unverified: all eight call sites)*.
  The library itself only zeroes the two counters, so entries it doesn't
  fill keep whatever the caller put there *(binary, unverified)*.
- **Returns** *(binary, unverified)*:
  - `0`: success; `num_modems` and `num_additional` are valid. This
    includes the case "no subsystems at all" (empty `devices` directory),
    which returns 0 with both counters 0.
  - `1`: failure. Cases: `info` is NULL; an eSoC entry exists but its
    details can't be read; more than 4 modems or more than 8 additional
    subsystems; `/sys/bus/msm_subsys/devices` can't be opened (missing,
    or permission denied); `get_subsystem_info` reports an error for a
    `modem` entry. The counters hold what was counted up to that point
    (normally 0).
  - Callers on doha treat any non-zero value as failure; `wcnss_service.c`
    tests `> 0` *(spec)*. Return 1 for failure.
- Logs one error line under the log tag `libmdmdetect` on each failure
  *(observed: e.g. when the directory is missing)*.
- Safe to call from several threads: it writes no globals
  *(binary, unverified)*. qcrild calls it from two threads at start-up
  *(observed)*.

### Struct layout

All fields are `int` (4 bytes, little-endian) or fixed `char` arrays,
NUL-terminated; no pointers, so the layout is the same for arm64 and
arm32. Offsets and sizes *(binary, unverified)*, corroborated by every
caller zeroing exactly 10808 bytes and stepping through entries with a
900-byte stride *(binary, unverified: eight call sites)*. Field names
except `num_modems`, `mdm_list`, `type` and `MDM_TYPE_EXTERNAL` (public,
see above) are ours.

`struct dev_info` (10808 bytes):

| Offset | Size | Field | Meaning |
|---|---|---|---|
| 0 | 4 | `int num_modems` | entries used in `mdm_list` (0 to 4) |
| 4 | 4 | `int num_additional` (ours) | entries used in `extra_list` (0 to 8) |
| 8 | 4 × 900 | `struct mdm_info mdm_list[4]` | modems: eSoC modems first, then internal `modem*` subsystems |
| 3608 (0xe18) | 8 × 900 | `struct mdm_info extra_list[8]` (ours) | other recognised remote processors |

`struct mdm_info` (900 bytes):

| Offset | Size | Field (ours, except `type`) | Internal `modem` | eSoC modem |
|---|---|---|---|---|
| 0 | 4 | `int type` | 1 | 0 (= `MDM_TYPE_EXTERNAL`) |
| 4 | 32 | `name` | subsystem name, e.g. `modem` | contents of `esoc_name`, e.g. `SDX55M` |
| 36 (0x24) | 32 | `link` | `SMD` | contents of `esoc_link`, e.g. `HSIC`, `PCIe` |
| 68 (0x44) | 255 | `powerup_node` | `/dev/subsys_<name>` | `/dev/subsys_<esoc dir>`, e.g. `/dev/subsys_esoc0` |
| 323 (0x143) | 255 | `drv_port` | `N/A` | `/dev/<node>` of the eSoC's character device (from the `esoc-dev` class) |
| 578 (0x242) | 255 | `ramdump_path` | `/data/vendor/tombstones/<name>` | a path under `/data/vendor/tombstones` |
| 833 (0x341) | 32 | `esoc_node` | `N/A` | eSoC directory name, e.g. `esoc0` |
| 865 (0x361) | 32 | `extra_link_info` | not written (stays as the caller left it, normally zero) | contents of `esoc_link_info`, or `N/A` |
| 897 | 3 | padding | | |

`type` values *(binary, unverified)*: `0` external eSoC modem
(`MDM_TYPE_EXTERNAL`, public name), `1` internal modem, `2` sensor DSP
(`slpi`), `3` secure processor (`spss`). Only `0` and `1` are ever in
`mdm_list`; `2` and `3` only in `extra_list`. libdsutils labels type 0
"external" and anything else "internal" in its logs *(binary,
unverified)*.

## What it reads on 4.14 and how that maps to the result

### Kernel side (public)

- `/sys/bus/msm_subsys/devices/subsysN/`: one device per remote processor
  registered with the downstream subsystem-restart framework, bus name
  `msm_subsys`, device name `subsys%d`, attributes `name`, `state`
  (`ONLINE`/`OFFLINE`/`OFFLINING`), `crash_count`, `restart_level`
  (`SYSTEM`/`RELATED`), `firmware_name`, `system_debug`
  *(spec: `drivers/soc/qcom/subsystem_restart.c` in
  [our msm-4.14](https://github.com/christiaan/android_kernel_motorola_msm-4.14/blob/lts/drivers/soc/qcom/subsystem_restart.c),
  `subsys_attrs[]`, `subsys_bus_type`)*. Each also gets a character device
  `/dev/subsys_<name>`; opening it powers the processor up, closing it
  drops the vote *(spec: same file, `subsys_device_open`/`_close`)*.
- `/sys/bus/esoc/devices/esocN/`: one device per external modem, with
  attributes `esoc_name`, `esoc_link`, `esoc_link_info`; a char device
  `/dev/esoc-N` in class `esoc-dev` *(spec: `drivers/esoc/esoc_bus.c`,
  `drivers/esoc/esoc_dev.c` in the same tree)*.

On doha *(observed, 2026-12-01)*:

| dir | `name` | `state` | `firmware_name` | `restart_level` |
|---|---|---|---|---|
| subsys0 | modem | ONLINE | modem | SYSTEM |
| subsys1 | adsp | ONLINE | adsp | SYSTEM |
| subsys2 | cdsp | ONLINE | cdsp | SYSTEM |
| subsys3 | ipa_fws | ONLINE | ipa_fws | SYSTEM |
| subsys4 | venus | ONLINE | venus | SYSTEM |
| subsys5 | a610_zap | ONLINE | a610_zap | SYSTEM |

`/dev/subsys_{modem,adsp,cdsp,ipa_fws,venus,a610_zap}` exist (owner
system:system, mode 0640). `/sys/bus/esoc` does not exist
*(observed)*.

### Library side

What a call does, as seen from outside *(observed: strace of qcrild,
gnss, netmgrd, port-bridge, pm-proxy, shsusrd start-ups; the order and the
set of files are the same in every trace)*:

1. `stat("/sys/bus/esoc/devices")`. On doha: ENOENT, so step 2 is skipped.
2. If it exists: for each entry not starting with `.`, read its
   `esoc_name`; entries whose name is in the library's list of nine
   supported eSoC names (Qualcomm MDM9x15 to MDM9x55, SDX50M, SDX55M,
   SDXPRAIRIE and one more) become a `type 0` entry in `mdm_list`, filled
   from the attributes as in the table above *(binary, unverified)*.
3. `opendir("/sys/bus/msm_subsys/devices")`. Failure: return 1.
4. For each entry not starting with `.`, read `<entry>/name` (newline
   stripped, max 32 bytes). Unreadable entries are skipped *(binary,
   unverified)*. It reads only `name`, never `state` or the other
   attributes *(observed)*.
5. Classify by name *(binary, unverified)*:
   - starts with `esoc`: skipped (eSoC modems also register a
     `subsys` device; they were already handled in step 2);
   - starts with `modem`: appended to `mdm_list` as `type 1`;
   - exactly `slpi` or `spss`: appended to `extra_list` as type 2 or 3;
   - anything else (on doha: `adsp`, `cdsp`, `ipa_fws`, `venus`,
     `a610_zap`): ignored.
6. Return 0.

So on doha `get_system_info` returns 0 with *(binary, unverified, matches
everything observed)*:

```
num_modems     = 1
num_additional = 0
mdm_list[0]    = { type 1, name "modem", link "SMD",
                   powerup_node "/dev/subsys_modem", drv_port "N/A",
                   ramdump_path "/data/vendor/tombstones/modem",
                   esoc_node "N/A", extra_link_info untouched }
```

(The value of `ramdump_path` is built from a directory and the name; the
directory `/data/vendor/tombstones` is in the layer-1 string list.)

## How each caller uses the result

All *(binary, unverified)* unless marked. "Doha result" is what the caller
does with the real answer above; "on failure" is what it does when the
function returns non-zero (what happens on mainline with the blob
unchanged).

| Caller | Fields read | Doha result | On failure |
|---|---|---|---|
| `libdsutils` `ds_get_target()` (used by netmgrd, port-bridge, shsusrd, `libdsi_netctrl`, `libqmi_client_helper`, `libqmi_client_qmux`, `liblqe`, `libril-qc-hal-qmi`) | `num_modems`, every entry's `type` (logging), `mdm_list[0].name` against eSoC names, `mdm_list[0].link` against link names, with a 2-modem case | `name` "modem" matches no eSoC name, so it falls through to its own target detection from properties, **exactly as on failure** (the cached result starts at -1, so both paths take the same fallback) | same fallback; no difference |
| `libril-qc-hal-qmi` `qcril_qmi_load_esoc_info()` (qcrild) | return value, `num_modems` (≥ 3 is an error; 2: picks the external one as primary), then copies `type`, `name`, `link`, `powerup_node` of the chosen entry | primary modem name `modem`; qcrild then registers a client with the Peripheral Manager (`vendor.qcom.IPeripheralManager`, i.e. `pm-service`) for that name *(observed: two log lines about linking to that binder service in a normal start, none when the directory is missing)*. Opening `powerup_node` happens only if an eSoC voting feature is enabled; qcrild never opened `/dev/subsys_modem` in any trace *(observed)* | logs, skips the modem info and the Peripheral Manager registration, keeps running, registers its radio HALs *(observed)* |
| `liblbs_core` `getLBSProxy()` (GNSS HAL and the location daemons) | `num_modems`, `type` (matched against a configured modem type), `name`, `powerup_node`, `type` of the match | stores name/node of the matching modem and registers with the Peripheral Manager for it *(observed: the GNSS HAL contacts it in a normal start, not when the directory is missing)* | skips the Peripheral Manager, keeps running *(observed for the GNSS HAL)* |
| `rmt_storage` | `num_modems`, every `mdm_list[i].name` compared with `modem` | finds `modem`, continues | falls back to `ro.baseband`; continues if it is one of a list of MSM-type values. On doha `ro.baseband` = `msm` *(observed)*, so it continues. It exits only if `ro.baseband` is unset/unknown |
| `pm-service` | `num_modems`, `num_additional`, `mdm_list[i]` and `extra_list[i]`: `name` (against its built-in peripheral table) and `powerup_node` (the node it opens to hold the processor up) | creates one peripheral, `modem`, and holds `/dev/subsys_modem` open *(observed: its only `subsys` fd, MAINLINE-ANALYSIS.md)* | its peripheral set-up returns an error; what `main` then does was not traced (service not stoppable, see below) |
| `pm-proxy` | `num_modems`, `type` (≤ 1), `name` (skips `SDX50M`/`SDX55M`), at most 2 entries | registers and connects a Peripheral Manager client for `modem`, then sleeps forever | **exits with status 1** (init restarts it) |
| `ATFWD-daemon` | `mdm_list[0].link` (`HSIC` or not) | only called when `ro.baseband` is an MDM-type value; on doha (`msm`) it is never called *(observed: no access to either sysfs bus in a 20 s run)* | logs, keeps a default |
| `cnss-daemon_moto` | `num_modems` (then reads `ro.baseband`); in a second pass each `name`, to register a Peripheral Manager client for the matching modem | registers with `pm-service` for `modem` | logs, skips the Peripheral Manager registration |
| `libperipheral_client` `pm_show_peripherals()` | `num_modems`, `name` | not called by anything on doha | returns -1 |

`wcnss_service.c` *(spec)* is not built for doha (it is for the older
Pronto/WCNSS Wi-Fi), but shows the same pattern: only `num_modems` and
`type` matter to it.

Summary: the only place where doha's real answer behaves differently from
a failed call is **the Peripheral Manager vote for `modem`** (qcrild,
the GNSS HAL via liblbs_core, cnss-daemon, pm-proxy, pm-service). Everything else
either never calls the function on doha or falls back to `ro.baseband` /
its own detection with the same outcome.

Not part of the library, but easy to confuse with it: **qcrild also walks
`/sys/bus/msm_subsys/devices/*/name` itself** (a "PIL monitor" thread in
`libril-qc-hal-qmi`). It looks for the subsystems named `adsp` and
`bg-wear` and reads the `state` file of the one it finds (on doha
`subsys1/state`, i.e. `adsp`) *(observed: strace; names: binary,
unverified)*. With the directory missing it finds nothing and carries on
*(observed)*. A fake tree (option B below) would have to provide
`adsp/state` as well to keep that monitor working; a replacement library
doesn't touch it.

## Mainline mapping

- Neither bus exists on mainline. Remote processors are in
  `/sys/class/remoteproc/remoteprocN/` with `name`, `state` (`offline`,
  `suspended`, `running`, `crashed`, `invalid`; writing `start`/`stop`
  boots or stops it), `firmware`, `coredump`, `recovery`
  *(spec: [Documentation/ABI/testing/sysfs-class-remoteproc](https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/tree/Documentation/ABI/testing/sysfs-class-remoteproc),
  `drivers/remoteproc/remoteproc_sysfs.c`)*.
- The remoteproc `name` of a Qualcomm PAS processor is the driver's
  `sysmon_name`: `modem`, `adsp`, `cdsp` (e.g. the SM6115 entries)
  *(spec: `drivers/remoteproc/qcom_q6v5_pas.c`, Linux 19cc08c)*. Mainline
  has no SM6125 PAS compatible yet (#87), so the names on doha are an
  assumption until that exists. The MSS driver uses the platform device
  name instead (`drivers/remoteproc/qcom_q6v5_mss.c`) *(spec)*.
- There is no `/dev/subsys_*`: processors with `auto-boot` start at probe
  and nothing has to hold them up. The Peripheral Manager (`pm-service`,
  `pm-proxy`) is dropped on mainline (MAINLINE-ANALYSIS.md).
- External modems on mainline sit on the MHI bus (`/sys/bus/mhi/devices`,
  `drivers/bus/mhi`), not eSoC; doha has none, so `type 0` entries never
  occur.
- A mapping for a replacement that wants to report what 4.14 reports:
  for each `/sys/class/remoteproc/*/name` starting with `modem` add a
  `type 1` entry (`link` `SMD`, `powerup_node` `/dev/subsys_<name>` even
  though it doesn't exist, `drv_port` and `esoc_node` `N/A`,
  `ramdump_path` `/data/vendor/tombstones/<name>`); `slpi`/`spss` go to
  `extra_list` as types 2/3; everything else is ignored.

## Tolerance experiments

Method *(observed)*: service stopped with `setprop ctl.stop`; binary run
by hand as root under `strace -f` for 20 s inside `unshare -m`, after
`mount -o rprivate none /`, then service restarted and checked. Modes:

- **missing** (= mainline): tmpfs mounted on `/sys/bus/msm_subsys`, so
  `/sys/bus/msm_subsys/devices` doesn't exist: `get_system_info` returns 1.
- **fake**: tmpfs on `/sys/bus/msm_subsys` holding only
  `devices/subsys0/name` = `modem`.
- **base**: no mount.

| Daemon | Mode | Result *(observed)* |
|---|---|---|
| qcrild (slot 1) | base | runs 20 s; registers `IRadio/slot1` (1.0-1.5) and `IRadioConfig`; spawns `qmi_motext_hook`; contacts the Peripheral Manager |
| qcrild | missing | `get_system_info` called from two threads, both fail; its own PIL monitor's scan fails too; still running after 20 s, same radio HALs registered, `qmi_motext_hook` spawned, same log volume (743 vs 745 lines); **no Peripheral Manager contact** |
| qcrild | fake | same as base, including the Peripheral Manager contact |
| GNSS HAL (`android.hardware.gnss@2.1-service-qti`) | base | one `get_system_info` call; registers `gnss@2.1::IGnss/default`; contacts the Peripheral Manager (two log lines, as qcrild) |
| GNSS HAL | missing | `get_system_info` called twice, both fail; runs 20 s; registers `gnss@2.1::IGnss/default`; **no Peripheral Manager contact** |
| ATFWD-daemon | missing | never touches either bus (as predicted from `ro.baseband` = `msm`); runs 20 s, talks QMI normally |
| loc_launcher (+ lowi-server, slim_daemon, xtra-daemon it spawns) | missing | none of the four touches either bus in 20 s (the #117 baseline trace doesn't either); all children started and stayed up |
| port-bridge | missing | logs one `libmdmdetect` error, keeps running (MAINLINE-ANALYSIS.md, #117) |
| imsdatadaemon | — | not testable by hand: it exits at once without the init-created socket `ims_datad`, before reaching any `libmdmdetect` code. It doesn't import `get_system_info`; its closure gets the library through `libdsutils`, where the result makes no difference (above) |

**Accidental test, 2026-12-01 13:31-13:44** *(observed)*: the #117
port-bridge experiment used toybox `unshare -m` without making `/`
private, so its bind mount of an empty directory over
`/sys/bus/msm_subsys` propagated to init's mount namespace (16 stacked
entries in `/proc/1/mountinfo`). Every service init started in that window
saw no `devices` directory (`opendir` failed with ENOENT, or EACCES for
domains not allowed to read the directory that was mounted there). We
removed it at 13:44. Services started in the window and still running at
13:48, 13 to 17 minutes later: port-bridge, qcrild (slot 1, with
`IRadio/slot1` and `IRadioConfig` registered), qmi_motext_hook, the GNSS
HAL (all `IGnss` versions registered), ATFWD-daemon, qti, and netmgrd
(one instance, later restarted by someone else). The #117 statement that
port-bridge ran in a *private* namespace is therefore not accurate, and
anything measured on the phone between 13:31 and 13:44 (including the
netmgrd work in #121) ran with `/sys/bus/msm_subsys/devices` missing.

Not tested (forbidden or not on the allowed list): `pm-service`
(`vendor.per_mgr`), `rmt_storage`, `pm-proxy`, `netmgrd`, `cnss-daemon`,
`adpl`, `qti`, `shsusrd`, `garden_app`, `xtwifi-client`. For those the
table above gives the binary reading.

Lesson for later experiments: with toybox, run
`unshare -m sh -c 'mount -o rprivate none / && ...'` and check
`grep -c <path> /proc/1/mountinfo` is 0 afterwards.

## Recommendation

**On mainline: nothing beyond an open stub, and no fake sysfs tree.**

Reasons:

1. Every daemon tested keeps running and registers its HAL when the
   function fails (qcrild, GNSS, ATFWD, port-bridge, and in the accidental
   window also qti and netmgrd) *(observed)*. `rmt_storage` and
   `ds_get_target` fall back to properties with the same outcome as the
   real answer on doha *(binary, unverified)*.
2. The only thing doha's real answer adds is the Peripheral Manager vote
   for `modem`. On mainline `pm-service`/`pm-proxy` are dropped and
   remoteproc boots the modem by itself, so that vote must *not*
   happen: reporting a modem would make qcrild, cnss-daemon and the
   location stack look for `vendor.qcom.IPeripheralManager`, which won't
   exist (whether they block on it is untested). The failure path is the
   one we have actually seen working.
3. `pm-proxy` exits on failure, but it is dropped anyway.

Concretely:

- **Option A (recommended): open stub `libmdmdetect.so`** exporting only
  `get_system_info`, which sets `num_modems` = `num_additional` = 0 and
  returns 1, without touching sysfs. Same behavior as the blob on a
  mainline kernel, minus a closed binary. Build both arm64 and arm32 if
  any 32-bit consumer stays. Small enough for C; a Rust `cdylib` with a
  `#[repr(C)]` struct also works.
- **Option B: a modem-reporting replacement** following the "Mainline
  mapping" above (return 0, one `type 1` `modem` entry from
  `/sys/class/remoteproc`). Only if a daemon turns out to need a modem
  entry on mainline, and only together with a Peripheral Manager answer
  (or after checking that every client copes with its absence). The `fake`
  run shows qcrild treats such an entry exactly like the real one.
- **Option C: fake `/sys/bus/msm_subsys` tree** (tmpfs from an init
  script). Not recommended: needs a mount over `/sys/bus`, SELinux labels
  for it, and `state` files for qcrild's PIL monitor; it buys nothing over
  option B.
- **Keep the blob** (do nothing at all): also works, it only logs one
  error per call. Choose A only to get rid of the binary.

On the 4.14 kernel (current builds) a replacement must reproduce the doha
answer exactly (option B against `/sys/bus/msm_subsys`), because
`pm-service` and its clients are still in use there.

## Open questions

1. What does `pm-service` do when its peripheral set-up fails (exit,
   or run with no peripherals)? Not testable without stopping
   `vendor.per_mgr`. Irrelevant on mainline if it's dropped.
2. Do qcrild, cnss-daemon and liblbs_core block or retry when
   `get_system_info` reports a modem but no Peripheral Manager service is
   registered? Only matters for option B on mainline.
3. Is a failed modem vote noticeable for qcrild with a SIM (calls, data)?
   The tests ran without a SIM.
4. Does any 32-bit process load the 32-bit library on doha? None seen
   running; the 32-bit `liblbs_core` doesn't link it in `out/`.
5. `cnss-daemon_moto` has no layer-1 page (it isn't in the amogus blob
   directory). Its tolerance is from the binary only.
6. Mainline remoteproc names on SM6125 (`modem`, `adsp`, `cdsp`) are
   assumed from SM6115; confirm once #87 has PAS support.
7. `get_peripheral_state` and the `get_soc_*` functions are unused on doha
   and not described in detail; document them only if another device
   needs them.
