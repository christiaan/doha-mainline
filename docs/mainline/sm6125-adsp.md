# SM6125 ADSP on mainline: what exists, what fits, what to write

**Status 2026-12-01:** the nodes below are in our mainline series
(patch 0010, with the binding and driver entries in 0004/0005; see
`BOOT2.md`). Differences from this draft: the ADSP takes the CX domain
with `power-domain-names = "cx"`, the board's `firmware-name` is
`qcom/sm6125/motorola/doha/adsp.mdt` (the phone's split files), and
the in-kernel pd-mapper now knows SM6125 (patch 0015). Not booted yet.

Ticket #87. Question 7 of `docs/clean-room/sensors.md`: can mainline's
`qcom,sm6115-adsp-pas` boot doha's ADSP, and is the fastrpc node secure
or non-secure? Sources are public mainline, lore/web, and our own GPL
kernel `~/android/doha-kernel` (cited as `trinket.dtsi:<line>`). Nothing
here was built or booted. Labels: **sourced** (cited), **guess** (marked).

## 1. What mainline has for SM6125

Checked against torvalds/linux master (fetched 2026-12-01).

| Piece | State on SM6125 |
|---|---|
| Remoteproc PAS (adsp, cdsp, modem) | None. `drivers/remoteproc/qcom_q6v5_pas.c` has no `sm6125` string at all; `sm6125.dtsi` has no `remoteproc` node except the RPM one (line 185). |
| smp2p | None. `sm6125.dtsi` has no `smp2p-*` node. |
| glink | Only the RPM glink edge (`rpm: remoteproc`, `glink-edge`, mbox `apcs_glb 0`). No ADSP/modem/CDSP edge. |
| apr/gpr, fastrpc, IPA | None. The `adsp_pil_mem`, `cdsp_mem`, `adsp_mem`, `ipa_fw_mem`, `ipa_gsi_mem` reserved regions exist (`sm6125.dtsi` ~lines 309-359) but nothing uses them. |
| APCS mailbox, smem, rpmpd | Present: `apcs_glb` (`qcom,sm6125-apcs-hmss-global`, line 1560), `smem`, `rpmpd` (`qcom,sm6125-rpmpd`). So the mailbox bits for the ADSP edge exist. |

rpmpd detail: `drivers/pmdomain/qcom/rpmpd.c` `sm6125_rpmpds` has only
VDDCX and VDDMX (+AO, VFL). There are no LPI CX/MX domains, unlike
`sm6115_rpmpds`.

Out-of-tree: GitLab `sm6125-mainline/linux` (project 33606271) has
branches `develop`, `master`, `semfault/develop`. `develop`'s last commit
is 2022-12-13 (Linux 6.1 base, UFS enablement; Lux Aliaga). Its
`sm6125.dtsi` has no adsp/smp2p/remoteproc/fastrpc node, only the same
reserved-memory regions. postmarketOS ships `linux-postmarketos-qcom-sm6125`
at 6.1-r3, a mainline fork. I found no GitHub org or branch that boots
the SM6125 ADSP, and no pending lore series for it (lore search was
blocked, 403; web search showed nothing). The wiki pages for willow/ginkgo
and laurel could not be fetched (bot protection), so their sensor status
is unchecked. Treat "nobody has done it" as likely but not proven.

Closest precedent: Luca Weiss's SM6350 series (ADSP/CDSP/MPSS plus
fastrpc children, applied 2021-2022) and his 2024 fix adding
`qcom,non-secure-domain` to sm6350 (applied July 2024). SM6115 (agatti)
already has an ADSP node with fastrpc.

## 2. Does `qcom,sm6115-adsp-pas` fit?

Driver side: yes. The sm6115 entry uses `adsp_resource_init`:
firmware `adsp.mdt`, pas_id 1, crash_reason_smem 423, ssr "lpass",
sysmon "adsp", ssctl 0x14, no proxy PDs. Downstream trinket matches:

