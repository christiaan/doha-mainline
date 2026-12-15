# doha on mainline: the PMI632 LCDB panel bias (#154)

Ticket #154, part of #87. Until #154 the mainline DT modelled the
panel's +/-5.5 V bias as two always-on `regulator-fixed` nodes
(`BOOT2.md`, "The PMI632 LCDB decision"): the panel only worked
because the bootloader left the bias on, and a panel power cycle never
cycled it. Now a real driver drives the PMI632 LCDB block.

## Upstream state

No mainline LCDB driver exists and none was found pending (web search,
2026-12-05; lore itself refuses automated search). Mainline boards with
PMI632 or PM6150L LCDB (Fairphone 3 `sdm632-fairphone-fp3.dts`,
Fairphone 4 `sm7225-fairphone-fp4.dts`) use a dummy fixed regulator
"until PMI632 has LCDB VSP/VSN support". `qcom-labibb-regulator` is for
the different LAB/IBB block (PMI8998).

## What the stock kernel does (the values we keep)

- Downstream DT: `pmi632.dtsi` `qpnp-lcdb@ec00` on SPMI slave 3, LDO and
  NCP 4.0-6.0 V, `qcom,voltage-step-ramp`. The panel DT
  (`doha-panel.dtsi`) asks 4.6-6.0 V for `lab`/`ibb`, power-on order
  vddio, 1 ms, lab, ibb, 6 ms.
- Read on LineageOS 24.0 (4.14, test unit `<test-unit>`, screen on,
  regmap debugfs `spmi0-03`): `ENABLE_CTL1` (0x46) 0x80, `LDO` (0x71)
  0x15 = 5.5 V, `NCP` (0x81) 0x95 (bit 7 + 0x15) = -5.5 V, `BST` (0x41)
  0x26 = 5.65 V (5.5 V + 150 mV headroom), peripheral type (0x04) 0x2d.
  `/sys/class/regulator` shows `lcdb_ldo`/`lcdb_ncp` at 5500000 uV.
  So 5.5 V is what the bootloader programs and 4.14 keeps; the mainline
  DT fixes both outputs at 5.5 V (min = max), inside the stock 4.6-6.0 V.

## The driver

`drivers/regulator/qcom-lcdb-regulator.c` (patch 0041/0042, binding
`qcom,pmi632-lcdb.yaml`), a minimal port of downstream
`qpnp-lcdb-regulator.c`, PMI632 only:

- Two regulators, `ldo` and `ncp`, sharing the module enable (0x46
  bit 7): the module is on while either is enabled.
- Voltages: 4.0-4.9 V in 100 mV steps, 4.95-6.0 V in 50 mV steps (5-bit
  field, NCP bit 7 kept). The boost (0x41) follows at 150 mV above the
  higher output, raised before and lowered after an output change.
- Enable as downstream on PMI632: outputs at 4.5 V, module on, wait for
  `VREG_OK` (0x10 bit 0, 20 ms timeout), 10 ms, then 500 mV steps every
  1 ms to the target; if any step fails, the module is switched off
  again rather than left at an unknown voltage. Disable with the PMI632
  workaround: force the LDO pull-down (0x79 = 0x81), module off, 10 ms,
  release (0x79 = 0). The 20 ms off-on delay is kept per module in the
  driver (the core's `off_on_delay` is per regulator, and the two
  outputs share the enable).
- Probe refuses anything whose peripheral type isn't 0x2d, and adopts a
  module the bootloader left on (both outputs enabled, no writes), so
  the panel's first enable doesn't cycle the bias.
- `is_enabled` reports the consumer state, not the hardware: a PMIC
  short-circuit trip isn't seen (see Open).
- **`regulator_ignore_unused` is now needed** (it is in
  `cmdline-doha.txt`) whenever no panel driver takes the bias, e.g. the
  `-fb` image (`msm.modeset=0`) or a boot where DSI fails: without it
  the regulator core switches the adopted, unclaimed bias off at late
  init and the splash goes black. `regulator-boot-on` doesn't prevent
  that; only `regulator-always-on` would, and that would make blanking
  pointless.
