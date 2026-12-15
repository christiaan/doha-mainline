# doha on mainline Linux: the splash screen and apps_smmu (#149)

Ticket #149, part of #87. Boot 6 (`BOOT6.md`) showed SMMU context
faults from the display as soon as `apps_smmu` probed:

```
arm-smmu c600000.iommu: preserved 0 boot mappings
platform 5e00000.display-subsystem: Adding to iommu group 4
arm-smmu c600000.iommu: Unhandled context fault: fsr=0x402, iova=0x5c003000, fsynr=0x130021, cbfrsynra=0x400, cb=4
```

They went on (ratelimited) until about 21 s with DRM, and for the whole
run with the `-fb` image (`msm.modeset=0`).

Tested 2026-12-04 on `<test-unit>`, `fastboot boot` only. Logs in
`~/doha/mainline/logs/hw/`: `boot7-149-*` is the final series,
`boot7-149b-*` the same fix before cleanup, `boot7-149id*` the identity
domain variant (below), `boot6-157d-fb-*` the old kernel with the
register dump, `boot6-157-fb-owner-*` and `boot7-149t-fb-*` the two runs
the owner watched.

Only this unit (Tianma FT8719 panel, XT2019-1) was tested. The fix
assumes every doha bootloader puts the splash at `0x5c000000` (the SoC
dtsi's `cont_splash_mem`); not checked on the Himax unit or an
XT2019-2. If another bootloader used a different address, the mapping
would just be unused and the old faults would come back, nothing worse.

## Cause

"preserved 0 boot mappings" is a red herring: that count only covers
ACPI IORT RMRs (`arm_smmu_rmr_install_bypass_smr()`), so it is always 0
on a DT board.

The bootloader leaves the display pipe scanning out its splash at
`0x5c000000` through stream 0x400. `qcom_smmu_cfg_probe()` keeps that
SMR and marks it bypass, so the splash survives the SMMU probe. Then
the display subsystem is added to its iommu group and gets a translated
default domain (context bank 4) with nothing mapped, and every fetch of
the splash faults. The first fault comes 8 ms after "Adding to iommu
group 4".

## Fix: map the splash 1:1 (patch 0035, "sm6125-motorola-doha: map the splash 1:1 for MDSS")

`sm6125-motorola-doha.dts` gives `cont_splash_mem` (the SoC dtsi's
`0x5c000000`, 15 MiB, `no-map`) an `iommu-addresses` entry for `&mdss`,
and `&mdss` gets `memory-region = <&cont_splash_mem>` (allowed by
`mdss-common.yaml` for exactly this). The iommu core then maps the
region 1:1 in MDSS's default domain, so the splash scanout no longer
faults. msm later attaches its own domain and reprograms the display.

Results:

- `-fb`: no context faults at all (`boot7-149b-fb`, `boot7-149-fb`).
- DRM: works as in boot 6 (`msm-kmsdrmfb` at 1.4 s, the init runs its
  180 s and reboots), 2 of 2 runs (`boot7-149b`, `boot7-149`).
- One fault is left in DRM runs, at the moment msm resets MDSS
  (`msm_mdss_reset()`, ~0.95 s): `iova=0x00000000, fsynr=0x130001`,
  same SID and context bank. The display fetches address 0 while the
  reset clears its registers. It is a single line, not a stream, and
  harmless in a translated domain. Getting rid of it would mean
  stopping the bootloader's pipe before the reset (an msm change).
- One warning at SMMU probe: "IOMMU driver was not able to establish
  FW requested direct mapping." arm-smmu can't map into a domain before
  it is attached, so the iommu core retries after the attach, which
  works (no faults follow). Expected with arm-smmu, not an error.

**Upstreamable:** yes, as part of the doha board DT (it changes only
`sm6125-motorola-doha.dts`). The SoC dtsi could carry it for every
SM6125 board, but other bootloaders (ginkgo) put the splash elsewhere,
so the board file is the right place.

## Rejected: identity domain for SM6125 MDSS

The first fix tried was the one SM6115, SM6350 and SM6375 have: add
`qcom,sm6125-mdss` to `qcom_smmu_client_of_match` in
`arm-smmu-qcom.c`, so MDSS starts in an identity domain. It removes the
faults too, but **the DRM image hung in 2 of 3 runs**: the console stops
right after `5900000.gpu: Adding to iommu group 6`, which is where the
deferred `msm-mdss` probe runs `msm_mdss_reset()`, and nothing more
happens until a long Power press (`boot7-149id-hang`). The third run,
a debug kernel with probe logging, was slow enough to get past the
reset (`boot7-149iddbg`). The fault at iova 0 seen with the 1:1 mapping
suggests the reason: in bypass that read goes to physical address 0.

This SMMU also has the "bypass quirk" (the hypervisor turns S2CR
bypass into fault), so `qcom_smmu_cfg_probe()` reserves context bank
47 with translation off and identity streams point at it: the dump
showed stream 0x400 as SMR4 `0x80000400`, S2CR `0x0000002f`.

## Still open: the `-fb` screen stays black

With either fix the `-fb` image shows the boot warning (and sometimes
the Motorola logo), then a black screen with the backlight on, not the
simplefb console. **The old kernel does the same**: the owner watched
it (`boot6-157-fb-owner`), black, not white as `BOOT6.md` said. So the
black screen is not caused by the SMMU change. The init now dumps
the display state when `msm.modeset=0` is on the command line (`disp:`
lines, read-only through `/dev/mem`). Old kernel and new kernel show
the same programming:

- VIG0 fetches `0x5c000000`, 1080x2280, stride 4320, ARGB8888
  (unpack `0x03020001`), opaque blend in LM0 (stage op `0x400`, FG
  alpha `0xff`); DMA0/DMA1 unused.
- INTF1 timing engine on, 6 frames per 100 ms; DSI0 video mode on and
  busy (`ctrl=0x1f7`, `status0=0x2008`).
- The framebuffer holds the console text: ~360,000 pixels of
  `0xffaaaaaa` (fbcon's grey) on `0xff000000`.
- MDP `INTR_STATUS` has INTF1 underrun and vsync set (`0x0c000100`).
  A debug build that cleared them read them set again 100 ms later, in
  both kernels: **INTF1 underruns every frame**. Its underflow colour
  is 0, i.e. black, which alone explains the screen.

- CTL0 is the only CTL with a layer (`layer=0x01000005`: VIG0 in LM0,
  border out) and has `CTL_INTF_ACTIVE=0x2`, i.e. INTF1. CTL1-5 hold
  reset values.

- A test that switched LM0 to a white border colour for 10 s (blend
  alpha 0, CTL0 flush; `boot7-149t-fb`, a temporary init change not
  kept) changed nothing on screen while the owner watched.

So the SMMU no longer stands between the pipe and the text, the whole
path VIG0 -> LM0 -> CTL0 -> INTF1 -> DSI0 is set up to show it, but
INTF1 gets no pixels from the mixer and sends its black underflow
colour. Not found yet why; leads, most likely first:

1. The pipe is stalled since the bootloader handed over (VBIF/xin
   halted, a CTL flush or pingpong state the dump doesn't cover).
   The bootloader's logo is the last thing seen; when exactly the screen
   goes black wasn't timed. Reading `INTR_STATUS` from an early kernel
   initcall (before the SMMU probe) would show whether the pipe already
   underruns when Linux starts.
2. Bandwidth: msm isn't loaded, so nothing votes for MDSS's
   `mdp0-mem` path. Interconnect `sync_state` is still pending at 12 s
   ("pending due to 5e00000.display-subsystem"), so the initial maximum
   votes should still hold, but the RPM-side QoS for the MDP master
   isn't checked.
3. Panel state is not the cause: the INTF itself underruns.

With DRM none of this matters, because msm reinitialises the panel and
the whole pipe.
