# Clean-room plan: from interface pages to replacement daemons

How we get from the generated interface pages ([README.md](README.md), #115)
to open replacements for doha's closed vendor daemons, with agents doing
most of the work. Status 2026-12-01: step 1 (generated pages) done; nothing
below has started.

## Goal: a mainline kernel

The goal is doha on a mainline Linux kernel with Android on top
(owner, 2026-12-01; umbrella ticket #87). Replacing blobs is a means to
that, not the goal itself. This decides what gets replaced:

- **Only blobs that can't run on mainline need replacing.** QMI over
  QRTR is the same on mainline and the modem firmware doesn't change, so
  many blobs may keep working on a new kernel. Blobs that use interfaces
  only Qualcomm's 4.14 kernel has (old shared-memory, rmnet control, SMD,
  IPA, `qseecom` nodes and ioctls) stop working and must be replaced, or
  dropped if mainline doesn't need their function.
- **Where open code for mainline exists, we use it** instead of writing
  our own: Linaro's `qrtr`/`qrtr-ns`, `pd-mapper`, `rmtfs` and
  `tqftpserv` replace the modem boot chain (`qrtr-ns`, `pd-mapper`,
  `rmt_storage`, `tftp_server`) and already run on mainline SM6125 phones
  under postmarketOS. Fixes doha needs go upstream to Linaro.
- **Our Rust daemons target mainline interfaces.** Where we test them on
  today's 4.14 builds before a mainline kernel boots, a 4.14 backend is
  allowed, kept separate so it can be removed later.
- **Releases** (owner, 2026-12-01): the 4.14 LineageOS releases keep the
  stock blobs. Replacements only ship as part of a future mainline build,
  as its own release line, once that build is usable.

Most of what ties doha to 4.14 is outside these daemons: GPU (Adreno
blobs over `kgsl`), display, ion buffers, Wi-Fi (`qcacld-3.0`), audio,
sensors and camera. That's #87's work, not this plan's.

## Roles

Three roles, each a separate session. A session never switches roles.

| Role | Who | May read | Writes |
|---|---|---|---|
| **Documenter** | agent (Opus for binary work, Sonnet for phone-only observation) | the blobs, any tool output, the phone, public specs | `docs/clean-room/<daemon>.md` (layer 2) |
| **Implementer** | a fresh agent session | `docs/clean-room/` and public specs only | the replacement's source |
| **Reviewer** | the owner, helped by a review agent | everything | approves or rejects each layer-2 doc and each implementation |

The implementer's brief lists its allowed inputs explicitly. It gets no
paths to `vendor/motorola/amogus/proprietary`, no `out/` tree, and no
access to the documenter's scratch files. If it finds the documents don't
answer a question, it files the question on the ticket for a documenter;
it doesn't go and look for itself.

## Per daemon: documenter (layer 2)

One agent per daemon, one ticket per daemon, with a clear stop
condition: the layer-2 doc is committed on a branch and the PR is open.

1. **Start from layer 1**: the daemon's generated page in `interfaces/`.
2. **Public sources first**: AOSP HAL definitions, Linux and msm-4.14
   UAPI headers (ioctls), libqmi's QMI definitions, CodeLinaro's published
   QMI IDL, Linaro's `qrtr`/`pd-mapper`/`rmtfs`/`tqftpserv`. Whatever a
   public source already says is cited, not re-derived.
3. **Observe the running phone** (test unit `<test-unit>`, test build
   with `adb root`): `qrtr-lookup` for QMI service/instance IDs,
   `strace -f -p` or a restart under `strace`, `ls -l /proc/<pid>/fd`,
   `logcat`, `dumpsys`, `dmesg`, what happens when the daemon is stopped
   (`stop <service>`) and started again.
4. **Study the binary** only for what steps 2 and 3 leave open (e.g.
   which QMI messages it sends in which situation). Tools:
   `llvm-objdump`/`llvm-readelf` from the AOSP prebuilts, Ghidra or rizin
   if needed. Scratch notes and dumps stay in the session's tmp dir and
   are never committed.
5. **Write the doc** in our own words, using this outline:
   - Purpose (one paragraph)
   - Lifecycle: start, readiness, shutdown, restart behavior
   - Interfaces it provides (QMI services with IDs, sockets, HIDL/AIDL)
   - Interfaces it uses
   - Messages and sequences, per interface: requests, responses,
     indications, fields, error handling
   - Files and partitions it reads or writes, and when
   - Properties read and set
   - Permissions it needs (user, groups, capabilities, SELinux)
   - Open questions
6. **Label every claim** with its source: *(observed)* on the phone,
   *(spec)* with a link, or *(binary, unverified)*. Agent-written docs
   can be confidently wrong (Mila's repo was agent-written too), so the
   reviewer weighs claims by label, and an implementation may not
   depend on an unverified claim without a test that checks it.

Allowed in the doc: names, IDs, field layouts, sequences, error codes,
timing, behavior. Not allowed: disassembly, decompiled or reconstructed
code, pseudocode following the binary's control flow, copied tables or
log strings. See [README.md](README.md).

## Per daemon: implementer

Starts only after the owner has merged the daemon's layer-2 doc.

- **Language: Rust** (owner, 2026-12-01). These daemons parse input
  from the modem and the network, mostly as root, so memory safety
  matters most here, and the compiler catches many agent mistakes
  before the phone does. The 24.0 tree has what's needed: Rust
  toolchains in `prebuilts/rust-toolchain`, Soong `rust_binary`,
  crates such as `libc`, `nix`, `rustix`, `log`, `android_logger`,
  `anyhow`, `thiserror`, `zerocopy` and `tokio`, and binder's Rust
  backend. One shared crate for QRTR sockets and QMI message encoding
  serves all daemons; the tree has none.
  Exceptions:
  - **HIDL has no Rust backend.** Prefer implementing the AIDL version
    of an interface in Rust (fingerprint's AIDL has `rust: { enabled:
    true }`). Where only HIDL will do, a thin C++ layer calls into Rust.
  - **AIDL interfaces without a Rust backend** (radio may be one; check
    when radio comes up) get the same thin C++ layer.
  - **Existing open C code** (Linaro's `qrtr`, `pd-mapper`, `rmtfs`,
    `tqftpserv`) stays C if we use it; no rewrite just for the language.
- **Where the code lives: `christiaan/qcom-open-daemons`** on Forgejo
  (owner, 2026-12-01; checkout `~/qcom-open-daemons`). Kept out of
  `doha_android`, which holds blob-derived material, and not named after
  doha, because other Qualcomm phones (e.g. the Nokia 7.1, SDM660) run
  the same daemons. Layout: `crates/qrtr`, `crates/qmi`,
  `daemons/<name>/`, each with `Cargo.toml` (host tests) and `Android.bp`.
  Its README repeats the clean-room rule. For test builds, doha-lineage
  adds it at `vendor/open/qcom-daemons` on a test branch.
- **License: Apache-2.0** (owner, 2026-12-01). Matches AOSP and the
  Android Rust code it links against, has a patent grant, and allows
  reusing Linaro's BSD-3-Clause code (`qrtr`, `pd-mapper`, `rmtfs`,
  `tqftpserv`) as long as their notices are kept.
- **Tests**: unit tests on the host for message encoding and state
  handling, generated from the doc's sequences.

## Testing on the phone

Same rule as in #96: one component at a time, next to the real blobs.
Until a mainline kernel boots on doha, tests run on 4.14 test builds
(where a daemon has a 4.14 backend); after that, on mainline test
builds.

- Test build on a doha-lineage branch off `lineage-24.0`
  (`flash/test-build.sh lineage24`) that installs the replacement under
  its own name and overrides only that daemon's `.rc` service.
  Everything else stays on the stock blobs. Never a release build
  (see "Releases" above).
- Pass/fail: the function the daemon serves works (for the boot chain:
  modem boots, `dumpsys telephony.registry` shows service, calls and
  SMS work), and a 30-minute smoke test shows no new SSR, tombstone,
  SELinux denial or init restart loop. Mobile data tests follow the SIM
  rule in `CLAUDE.md` (a data SIM only).
- Roll back by flashing the last good build.

**Risk: `rmt_storage` and `tftp_server` write modem storage**, and so do
their replacements (`rmtfs`, `tqftpserv`). `rmt_storage` serves the modem's EFS from the `modemst1`, `modemst2`,
`fsg` and `fsc` partitions (IMEI, calibration, network settings), and
`tftp_server` writes under `/mnt/vendor/persist/rfs`. A buggy or misconfigured
replacement can corrupt them, and the phone then loses its IMEI or RF calibration.
Before testing either one: check the backup in
`~/doha/backup-20261110-<test-unit>/partitions` (`modemst1`, `modemst2`,
`fsg_a/b`, `fsc`, `persist` are there, sha256 in `SHA256SUMS`), write
down the restore steps, and ask the owner for a go-ahead for that test.

## Order

| Phase | Work | Why |
|---|---|---|
| 0 | layer-1 interface pages | done (#115) |
| 1 | **Analysis: what breaks on mainline.** For each daemon, list the kernel interfaces it uses (device nodes, sysfs, ioctls, netlink, socket families; from its interface page plus `strace` on the phone) and mark each as present on mainline or 4.14-only. Result per daemon: *runs unchanged*, *needs replacing*, or *not needed on mainline*. | decides which daemons get Rust replacements at all; a first strings-only scan points at `rmt_storage` (`/dev/uio`), `qti`, `adpl`, `port-bridge` (`/dev/rmnet_ctrl`, `/dev/smdcntl8`, `/dev/dpl_ctrl`, `/dev/at_mdm0`), `netmgrd` (rmnet/IPA) and the fingerprint HALs (`qseecom`) |
| 1 | **Research: calls on mainline (VoLTE).** Dutch networks have switched off 3G and are phasing out 2G, so calls need VoLTE. Find out whether Qualcomm's IMS blobs (`imsqmidaemon`, `imsdatadaemon`, `ims_rtp_daemon`, `ims.apk`) can run on mainline, or whether doha's modem firmware can do IMS itself (reported for some Qualcomm phones under postmarketOS; unchecked for SM6125). | make-or-break: without calls a mainline doha isn't a phone, so this is answered before much Rust is written |
| 2 | Layer-2 doc of the first daemon on the *needs replacing* list, as the **template** for the others | the template is a daemon we'll actually replace, not one Linaro already covers |
| 3 | Its Rust implementation in `qcom-open-daemons`, plus the shared `qrtr` and `qmi` crates | proves the documenter/implementer split and the test build |
| 4 | The rest of the *needs replacing* list, in the order #87's bring-up needs them | follows the mainline port |
| (#87) | Modem boot chain: Linaro `qrtr-ns`, `pd-mapper`, `rmtfs`, `tqftpserv` | tested on the mainline kernel once it boots; no own versions |

## Cost control

- One agent per daemon and role, with a stop condition. No agent kept
  idle while waiting for review or a build.
- Opus for binary study, Sonnet for phone observation and doc
  restructuring, Haiku/Explore for searching public specs.
- Dumps and logs go to files; agents read excerpts.

## Open decisions for the owner

1. ~~Implementation language~~: decided, Rust (see above).
2. ~~Where replacement code lives~~: decided, `christiaan/qcom-open-daemons`.
3. ~~License~~: decided, Apache-2.0.
4. ~~Boot chain~~: decided, Linaro's code on mainline (see "Goal").
5. ~~Releases~~: decided, only in a future mainline release line; 4.14
   releases keep the stock blobs.
