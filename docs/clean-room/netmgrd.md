# `netmgrd`: layer-2 interface description (#121)

Clean-room layer 2 for `/vendor/bin/netmgrd`, written by the documenter
for implementers of a **mainline** replacement (see [PLAN.md](PLAN.md)).
Layer 1 (generated, symbol- and string-level) is
[`interfaces/netmgrd.md`](interfaces/netmgrd.md). It is also the template
for the other daemon docs: same headings, same labels.

**Labels.** Every claim carries one:
- *(observed)*: seen on the test phone (`<test-unit>`, LineageOS
  24.0-20261126 test build, kernel 4.14.357, modem
  `M6125_43.45.03.48R`, **no SIM inserted**), with `strace`, a uprobe on
  libc's `ioctl`, `qrtr-lookup`, `ip`, `logcat`, `/proc`.
- *(spec)*: from a public source, linked.
- *(binary, unverified)*: from studying the closed binaries. An
  implementation may only rely on these together with a test that checks
  them.
- *(inferred)*: our interpretation of observed facts. Treat it as a
  hypothesis.

**What the observation covers.** Restarts of the daemon with the modem up
and no SIM, a run with all `rmnet_data*` links deleted first (the
first-boot path for links), and a stop. One of the strace runs happened
while `/sys/bus/msm_subsys` was hidden by a leftover empty bind mount
from another test; it was repeated with the directory present and the
two runs compared (only the subsystem-name reads differ). **Not observed:** a data call
(no SIM), a modem restart (SSR), first boot (iptables chains already
existed), a connected client on the netmgr socket. The sequences for those
are marked as such and listed under [Open questions](#open-questions).

Public sources used throughout:
- **libqmi** QMI definitions, commit `1cad4859` (2026-11-14):
  <https://gitlab.freedesktop.org/mobile-broadband/libqmi/-/tree/1cad48593c8335b9b18992f97bf5320b110a112a/data>
  (`qmi-service-{wds,wda,dpm,qos,dsd,dms}.json`, enums in
  `src/libqmi-glib/qmi-enums*.h`, error codes in `qmi-errors.h`).
- **Linux mainline** at `19cc08c1` (2026-11-30):
  `drivers/net/ethernet/qualcomm/rmnet/`, `include/uapi/linux/if_link.h`
  (`IFLA_RMNET_*`), `drivers/net/ipa/` (`ipa_modem.c`, `ipa_qmi.c`,
  `data/ipa_data-v4.2.c`),
  `Documentation/networking/device_drivers/cellular/qualcomm/rmnet.rst`.
- **doha's 4.14 kernel** (GPL), `~/android/doha-kernel`:
  `include/uapi/linux/msm_rmnet.h` (rmnet_ipa ioctls),
  `drivers/net/ethernet/qualcomm/rmnet/rmnet_config.{c,h}`
  (downstream `IFLA_RMNET_*` extensions).
- **librmnetctl** (BSD-3-Clause, CodeLinaro dataservices, in the tree at
  `vendor/qcom/opensource/dataservices/rmnetctl/`): the library netmgrd
  links to create rmnet links (layer 1 lists its `rtrmnet_ctl_*`
  imports).
- **ModemManager** `src/mm-port-qmi.c`, `src/mm-bearer-qmi.c` (commit
  `2c0ecd7`): the open reference for the same QMI data-setup sequence on
  mainline.
- **SELinux policy** (public, in the tree):
  `device/qcom/sepolicy_vndr/legacy-um/{generic,qva}/vendor/common/netmgrd.te`.

## Purpose

`netmgrd` is Qualcomm's data-path manager on the application processor.
At start it tells the modem how the AP-side data pipe is set up (QMI DPM,
WDA), configures the IPA modem netdev `rmnet_ipa0`, creates one rmnet
MAP-mux netdev per modem data channel (`rmnet_data0..10` forward,
`r_rmnet_data0..8` reverse) and binds a set of QMI WDS/QOS/DFS clients
to each mux ID so it hears about data-call state on that channel. During
a data call it brings the matching `rmnet_data*` link up and down and
tells its clients (`libdsi_netctrl` in `qcrild` and `imsdatadaemon`)
through a netlink multicast event stream and a unix socket. It also
installs iptables/tc state for modem-proxied traffic (IMS/iWLAN) and
tunes some network sysctls *(observed for the start-up part; call-time
part inferred, see Open questions)*.

For mainline the daemon matters because its start-up sequence uses
downstream-only `rmnet_ipa0` private ioctls *(observed)*, while the rest
(QRTR/QMI, rtnetlink rmnet links, sysctls, iptables) exists on mainline
*(spec)*. A replacement keeps the QMI and rtnetlink parts, drops the
ioctls, and (if `qcrild`/`imsdatadaemon` blobs stay) must speak the
netmgr client protocol, which is the least documented part here.

## Lifecycle

**Start.** Init service `vendor.netmgrd`, `class main`, no `user`
line, so it starts as root *(spec: `/vendor/etc/init/netmgrd.rc`, see
layer 1)*. It is stopped when `persist.vendor.data.mode=disabled`,
`ro.vendor.use_data_netmgrd=false` or `ro.baseband=apq` *(spec: same
`.rc`)*. On doha `persist.vendor.data.mode=concurrent`,
`ro.vendor.use_data_netmgrd=true`, `ro.baseband=msm` *(observed)*.

The same `.rc` does work the replacement does not have to do itself:
`on boot` it creates `/dev/socket/netmgr` (0750 radio radio), sets
`net.core.rmem_max`/`wmem_max`, and tries to modprobe `rmnet_ctl` and
`rmnet_core` (doha has `CONFIG_RMNET=y` built in, so those are
no-ops); `on post-fs-data` it creates `/data/vendor/netmgr` and
`/data/vendor/netmgr/recovery/recovery_info`; and it maps the
`persist.vendor.data.{shs,perf,offload}_ko_load` properties to
modprobe/rmmod of the downstream `rmnet_shs`, `rmnet_perf`,
`rmnet_offload` modules *(spec: `.rc`; module absence: observed,
`CONFIG_RMNET=y`, `CONFIG_QCOM_QMI_RMNET` not set in
`/proc/config.gz`)*.

**Start-up order** *(observed, one restart under strace, timings from a
second restart without strace)*:

1. Drops privileges: `setgroups` to {3004 net_raw, 3003 inet, 2901
   vendor_qti_diag, 1000 system}, `setgid`/`setuid` 1001 (radio),
   `capset` to CAP_NET_ADMIN, CAP_NET_RAW, CAP_BLOCK_SUSPEND
   (effective = permitted).
2. Opens `/dev/diag` (Qualcomm diag logging), then `libmdmdetect`
   lists `/sys/bus/msm_subsys/devices` and reads each `subsysN/name`
   (on doha: modem, adsp, cdsp, ipa_fws, venus, a610_zap). With that
   directory hidden (an empty bind mount, by accident during one run)
   netmgrd logged one error and otherwise behaved the same: same QMI
   messages, ioctls, rtnetlink messages and events *(observed, both
   cases compared)*.
3. Reads `/sys/devices/soc0/soc_id`, parses
   `/vendor/etc/data/netmgr_config.xml` (see [Files](#files-and-partitions-it-reads-or-writes-and-when)).
4. Opens three netlink sockets: `NETLINK_ROUTE` bound to groups
   `0x113` (RTMGRP_LINK, RTMGRP_IPV4_IFADDR, RTMGRP_IPV6_IFADDR);
   `NETLINK_GENERIC` bound to group mask `0x40000000` (its event
   broadcast group, see below); `NETLINK_XFRM` bound to `0x10`
   (XFRMNLGRP_AEVENTS).
5. QRTR name lookups, then QMI DPM: query `0x0022`, Open Port `0x0020`.
6. `rmnet_ipa0` set-up through private ioctls, sysctl writes, then
   `RTM_NEWLINK` for all 20 rmnet links.
7. Registers with the netd HIDL HAL `android.system.net.netd@1.1`
   (`registerForNotifications`, then `getService` on a thread;
   logcat tag `QC-NETMGR-LIB`).
8. Per-link QMI clients and WDA data format (mux 1 first), rmnet flags,
   egress format, iptables chains; then per remaining link: add the mux
   channel on `rmnet_ipa0`, send one netmgr event, bind WDS and QOS (or
   WDS and DFS for reverse links).
9. Modem-proxy port reservation (DFS `0x0032`/`0x0033`).
10. Binds and listens on `/dev/socket/netmgr/netmgr_connect_socket`
    (backlog 20, mode 0660). It unlinks a stale socket file first.

**Readiness.** The listening netmgr socket is the visible readiness
signal: it was listening 1.64 s after `ctl.start` *(observed, polling
`/proc/net/unix`)*, while the per-link mux set-up was still running (the
last `ADD_MUX_CHANNEL` came 2.65 s after the first ioctl in the uprobe
run) *(observed)*. No property is set to signal readiness *(observed)*.

**Steady state.** ~94 threads, ~300 fds of which ~120 sockets; roughly
360 `AF_QIPCRTR` sockets were opened during start-up (QMI clients and
their name-service lookups) *(observed)*. All 20 rmnet links stay DOWN
without a data call *(observed)*.

**Shutdown.** `ctl.stop` makes init send SIGKILL to the process group;
netmgrd gets no chance to clean up and does nothing: the rmnet links,
iptables chains and sysctls stay *(observed)*. A new instance copes with
leftovers: `RTM_NEWLINK` with `NLM_F_CREATE|NLM_F_EXCL` returns
`EEXIST` for each existing link and netmgrd goes on to configure it
*(observed)*. With the links deleted beforehand it creates them with
the same messages, all acked with error 0 *(observed)*.

**Restart.** Init restarts it (not `oneshot`) *(spec: `.rc`)*. Other
daemons do not restart with it: `qcrild` kept its pid across four
netmgrd restarts *(observed)*. Behaviour of clients across a netmgrd
restart is in Open questions. The names
`NETMGR_POST_RESTART_STATE_INIT_START`/`_DONE` exist in both netmgrd and
`libdsi_netctrl` *(binary, unverified: identifier strings)*, which
suggests a restart handshake.

**Modem restart (SSR).** Not observed. netmgrd reads only the
subsystem names from `/sys/bus/msm_subsys`, not their state, at start;
SSR is then most likely noticed through QRTR (the modem's services
disappearing and coming back as `DEL_SERVER`/`NEW_SERVER`)
*(inferred)*.
Event names `NETMGR_MODEM_OOS_EV`, `NETMGR_MODEM_IS_EV` (out of service,
in service) and messages `NETMGR_OOS_COMPLETE_MSG`,
`NETMGR_IS_COMPLETE_MSG` exist *(binary, unverified: names)*.

## Interfaces it provides

### 1. Netmgr event stream (netlink multicast)

- Socket: `AF_NETLINK`, `NETLINK_GENERIC` (16), raw. netmgrd binds with
  `nl_groups = 0x40000000` and sends with `sendmsg` to `nl_pid = 0`,
  `nl_groups = 0x40000000` *(observed)*. This is a plain multicast on the
  generic-netlink protocol number, not a registered genetlink family.
  Clients join the same group mask *(inferred)*.
- Message: `nlmsghdr` with `nlmsg_type = NLMSG_NOOP` (1), flags 0,
  `nlmsg_seq` counting up from 1, `nlmsg_pid` = netmgrd's pid; payload
  = a list of netlink attributes (`nlattr`, 4-byte aligned) *(observed)*.
- Attributes *(observed: 0x1000; the rest binary, unverified, from the
  library's encoder)*. Each attribute after the first is present only if
  a matching bit is set in the event's parameter mask:

  | nla_type | Length (payload) | Present when | Meaning |
  |---|---|---|---|
  | `0x1000` | 4 (u32) | always | event ID |
  | `0x1001` | 4 (u32) | mask bit 0 | link ID *(inferred from the name pairing "event, link" in the library's client notification)* |
  | `0x1002` | 8 | bit 1 | unknown (possibly flow info) |
  | `0x1003` | 160 | bit 2 | unknown, address-sized record |
  | `0x1004` | 136 | bit 3 | unknown |
  | `0x1005` | 128 | bit 4 | unknown |
  | `0x1006` | 128 | bit 5 | unknown |
  | `0x1007` | 16 | bit 6 | unknown (ifname-sized) |
  | `0x100a` | 12 | bit 9 | unknown |
  | `0x1008` | 4 | bit 7 | unknown |
  | `0x1009` | 280 | bit 8 | unknown |

- Observed traffic: during start-up, one event per link (20 in all)
  carrying only `0x1000 = 10`, each sent right after that link's
  `ADD_MUX_CHANNEL` and before its WDS/QOS binds *(observed)*.
- Event names that exist *(binary, unverified: identifier strings in
  netmgrd; numeric values not determined)*: `NETMGR_INITED_EV`,
  `NETMGR_KIF_OPENED_EV`, `NETMGR_KIF_CONFIGURED_EV`,
  `NETMGR_KIF_RECONFIGURED_EV`, `NETMGR_KIF_CLOSED_EV`,
  `NETMGR_WDS_CONNECTED_EV`, `NETMGR_WDS_DISCONNECTED_EV`,
  `NETMGR_MODEM_IS_EV`, `NETMGR_MODEM_OOS_EV`, `NETMGR_NETD_RESTART_EV`,
  `NETMGR_NETD_LINK_RESTART_EV`, `NETMGR_QOS_{ACTIVATE,MODIFY,DELETE,SUSPEND,FLOCNTRL,REBIND}_EV`,
  `NETMGR_WLAN_OPENED_EV`, `NETMGR_WLAN_CLOSED_EV`. Per-link states:
  `NETMGR_STATE_{INITED,COMING_UP,CONFIGURING,UP,RECONFIGURING,GOING_DOWN,GOING_DOWN_TO_COME_UP,DOWN}`
  and `NETMGR_KIF_{OPENING,OPEN,CLOSING,CLOSED,RECONFIGURING}`.
- The library also contains a TIPC transport for the same events
  (`netmgr_tipc_*`; the SELinux policy allows `tipc_socket`) *(spec:
  layer 1, sepolicy)*. Not used on doha: no `AF_TIPC` socket in the
  trace *(observed)*.

### 2. Netmgr command socket

- `/dev/socket/netmgr/netmgr_connect_socket`, `AF_UNIX`, `SOCK_STREAM`,
  created by netmgrd itself (not by init), mode 0660, owner radio,
  label `vendor_netmgrd_socket`, backlog 20 *(observed)*.
- No client connected during any observation (no SIM, `qcrild` had not
  loaded `libdsi_netctrl`; `imsdatadaemon` had it loaded but no
  connection) *(observed)*.
- Client-side API in `libnetmgr.so`, linked by `imsdatadaemon` and
  `libdsi_netctrl.so` (which `qcrild` loads): `netmgr_client_register`,
  `netmgr_client_release`, `netmgr_client_send_ping_msg`,
  `netmgr_client_send_user_cmd` *(spec: layer 1 exports/imports)*.
  User commands named in `libdsi_netctrl`:
  `NETMGR_USER_CMD_QUERY_LINK_MTU_VX`, `..._QUERY_NETWORK_HANDLE`,
  `..._ENABLE_PORT_FORWARDING`, `..._DISABLE_PORT_FORWARDING`,
  `..._QUERY_PORT_FORWARDING` *(binary, unverified: names)*. The wire
  format of ping and user commands is not known.

### 3. Effects others depend on

- rmnet netdevs `rmnet_data0..10` (MAP mux IDs 1..11) and
  `r_rmnet_data0..8` (mux IDs 12..20) on top of `rmnet_ipa0`
  *(observed)*. Android's RIL reports the interface name of a data call;
  netd/ConnectivityService then configure addresses and routes on it
  *(inferred)*.
- iptables chains and fwmark `0xF0008` for modem-proxied traffic, and
  32 reserved local ports (see DFS and iptables below) *(observed)*.
- Properties set: see [Properties](#properties-read-and-set).

netmgrd serves no QMI service and registers no HIDL/AIDL service
*(observed: no QRTR server owned by the AP for these, no
`registerAsService` in layer 1)*.

## Interfaces it uses

| Interface | Used for | On mainline |
|---|---|---|
| QRTR (`AF_QIPCRTR` datagram sockets, name service at port `0xFFFFFFFE`) | QMI clients of DPM, WDA, WDS, QOS, DSD, DFS, DMS *(observed)* | same ABI, `net/qrtr/` *(spec)* |
| `rmnet_ipa0` private ioctls `0x89F2`, `0x89F8`, `0x89FD` on an `AF_INET` datagram socket | open and format the IPA modem pipe, add mux channels *(observed)* | **absent**: mainline `ipa_modem.c` netdev has only open/stop/xmit; endpoint format comes from `data/ipa_data-v4.2.c` *(spec)* |
| `SIOCSIFFLAGS`, `SIOCGIFFLAGS`, `SIOCGIFINDEX`, `SIOCETHTOOL` on `rmnet_ipa0` | bring it up; ethtool queries (4 per loop, payload not decoded) *(observed)* | present |
| rtnetlink `RTM_NEWLINK` kind `rmnet` | create links, set MAP flags, UL aggregation *(observed)* | present except the downstream UL-aggregation attribute *(spec)* |
| `NETLINK_ROUTE` multicast (link, IPv4/IPv6 address) | watch links/addresses *(observed bind; use inferred)* | present |
| `NETLINK_XFRM` (AEVENTS group) | IPsec SA/policy management for iWLAN (`netmgr_xfrm_*` in `libnlnetmgr`) *(spec: layer 1; use not observed)* | present |
| `NETLINK_GENERIC` multicast | its own event stream (provided) | present |
| sysfs/procfs writes | see [Files](#files-and-partitions-it-reads-or-writes-and-when) | `rps_cpus`, sysctls present; `rmnet_perf` module param absent |
| exec `iptables`/`ip6tables`/`tc` through `/system/bin/{iptables,ip6tables,tc}-wrapper-1.0` | chains for modem proxy, QoS marks, qdisc reset *(observed)* | present |
| HIDL `android.system.net.netd@1.1::INetd` | OEM networks (call-time use not observed) *(spec: AOSP `system/hardware/interfaces/net/netd/1.1/INetd.hal`; observed: registration only)* | Android userspace, unchanged |
| `/dev/diag` | Qualcomm diag logging *(observed open)* | **absent**; must be optional |
| `/sys/bus/msm_subsys` (via `libmdmdetect`) | modem detection: reads `subsysN/name` *(observed)*; a missing directory is tolerated *(observed)* | absent (mainline has `/sys/class/remoteproc`) |
| `ISystemSuspend` (via `libhardware_legacy` wake locks) | wake locks *(observed binder lookup in logcat)* | Android userspace, unchanged |
| property service | sets 5 properties *(observed)* | unchanged |

QMI services found on the modem (node 0) with `qrtr-lookup`
*(observed)*: WDS 1 (v1, inst 0, port 70), DMS 2 (port 80), QOS 4
(port 71), WDA 26 (port 72), DSD 42 (port 79), DPM 47 (port 76), DFS 48
(port 83). Ports change between boots; look them up by service ID.
The QRTR control packet is 5 × u32 LE {cmd, service, instance, node,
port}; netmgrd sends `NEW_LOOKUP` (10) and receives `NEW_SERVER` (4)
and `DEL_SERVER` (5); the instance word carries the service version in
its low byte *(observed; spec: Linaro `qrtr` and mainline
`include/uapi/linux/qrtr.h`)*. QMI messages are the standard QMUX SDU
over QRTR: u8 type (0 request, 2 response, 4 indication), u16
transaction, u16 message ID, u16 length, then TLVs {u8 type, u16 len,
value}; responses carry TLV `0x02` {u16 result, u16 error}
*(spec: libqmi)*.

## Messages and sequences

Hex values are little-endian unless noted. "EP" below always means the
endpoint-info pair {u32 endpoint type, u32 interface number}; on doha it
is {4 = EMBEDDED, 1} everywhere *(observed; enum: spec, libqmi
`QmiDataEndpointType`)*.

### A. QMI DPM (47): open the data port

| Step | Message | Request TLVs | Response *(observed)* |
|---|---|---|---|
| 1 | `0x0022` (not in libqmi) | none | success; TLVs `0x10`, `0x11`, `0x12`, each u8 = 1 |
| 2 | Open Port `0x0020` *(spec: libqmi)* | `0x11` Hardware Data Ports: count u8 = 1, element {u32 EP type 4, u32 iface 1, u32 RX endpoint 1, u32 TX endpoint 9} | success |

The RX/TX endpoint numbers are the IPA endpoint IDs of the AP↔modem
pipe: mainline `ipa_data-v4.2.c` has `IPA_ENDPOINT_AP_MODEM_TX` =
endpoint 1 and `IPA_ENDPOINT_AP_MODEM_RX` = endpoint 9 *(spec)*, matching
the observed values. On 4.14 netmgrd reads them from the kernel with
`RMNET_IOCTL_GET_EP_PAIR` first *(observed: that ioctl is the first one
it issues; return value not captured)*. On mainline the replacement has
to take them from configuration (the IPA v4.2 data in the kernel source)
*(inferred)*. ModemManager does not send DPM Open Port *(spec:
ModemManager, no use in `src/`)*; whether the modem needs it on mainline
is an open question.

### B. `rmnet_ipa0` set-up (4.14 only)

All on `rmnet_ipa0`, `struct ifreq` with `ifr_data` pointing to
`struct rmnet_ioctl_extended_s` for `0x89FD` *(spec: `msm_rmnet.h`;
values observed with a uprobe on libc `ioctl`, input side only)*:

1. `RMNET_IOCTL_EXTENDED` / `GET_EP_PAIR` (0x10), once.
2. Repeated 120 times in ~0.1 s *(observed)*:
   `EXTENDED`/`GET_EPID` (0x03); `RMNET_IOCTL_SET_LLP_IP` (0x89F2);
   `EXTENDED`/`SET_MRU` (0x01) with data 8192; `RMNET_IOCTL_OPEN`
   (0x89F8); `SIOCSIFFLAGS` IFF_UP; 4 × `SIOCETHTOOL`; sysctl writes
   (`rps_cpus` of `rmnet_ipa0` = 2, `netdev_max_backlog` = 10000,
   `tcp_cubic` hystart 0, hystart_detect 0, initial_ssthresh 1400,
   `disable_ipv6` of `rmnet_ipa0` = 1). Why 120 is not known; all are
   idempotent.
3. After WDA Set Data Format (section C): `GET_SUPPORTED_FEATURES` (0x00),
   then `SET_EGRESS_DATA_FORMAT` (0x06) with 0x1A = MAP | MUXING |
   CHECKSUM.
4. Per forward link N = 0..10: `GET_SUPPORTED_FEATURES`, then
   `ADD_MUX_CHANNEL` (0x05) with mux ID N+1 and name `rmnet_dataN`.
   Reverse links get no `ADD_MUX_CHANNEL` *(observed)*.

No `SET_INGRESS_DATA_FORMAT` was seen on a restart *(observed)*; whether
first boot sends it is unknown.

**Mainline:** none of this exists or is needed. The IPA driver
configures QMAP, checksum offload, aggregation and the 8192-byte RX
buffer per endpoint from `ipa_data-v4.2.c` *(spec)*; the replacement only
brings `rmnet_ipa0` up (`SIOCSIFFLAGS` or rtnetlink) and creates rmnet
links on it.

### C. QMI WDA (26): data format

| Message | Request TLVs *(observed)* | Response *(observed)* |
|---|---|---|
| Set Data Format `0x0020` *(spec)* | `0x11` link layer = 2 (RAW_IP); `0x12` UL aggregation = 8 (QMAPv4); `0x13` DL aggregation = 8 (QMAPv4); `0x15` DL max datagrams = 10; `0x16` DL max size = 8192; `0x17` EP; `0x19` u32 = 0 and `0x1a` u8 = 1 (both not in libqmi's request list); `0x1b` UL max datagrams = 0; `0x1c` UL max size = 0 | success; `0x10` QoS format 0; `0x11` 2; `0x12` 8; `0x13` 8; `0x14` NDP sig 0; `0x15` 10; `0x16` 63 (sic); `0x17` UL max datagrams 1; `0x18` UL max size 31744; `0x1a` DL min padding 0; `0x1b` flow control 1 |
| Get Data Format `0x0021` *(spec)* | `0x10` EP | same TLVs as above |
| Set Capability `0x0030` *(spec: libqmi has TLVs `0x01` EP and `0x15`)* | `0x01` EP; `0x10` u32 = 0 | error 71 (`InvalidQmiCommand`) *(spec: `qmi-errors.h`)*; netmgrd carries on |

Values match the `msmsteppe` section of `netmgr_config.xml`
(`dataformat_agg_dl_pkt` 10, `_size` 8192, `_protocol` 8)
*(observed)*. The modem answers UL max datagrams 1, i.e. no uplink
aggregation, and netmgrd then sets the rmnet UL aggregation to count 0
(section D) *(observed; causal link inferred)*.

**Mainline:** keep. Mainline rmnet supports MAP checksum offload v4 and
v5 *(spec: `if_link.h`)*; MAPv4 (8) with `RMNET_FLAGS_*_MAP_CKSUMV4`
is what doha's modem accepts today. ModemManager sends the same message
(`mm-port-qmi.c`) *(spec)*.

### D. rmnet links (rtnetlink)

All on a `NETLINK_ROUTE` socket, `RTM_NEWLINK`, `struct ifinfomsg` all
zero *(observed; attribute IDs: spec, `if_link.h`)*:

1. Create, per link, flags `NLM_F_REQUEST|NLM_F_ACK|NLM_F_CREATE|NLM_F_EXCL`:
   `IFLA_NUM_TX_QUEUES` = 31, `IFLA_LINK` = ifindex of `rmnet_ipa0`,
   `IFLA_IFNAME`, `IFLA_LINKINFO` { `IFLA_INFO_KIND` = "rmnet",
   `IFLA_INFO_DATA` { `IFLA_RMNET_MUX_ID` (u16) } }. Order: `rmnet_data0..10`
   (mux 1..11), then `r_rmnet_data0..8` (mux 12..20). `EEXIST` is
   tolerated.
2. After WDA Set Data Format, change, per link (no CREATE flag): same
   `IFLA_LINK`/`IFLA_IFNAME`/kind/mux ID plus `IFLA_RMNET_FLAGS`
   {flags 0x0D, mask 0x0D} = INGRESS_DEAGGREGATION |
   INGRESS_MAP_CKSUMV4 | EGRESS_MAP_CKSUMV4.
3. After WDA Get Data Format, on `rmnet_data0` only: attribute 4 in
   `IFLA_INFO_DATA` = downstream `IFLA_RMNET_UL_AGG_PARAMS`
   {u16 agg_size 0, u8 agg_count 0, u8 agg_features 0, u32 agg_time
   3000000 ns} *(spec for the layout: doha kernel `rmnet_config.h`
   `struct rmnet_egress_agg_params`)*. It applies to the whole port.

The downstream DFC attribute `IFLA_RMNET_DFC_QOS` (3) was not sent
*(observed)*; doha's kernel lacks the code behind it anyway
(`CONFIG_QCOM_QMI_RMNET` not set) *(observed)*.

**Mainline:** steps 1-2 are identical (`IFLA_RMNET_MUX_ID`,
`IFLA_RMNET_FLAGS`, same bit values for bits 0-3) *(spec)*. Bits 4 and up
differ between 4.14 (bit 4 = COALESCE) and mainline (bit 4 =
INGRESS_MAP_CKSUMV5); don't copy 4.14 constants beyond bit 3. Step 3
has no mainline attribute; mainline does TX aggregation through ethtool
coalesce parameters on the rmnet device (`tx-aggr-max-bytes/frames/
time-usecs`, `rmnet_vnd.c`) *(spec)*, and with count 0 it is simply
skipped. `librmnetctl`'s `rtrmnet_ctl_newvnd` builds the step-1 message
*(spec: librmnetctl source)*.

### E. Per-link QMI clients

For each link, netmgrd opens new QMI clients and binds them to the
link's mux ID *(observed)*:

**Forward link (mux 1..11), twice: once for IPv4, once for IPv6** (4
clients per link):

| # | Service / message | Request TLVs |
|---|---|---|
| 1 | WDS Bind Mux Data Port `0x00A2` *(spec)* | `0x10` EP, `0x11` mux ID |
| 2 | WDS Set IP Family `0x004D` *(spec)* | `0x01` = 4, then 6 for the second client |
| 3 | WDS Indication Register `0x0003` *(spec)* | `0x12` Report Extended IP Config Change = 1 (the very first client also sends `0x1f` u8 = 1, not in libqmi) |
| 4 | WDS Bind Subscription `0x00AF` *(spec)* | `0x01` = 0xFF (ANY) |
| 5 | WDS Set Event Report `0x0001` *(spec)* | `0x1e` Extended Data Bearer Technology = 1 |
| 6 | QOS Bind Mux Data Port `0x002B` *(spec)* | `0x10` EP, `0x11` mux ID |
| 7 | QOS `0x002A` (not in libqmi) | `0x01` u8 = 4 / 6 (IP family, inferred) |
| 8 | QOS `0x002F` (not in libqmi) | `0x10` u8 = 1 (an indication register, inferred) |
| 9 | QOS Bind Subscription `0x002D` *(spec)* | `0x01` = 0xFF |

**Reverse link (mux 12..20), IPv4 and IPv6** (iWLAN: the modem's IMS
traffic carried over the AP's Wi-Fi) *(inferred from names and config
key `iwlan_enable`)*:

| # | Service / message | Request TLVs |
|---|---|---|
| 1 | WDS Bind Mux Data Port `0x00A2` | `0x10` EP, `0x11` mux ID, `0x12` u8 = 1 (not in libqmi; inferred "reverse") |
| 2-5 | as forward link | |
| 6 | WDS `0x008D` (not in libqmi) | `0x01` u8 = 1 |
| 7 | DFS `0x0021` (not public) | `0x11` u8 IP family (4/6), `0x12` EP, `0x13` u8 mux ID |
| 8 | DFS `0x0003` (not public) | `0x12` u8 = 1 |

All responses were success *(observed)*. Mux 1 was bound three times
(one extra WDS client before the per-link pair) *(observed)*.

These clients exist so netmgrd receives, per mux ID, WDS Packet Service
Status (`0x0022`) and Extended IP Config (`0x008C`) indications when a
call on that channel connects, disconnects or changes address *(spec for
the indications; that netmgrd acts on them: inferred, not observed)*.

**Mainline:** keep the WDS part for forward links; it is the same bind
ModemManager does before Start Network (`mm-bearer-qmi.c`) *(spec)*.
QOS and the reverse-link set are only needed for QoS flows and iWLAN.

### F. Other global QMI messages at start

| Service / message | Request | Response *(observed)* |
|---|---|---|
| DSD `0x0027` (not in libqmi) | `0x01` u32 = 1 | success |
| DSD `0x0038` (not in libqmi) | `0x18` u8 = 1 | success |
| DFS `0x0036` (not public) | none | success; `0x10` u8 = 1, `0x11` u32 = 1 |
| DFS `0x0003` | `0x13` u8 = 1, `0x14` u32 = 1 | success |
| DMS `0x0069` (not in libqmi) | `0x13` u32 = 2 | error 17 (`MissingArgument`) |

### G. Modem-proxy port reservation (DFS)

After the global DFS `0x0003`, the modem sends indication DFS `0x0032`
*(observed)*:
- TLV `0x01`: u8 count = 32, then 32 records of 7 bytes: u8 IP family
  (4/6), u8 protocol (6 TCP / 17 UDP), 5 bytes zero. 8 records each of
  v4/TCP, v4/UDP, v6/TCP, v6/UDP, interleaved.
- TLV `0x10`: u16 = 100. TLV `0x11`: 8 bytes (an identifier, inferred).

netmgrd then opens 32 sockets (16 `SOCK_STREAM`, 16 `SOCK_DGRAM`,
`AF_INET`/`AF_INET6`, the v6 ones with `IPV6_V6ONLY`), sets
`IP_TRANSPARENT` = 1 and `SO_MARK` = 0xF0008 on each, binds each to a
port inside `ip_local_port_range` (37000-50000, which it sets itself),
keeps them open, and answers with DFS `0x0033` *(observed)*:
- TLV `0x01`: u8 count = 32, then 32 records of 16 bytes: u32 0, u32
  index (1..32), u8 1, u8 IP family, u8 protocol, 3 bytes zero, u16
  port (LE). TLV `0x10`: u16 = 100.

Purpose *(inferred)*: the modem gets AP port numbers it may use for its
own sockets on the shared IP address, and the AP holds those ports so
nothing else binds them. The mark 0xF0008 is the same one the iptables
rules use to forward traffic to the modem (section H).

**Mainline:** optional; only needed for modem-terminated traffic (IMS
over iWLAN, modem SUPL). Data calls work without it *(inferred)*.

### H. iptables and tc

Run through `/system/bin/iptables-wrapper-1.0`,
`ip6tables-wrapper-1.0`, `tc-wrapper-1.0` (AOSP netutils wrappers),
`-w` on every iptables call *(observed)*. On a restart *(observed)*:
- `tc qdisc del dev <link> root` for every rmnet link.
- raw table: chain `nm_mdmprxy_raw_pre`, NOTRACK for non-ICMP traffic
  arriving on `r_rmnet_data+`.
- mangle table: chains `nm_mdmprxy_*` that mark TCP/UDP 5060 (SIP) and
  UDP 7275 with 0xF0008, restore/save connmark, send transparent-socket
  matches (`-m socket --transparent --restore-skmark`) for TCP and UDP
  to a skmark chain, forward marked packets to a forwarder chain, drop
  marked non-ICMP packets that fall through, clear the mark on output;
  a `PREROUTING` rule `-m socket --nowildcard --restore-skmark -j
  ACCEPT` is deleted and re-added. Chains `qcom_qos_reset_POSTROUTING`
  (mark 0 on output to `rmnet_data+`) and `qcom_qos_filter_POSTROUTING`.
- filter table: chain `nm_qti_filter_ssdp_dropper` flushed and deleted,
  and its jump from `OUTPUT` removed (config key `dropssdp` off for
  this target, inferred).

The jumps into `nm_mdmprxy_pkt_marker` and the forwarder's rules were
not created on a restart (they persisted from boot); first-boot rules
are an open question. The config also enables `rtnetlink_tc_enabled`
and a UL base rate (`tc_ul_baserate` 155000000) *(observed in config;
call-time use not observed)*.

### I. Data call bring-up and teardown (not observed)

What is known:
- Start Network (WDS `0x0020`) is sent by the RIL side through
  `libdsi_netctrl`, which has its own WDS and QOS clients
  *(spec: layer 1 of `libdsi_netctrl`, QMI service objects WDS/QOS;
  that it, not netmgrd, issues Start Network is inferred: netmgrd's
  trace has no Start Network and it binds clients for indications only)*.
- netmgrd's per-mux WDS clients then see Packet Service Status
  connected and Extended IP Config *(inferred)*; event names
  `NETMGR_WDS_CONNECTED_EV`, `NETMGR_KIF_OPENED_EV`,
  `NETMGR_KIF_CONFIGURED_EV` suggest: WDS connected → bring
  `rmnet_dataN` up (open) → configured → event to clients, which then
  report the call up to Android *(binary, unverified: names; order
  inferred)*.
- On teardown it removes addresses (`ifc_del_address` import) *(spec:
  layer 1)*.

For a mainline replacement that also replaces the RIL's data side, the
public ModemManager sequence is the reference *(spec: `mm-bearer-qmi.c`,
`mm-port-qmi.c`)*: WDA Set Data Format (once) → create rmnet link for a
mux ID → WDS Bind Mux Data Port → WDS Set IP Family → WDS Start Network
(APN, IP family, auth; returns a packet data handle) → WDS Get Current
Settings (`0x002D`: address, gateway, DNS, MTU) → configure the rmnet
link; Stop Network (`0x0021`, packet data handle) on teardown;
Packet Service Status indication (`0x0022`) for network-side
disconnects.

### J. netd HAL

netmgrd registers for `android.system.net.netd@1.1::INetd`
notifications and fetches the service on a separate thread
*(observed: logcat, binder traffic)*. Which INetd methods it calls
(the HAL offers OEM-network creation, routes and forwarding) is not
observed *(spec: `INetd.hal`)*.

## Files and partitions it reads or writes, and when

| Path | Access | When |
|---|---|---|
| `/vendor/etc/data/netmgr_config.xml` | read | start *(observed)* |
| `/sys/devices/soc0/soc_id` | read | start, several times *(observed)* |
| `/vendor/etc/qmi_fw.conf` | read, ENOENT | start *(observed)* |
| `/sys/bus/msm_subsys/devices`, `.../subsysN/name` | list, read | start *(observed)* |
| `/dev/diag` | open rw | start *(observed)* |
| `/sys/class/net/rmnet_ipa0/queues/rx-0/rps_cpus` | write `2` | start, in the 120× loop *(observed)* |
| `/sys/class/net/{rmnet_data*,r_rmnet_data*}/queues/rx-0/rps_cpus` | write `c` | per link *(observed)* |
| `/proc/sys/net/core/netdev_max_backlog` | write `10000` | start *(observed)* |
| `/sys/module/tcp_cubic/parameters/{hystart,hystart_detect,initial_ssthresh}` | write `0`, `0`, `1400` | start *(observed)* |
| `/proc/sys/net/ipv6/conf/rmnet_ipa0/disable_ipv6` | write `1` | start *(observed)* |
| `/proc/sys/net/ipv6/conf/rmnet_data*/{disable_ipv6,accept_ra,optimistic_dad}` | `1`, `2`, `1` | per forward link *(observed)* |
| `/proc/sys/net/ipv6/conf/rmnet_data*/router_solicitation_delay` | `1` | per forward link (9 of 11 seen) *(observed)* |
| `/proc/sys/net/ipv6/neigh/rmnet_data*/retrans_time_ms` | `10` | per forward link *(observed)* |
| `/proc/sys/net/ipv4/conf/r_rmnet_data*/{accept_local,nf_ipv4_defrag_skip}` | `1`, `1` | per reverse link *(observed)* |
| `/proc/sys/net/ipv6/conf/r_rmnet_data*/{autoconf,dad_transmits}` | `0`, `0` | per reverse link *(observed)* |
| `/proc/sys/net/core/xfrm_aevent_etime`, `xfrm_aevent_rseqth` | `0`, `4294967295` | start *(observed)* |
| `/proc/sys/net/ipv4/ip_local_port_range` | `37000 50000` | start *(observed)* |
| `/proc/sys/net/ipv4/tcp_mtu_probing` | `2` | start *(observed)* |
| `/proc/sys/net/ipv4/{ip_local_reserved_ports,reserved_port_bind,ipfrag_*}`, `netdev_budget`, `/sys/module/rmnet_perf/parameters/rmnet_perf_opt_mode` | named in the binary | not written on doha *(observed)*; layer 1 |
| `/dev/socket/netmgr/netmgr_connect_socket` | unlink, bind, chmod 0660 | start *(observed)* |
| `/data/vendor/netmgr/log.txt`, `/data/vendor/netmgr/recovery/recovery_info` | named; not opened | *(observed: no access; `recovery_info` is empty, created by init)* |

`/proc/sys/net/core/rmem_max` and `wmem_max` are set by init, not by
netmgrd *(spec: `.rc`)*. No partitions are touched.

**`netmgr_config.xml`** *(observed: content read on the phone; meaning
of keys inferred from names and from matching observed behaviour)*: a
list of per-target sections (`msm`, `mdm`, `msm8998`, `SDM845`,
`msmsteppe`, `msmnile`, `lito`, ...). doha uses **`msmsteppe`**: its
values are the ones observed (DL aggregation 10 packets / 8192 bytes,
protocol 8, 11 forward and 9 reverse data ports, `pnd_rps_mask` 2,
`vnd_rps_mask` 12 = `c`, backlog 10000, `initial_ssthresh` 1400,
`tcp_mtu_probing` 2). How the section is picked (presumably from
`soc_id`; doha's SM6125 is not in the section list) is not known. Keys
in that section and what they control:
- `qmi_dpm_enabled` 1 (DPM Open Port), `dpm_retry_timeout` 10000 (ms,
  presumably), `wda_data_format_enabled` 1 (WDA Set Data Format),
  `use_qmuxd` 0 (QRTR, not the legacy qmuxd).
- `rmnet_data_enabled` 1, `rtm_rmnet_data_enabled` 1 (create links over
  rtnetlink), `phys_net_dev` `rmnet_ipa0`, `data_ports_len` 11,
  `rev_data_ports_len` 9, control/data port name lists.
- `dataformat_*`: the WDA values above; `dataformat_dl_gro_enabled`,
  `_ul_gso_enabled` 1.
- `netdev_max_backlog`, `disable_tcp_hystart_detect`, `disable_hystart`,
  `initial_ssthresh`, `tcp_mtu_probing`, `pnd_rps_mask` (physical
  netdev), `vnd_rps_mask` (virtual netdevs): the sysctl writes above.
- `tc_ul_baserate`, `dynamic_tc_ul_baserate`, `tc_ul_burst`,
  `rtnetlink_tc_enabled`: uplink shaping (call time, not observed).
- `qos_via_idl`, `skip_buffered_qos_modify`: QoS flow handling.
- `iwlan_enable` 1: reverse links.
- `single_qmux_ch_*`, `num_modems`, `modems_enabled`: legacy transport
  selection.
A replacement needs only the values for doha, not this file.

## Properties read and set

Set *(observed: property_service traffic)*, all to `0` at start:
`persist.vendor.data.shsusr_load`, `persist.vendor.data.shs_ko_load`,
`persist.vendor.data.perf_ko_load`, `persist.vendor.data.offload_ko_load`,
`persist.vendor.data.qmipriod_load`. The `.rc` turns the `*_ko_load`
ones into modprobe/rmmod of downstream modules *(spec: `.rc`)*. On
mainline these modules don't exist; a replacement need not set them.

Read: names in the binary are `persist.vendor.data.iwlan.enable`,
`ro.build.version.release`, `vendor.net.qmi.rev_ip_info`,
`vold.decrypt` plus the five above *(spec: layer 1)*; reads are not
visible in strace (mapped property area).

## Permissions it needs

- Starts as root, then drops to uid/gid 1001 (radio), groups 3004
  (net_raw), 3003 (inet), 2901 (vendor_qti_diag), 1000 (system), keeps
  CAP_NET_ADMIN, CAP_NET_RAW, CAP_BLOCK_SUSPEND *(observed)*. A
  replacement on mainline needs CAP_NET_ADMIN (rtnetlink, sysctls,
  iptables), CAP_NET_RAW (`IP_TRANSPARENT`, `SO_MARK`) and wake locks;
  `vendor_qti_diag` only for `/dev/diag`.
- SELinux domain `vendor_netmgrd`, exec label `vendor_netmgrd_exec`,
  socket label `vendor_netmgrd_socket` *(observed)*. The policy *(spec:
  `netmgrd.te`, paths above)* allows, among others: `qipcrtr_socket`;
  netlink route/generic/xfrm sockets with nlmsg read/write;
  `udp_socket` ioctls `priv_sock_ioctls` and `rmnet_sock_ioctls`
  (the 0x89Fx ioctls); `sysfs_net` and `vendor_sysfs_rmnet` rw;
  `proc_net` rw; exec of the netutils wrappers; binder calls to `netd`
  and `system_net_netd_hwservice` lookup; `tipc_socket`; setting
  `vendor_data_shsusr_prop`, `vendor_data_qmipriod_prop`,
  `vendor_data_ko_prop`; capabilities net_admin, net_raw, setgid,
  setuid, setpcap, kill. No denials were logged during the runs
  (enforcing) *(observed)*.

## Open questions

1. **Netmgr client protocol (blocks keeping `qcrild`/`imsdatadaemon`).**
   Numeric event IDs (only "10" seen, sent once per link at start-up
   with no other attribute), the meaning of attributes
   `0x1001`-`0x100a`, and the wire format of ping and user commands on
   `netmgr_connect_socket`. How to answer: with a **SIM that has a data plan** in
   (mobile data allowed, see CLAUDE.md), start a data call and capture
   netmgrd's `sendmsg` on the generic-netlink socket plus the unix
   socket traffic of `qcrild`/`imsdatadaemon` with `strace -s 512 -x`;
   then decode against the attribute table above (known values such as
   the interface name and IP address will identify fields). A short
   binary study of `libnetmgr`'s decoder could fill the rest
   *(binary, unverified)*.
2. **Call-time sequence.** Which QMI messages netmgrd itself sends when
   a call comes up or down (Get Current Settings? QOS flows?), when it
   sets `rmnet_dataN` up, which sysctls/tc it applies per call, which
   INetd methods it calls, and the event order to clients. Needs the
   same SIM capture.
3. **Is DPM Open Port needed on mainline?** ModemManager doesn't send
   it. Test on mainline (or on 4.14 with a replacement skipping it):
   does WDS Bind Mux Data Port / data flow work without it?
4. **Unnamed QMI messages**: DPM `0x0022`; DSD `0x0027`, `0x0038`;
   QOS `0x002A`, `0x002F`; DMS `0x0069`; WDS `0x008D`, WDS `0x00A2`
   TLV `0x12`, Indication Register TLV `0x1f`; WDA Set Data Format
   request TLVs `0x19`/`0x1a`, Set Capability TLV `0x10`; all of DFS
   (service 48: `0x0003`, `0x0021`, `0x0032`, `0x0033`, `0x0036`). No
   public definitions found (libqmi, ModemManager, kernel). Field
   layouts above are observed bytes; names are guesses.
5. **WDA response TLV `0x16` = 63** although 8192 was requested. Unit
   or meaning differs from libqmi's "DL max size"? Check against a data
   call's actual aggregate sizes.
6. **First boot.** Which iptables rules (jumps into `nm_mdmprxy_*`,
   forwarder rules) and rmnet_ipa ioctls (`SET_INGRESS_DATA_FORMAT`?)
   only happen on the very first start. Needs a trace from boot (e.g. a
   test build whose `.rc` wraps netmgrd in strace).
7. **Why the 120× `rmnet_ipa0` loop?** Irrelevant on mainline, noted for
   completeness.
8. **SSR and netmgrd restart behaviour**: what netmgrd does when the
   modem's QMI services disappear and return, and how `libdsi_netctrl`
   reacts to a netmgrd restart (`NETMGR_POST_RESTART_STATE_*`). Needs a
   modem restart test (risk: low on a test phone, but flag it to the
   owner first).
9. **Which config section is chosen and how**: `msmsteppe` by value
   match; the selection rule (soc_id → name) is unknown. Only matters if
   a replacement wants to read the stock XML.
10. **Without `/dev/diag`** (mainline): does `libdsi_netctrl`/`qcrild`
    still start? Out of netmgrd's scope, but the replacement should not
    depend on it.