| Item | Downstream trinket (sourced) | Mainline sm6115 |
|---|---|---|
| pas id | 1 (`trinket.dtsi:1286`) | 1 |
| smem crash id | 423 (`:1288`) | 423 |
| ssctl instance | 0x14 (`:1290`) | 0x14 |
| firmware name | "adsp" (`:1289`) | `adsp.mdt` |
| IRQ order | wdog, err-fatal, proxy-unvote(smp2p 2), err-ready(1), stop-ack(3) | wdog, fatal, ready, handover, stop-ack; smp2p bits 0,1,2,3 |
| smp2p smem ids | 443, 429 (`:1827`) | 443, 429 |
| remote pid | 2 | 2 |
| ADSP region | 0x55300000, 0x1e00000 (`:475`) | 0x53800000 (differs) |

The smp2p mapping: downstream lists bit 0 fatal, 2 proxy-unvote (=
handover), 1 ready, 3 stop-ack, which is mainline's order once the
names are sorted out. Same driver data, so the compatible's behaviour is
right.

Binding side: no, not as is. `qcom,sm6115-pas.yaml` makes the sm6115 ADSP
require two power domains, `lcx` and `lmx`, and the sm6115 constraint
applies to anything listing that compatible, so a fallback
`"qcom,sm6125-adsp-pas", "qcom,sm6115-adsp-pas"` would be forced to give
them. SM6125's rpmpd has no LPI domains, and downstream trinket's ADSP
uses only a proxy vote on `VDD_CX_LEVEL` (`:1275`, level TURBO) plus the
`CXO_SMD_PIL_LPASS_CLK` xo clock. Verdict: the driver needs a new
compatible entry `qcom,sm6125-adsp-pas` mapped to `adsp_resource_init`
(one line), and the binding needs a new schema branch with
`power-domains = <&rpmpd RPMPD_VDDCX>` (cx) or, if the proxy vote is
unneeded, none. Whether the CX proxy vote is needed is untested: the
driver only attaches PDs listed in `proxy_pd_names`, which is unset for
`adsp_resource_init`, so the vote might be moot on mainline.