- Not ported: short-circuit IRQ handling (downstream re-enables after a
  short up to 10 times; the PMIC's own SCP still trips), touch-to-wake,
  PM660L.

Only the LCDB block is in the DT (`pmic@3` with `regulator@ec00`);
`pmi632.dtsi` isn't included, since its drivers (temp alarm, ADC, ...)
would program PMIC registers outside the LCDB. The node merges with
`pmi632.dtsi`'s `pmic@3` once the charger work includes it.

## Panel drivers

Both generated panel drivers (`panel-motorola-doha-ft8719.c`,
`panel-motorola-doha-hx83112a.c`) already took `vsp`/`vsn`. They now
follow the stock order instead of `regulator_bulk_enable()` of all three
at once: vddio, 1 ms, vsp + vsn, 6 ms, then reset and the init
sequence; off in reverse. After the init sequence each reads the DCS
power mode (0x0A) and warns if sleep-out or display-on is missing.
The Himax unit uses the same DT supplies (the variant selector only
swaps the compatible), so the change covers both; only the Tianma
unit was tested.

## Test (unattended)

`doha.blanktest` on the command line makes the init blank and unblank
the panel three times through `/sys/class/graphics/fb0/blank` (DPMS
off/on: panel unprepare/prepare), logging after each step the LCDB
registers read straight from the PMIC (`/sys/kernel/debug/regmap/0-03`,
read only), the regulators' sysfs state and a DCS brightness read-back
(`actual_brightness`), then the DSI/DPU/panel/regulator kernel messages
since report 1. Build:

```
NAME=boot-lcdb-154 CMDLINE_EXTRA="msm.separate_gpu_kms=1 doha.blanktest" mainline/build.sh all
```

## Result (2026-12-05, test unit `<test-unit>`, Tianma FT8719)

`fastboot boot` of `boot-lcdb-154.img` (RAM only), unattended; the
init rebooted into LineageOS after its 180 s timeline and the log came
from `console-ramoops-0` (`~/doha/mainline/logs/hw/lcdb154a-console-ramoops.txt`).
The test kernel had a temporary `#define DEBUG` in the FT8719 driver to
print the power mode; the committed driver prints it only with DEBUG.

| Step | ENABLE_CTL1 | INT_RT_STS (VREG_OK) | STS1 | LDO / NCP / BST | regulators | panel |
|---|---|---|---|---|---|---|
| before (bootloader state, adopted) | 0x80 | 0x01 | 0x80 | 5.5 / -5.5 / 5.65 V | enabled | power mode 0x9c at 1.5 s |
| blanked 1-3 | 0x00 | 0x00 | 0x00 | registers kept | disabled | DCS read fails (panel off) |
| unblanked 1-3 | 0x80 | 0x01 | 0x80 | 5.5 / -5.5 / 5.65 V | enabled | power mode 0x9c after each init |

- Run 2 (`boot-lcdb-154b`, `lcdb154b-console-ramoops.txt`) with the
  final driver after the review fixes and without DEBUG: the same
  register values for all three cycles, and no `Panel not on` or
  `Failed to read power mode` warning from the panel driver.
- The bias really goes off while blanked and comes back with VREG_OK at
  the same voltages, three times; FORCE_PD is released (0x00) after
  each disable. No value above 5.5 V (5.65 V boost) was ever written.
- Power mode 0x9c after every re-init: booster on, sleep out, normal
  mode, display on. DCS reads work again after each unblank.
- No DSI, DPU, SMMU, underrun or regulator errors in the kernel log
  during the test (`blank log:` only has the power mode lines and
  `regulator: Not disabling unused regulators`); the rest of the run
  (GPU, ADSP/CDSP, modem, Wi-Fi, Bluetooth) went as before.
- Not checked: the picture itself (the owner wasn't watching). A visual
  check: boot the image with `doha.blanktest` and watch the screen at
  about 28-50 s after power-on: it should go black and come back with
  the console text three times, about 3 s each.
- Side note, not from the LCDB: `actual_brightness` (a DCS brightness
  read) returned 3584/3585 or 14 for the same brightness 4095, so the
  generated driver's 16-bit brightness read-back is unreliable on this
  panel (its own TODO says so); it isn't used as proof here.
- The Himax HX83112A unit (`<himax-unit>`) wasn't tested: it gets the
  same supplies and power order, but its panel's power cycle is
  unverified.

## Open

- The SC (short-circuit) interrupt isn't handled. Downstream re-enables
  the module after a short up to 10 times per second; with mainline the
  PMIC's protection switches the bias off and it stays off until the
  next unblank.
- gpio 86 (`qcom,platform-en-gpio`) and PMI632 GPIO 6 (backlight
  enable) from the stock panel DT aren't driven by mainline; they stay
  as the bootloader left them, which was enough for the cycle above.