For local bring-up no driver change is strictly needed if we skip schema
validation: use `compatible = "qcom,sm6115-adsp-pas"` with no
power-domains (works if the driver doesn't require them; guess). For
upstreaming, add the compatible.

Other differences to SM6115, all downstream-sourced: register base
0xab00000 (`:1268`) vs 0xa400000; glink irq SPI 391 (`:1609`), smp2p irq
SPI 393 (`:1826`) vs 277/279; wdog SPI 396 (`:1294`, goes through
`wakegic` downstream) vs 282; mailbox bits 8 (glink) and 10 (smp2p)
match sm6115.

## 3. Draft DT nodes for doha

Goes into `sm6125.dtsi` (SoC part) with `status = "okay"` and the
firmware in the doha board file. Reserved memory `adsp_pil_mem` and
`adsp_mem` already exist in mainline `sm6125.dtsi`, so none are drafted.

```dts
	smp2p-adsp {
		compatible = "qcom,smp2p";
		qcom,smem = <443>, <429>;                       /* trinket.dtsi:1827 */
		interrupts = <GIC_SPI 393 IRQ_TYPE_EDGE_RISING>; /* :1826 */
		mboxes = <&apcs_glb 10>;                         /* :1827 area */
		qcom,local-pid = <0>;
		qcom,remote-pid = <2>;

		adsp_smp2p_out: master-kernel {
			qcom,entry-name = "master-kernel";
			#qcom,smem-state-cells = <1>;
		};

		adsp_smp2p_in: slave-kernel {
			qcom,entry-name = "slave-kernel";
			interrupt-controller;
			#interrupt-cells = <2>;
		};
	};

	/* in soc@0 */
	remoteproc_adsp: remoteproc@ab00000 {
		compatible = "qcom,sm6125-adsp-pas";   /* new; see section 2 */
		reg = <0x0 0x0ab00000 0x0 0x4040>;     /* base: trinket.dtsi:1268; size: GUESS from sm6115 */

		interrupts-extended = <&intc GIC_SPI 396 IRQ_TYPE_EDGE_RISING>, /* wdog: :1294 */
				      <&adsp_smp2p_in 0 IRQ_TYPE_EDGE_RISING>,  /* fatal */
				      <&adsp_smp2p_in 1 IRQ_TYPE_EDGE_RISING>,  /* ready */
				      <&adsp_smp2p_in 2 IRQ_TYPE_EDGE_RISING>,  /* handover */
				      <&adsp_smp2p_in 3 IRQ_TYPE_EDGE_RISING>;  /* stop-ack */
		interrupt-names = "wdog", "fatal", "ready",
				  "handover", "stop-ack";

		clocks = <&rpmcc RPM_SMD_XO_CLK_SRC>;  /* downstream CXO_SMD_PIL_LPASS_CLK: GUESS equal */
		clock-names = "xo";

		power-domains = <&rpmpd RPMPD_VDDCX>;  /* downstream proxy vote; may be moot */
		power-domain-names = "cx";

		memory-region = <&adsp_pil_mem>;       /* 0x55300000, 0x1e00000: sm6125.dtsi, trinket.dtsi:475 */

		qcom,smem-states = <&adsp_smp2p_out 0>;
		qcom,smem-state-names = "stop";

		status = "disabled";

		glink-edge {
			interrupts = <GIC_SPI 391 IRQ_TYPE_EDGE_RISING>; /* trinket.dtsi:1613 */
			label = "lpass";                                  /* qcom,glink-label, :1615 */
			qcom,remote-pid = <2>;
			mboxes = <&apcs_glb 8>;                           /* :1612 */

			fastrpc {
				compatible = "qcom,fastrpc";
				qcom,glink-channels = "fastrpcglink-apps-dsp"; /* :1626 */
				label = "adsp";
				qcom,non-secure-domain;                       /* see below */
				#address-cells = <1>;
				#size-cells = <0>;

				/* downstream cb10 (:1542): SIDs 0x43 and 0x44, shared-sid/cb.
				   The reg index and the split into nodes are GUESSES;
				   mainline wants one SID per compute-cb. */
				compute-cb@3 {
					compatible = "qcom,fastrpc-compute-cb";
					reg = <3>;
					iommus = <&apps_smmu 0x0043 0x0>;
				};
				compute-cb@4 {
					compatible = "qcom,fastrpc-compute-cb";
					reg = <4>;
					iommus = <&apps_smmu 0x0044 0x0>;
				};
			};
		};
	};
```

Doha board file: `&remoteproc_adsp { firmware-name = "qcom/sm6125/motorola/doha/adsp.mbn"; status = "okay"; };`
(path is a guess; mainline convention is a per-device dir under
linux-firmware or `/lib/firmware`, and the PAS driver loads the `.mbn`
or the split `.mdt` + `.bNN` set). On the phone the files are the
`adsp.mdt` and `adsp.b00`... set under `/vendor/firmware_mnt/image`
(names only: `adsp.mdt` plus its `adsp.bNN` segments; I did not read
them). Mainline's `qcom_mdt_load` takes the `.mdt` name directly, so
copying that set unchanged works.

Secure vs non-secure: the downstream adsprpc reads `qcom,secure-domains`
from `qcom,msm_fastrpc` (`adsprpc.c` `fastrpc_probe`, ~line 4500) and
marks a channel secure only if its bit is set. `trinket*.dtsi` never sets
that property, so the ADSP channel is non-secure downstream. Mainline's
equivalent is `qcom,non-secure-domain` on the fastrpc node, which is also
what sm6115/sm6350/sdm845 do. Use non-secure for the sensors PD
(`hexagonrpcd -s -f /dev/fastrpc-adsp`; the `-secure` node is created
as well on current mainline, so either works if signed PDs aren't
needed). Caveat: the mainline docs on this property conflict, see the
lore thread below.

On the 4.14 phone, `adsprpcd` for the sensors PD opens
`/dev/adsprpc-smd-secure` *(observed, [sensors.md](../clean-room/sensors.md))*.
Downstream creates that node whatever the channel's secure flag is, so
this doesn't contradict the non-secure reading above, but the first
mainline test should try `/dev/fastrpc-adsp` first and fall back to
`/dev/fastrpc-adsp-secure`. **Result (#156):** on doha's mainline
kernel only `/dev/fastrpc-adsp` exists for the ADSP, and the sensors PD
attaches on it (`SENSORS.md` section 0).

## 4. Missing in drivers

- `qcom_q6v5_pas.c`: one `of_device_id` line for `qcom,sm6125-adsp-pas`
  (same data as sm6115 ADSP). Also CDSP (`cdsp_resource_init`) and modem
  if wanted.
- `qcom,sm6115-pas.yaml` (or a new yaml): a schema branch with the CX-only
  power domain for the sm6125 ADSP.
- Nothing missing in fastrpc, smp2p or glink drivers: they are SoC
  independent.
- Not needed for sensors but part of the same bring-up: QRTR comes with
  the glink edge's `IPCRTR` channel automatically in mainline (no node),
  and `hexagonrpcd` needs the sensors config tree from the doha firmware.

## 5. Open questions

1. Is the CX proxy vote needed on mainline for ADSP boot (or does the
   SM6125 ADSP boot with `power-domains` omitted)? Test on hardware.
2. Compute-cb SIDs/indices (0x43, 0x44 vs sm6115's 0x1c3...) and whether
   mainline's smmu accepts them; the downstream `shared-sid`/`shared-cb`
   quirk has no mainline equivalent.
3. Exact register size of the PAS block, and whether `xo` is the right
   clock (downstream `CXO_SMD_PIL_LPASS_CLK`).
4. Firmware loading from the vendor partition on a mainline userspace:
   path, and whether the signed `adsp.mdt` set from the stock vendor
   image loads without extra SCM calls (same pas_id 1, so expected).
5. The upstream status of a pending SM6125 ADSP series could not be
   proven absent (lore search blocked).

## 6. Sources

- Mainline `sm6125.dtsi`, `sm6115.dtsi`, `qcom_q6v5_pas.c`, `rpmpd.c`,
  `Documentation/devicetree/bindings/remoteproc/qcom,sm6115-pas.yaml`
  (raw.githubusercontent.com/torvalds/linux/master/...).
- GitLab `sm6125-mainline/linux`, branch `develop`
  (https://gitlab.com/sm6125-mainline/linux), last commit 2022-12-13.
- https://pkgs.postmarketos.org/package/main/postmarketos/aarch64/linux-postmarketos-qcom-sm6125
- Luca Weiss, sm6350 `qcom,non-secure-domain` fix (patchwork:
  20240703-sm6350-fastrpc-fix-v1-1-9f127de17175@fairphone.com;
  v2 20240705-sm6350-fastrpc-fix-v2-1-89a43166c9bb@fairphone.com).
- lore thread "[PATCH v2 1/3] arm64: dts: qcom: sdm630/660: Add
  CDSP-related nodes" (lkml.iu.edu 2511.2) for the conflicting
  description of `qcom,non-secure-domain`.
- Luca Weiss, "ADSP/CDSP/MPSS support for sm6350 and Fairphone 4"
  (lore.kernel.org/all/YbpLfm3v+8lB52mL@robh.at.kernel.org/T/).
- Downstream: `~/android/doha-kernel/arch/arm64/boot/dts/qcom/trinket.dtsi`
  (lpass 1268-1308, glink 1567-1640, smp2p 1826-1840, fastrpc 1485-1550,
  reserved 475, 528), `drivers/char/adsprpc.c` (~4458-4508).
