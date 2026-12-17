# PMI632 charger (SMB5) and fuel gauge (QG) on mainline Linux

Research for Forgejo #87 (mainline doha), 2026-12-01; the section
"State after #153" below is the implementation and what was checked on the
phone (2026-12-05). The research sections after it are kept as written,
with corrections listed in that section. Mainline tree: `~/android/doha-mainline-kernel`
(branch `doha`, base v7.4-rc5). Downstream reference: `~/android/doha-kernel`
(branch `lts`, 4.14). Paths below without a prefix are relative to the tree
named in the heading.

## State after #302 (2026-12-17): Android gets a battery level, report only

Built, not run on the phone yet.

**Mainline doesn't charge today**, not in Android and not in the test init
unless it is told to. In every mainline boot so far the charge enable bit
(`0x1042`) was 0, at 68-70 % as well as when full, so it isn't "because the
battery was full"; what clears it isn't known. Nothing in mainline sets it.
Even if it were 1, the PMIC's charger watchdog would end the charging about 2
minutes after LineageOS's last pet. With the cable in, USB carries the system
up to 500 mA; anything above that comes out of the battery and isn't put
back. So the level only goes down, and it can run empty with the cable in
after many hours of use. It can't overcharge. Rebooting into LineageOS
charges again; that stays the routine until charging is switched on here.

**What the Android kernel does now.** `config-android.fragment` builds the
driver in (`CONFIG_CHARGER_QCOM_PMI632=y`); the test init's kernel keeps the
module, whose before/after dumps need it. Patch 0144 makes it report only:
without `qcom_pmi632_charger.allow_control=1`

- `charge_control` and the writable limits (`constant_charge_current`,
  `constant_charge_voltage`) refuse every write with "Operation not
  permitted", for root too;
- the driver has two functions that write a charger register,
  `pmi632_update()` and `pmi632_wdog_pet()`, and both refuse as well;
- the state stays `hands-off`, so the monitor never starts, and suspend
  (no hooks), shutdown and unbind have nothing to switch off.

Reading the ADC writes the ADC's own registers (0x3100), a measurement. The
type-C and VBUS drivers are separate and as before (see "Hardware check").
The probe line ends in `hands-off, report only`.

**The level** (patch 0145) is an estimate from the voltage under load, so it
reads low while the phone works hard and jumps when the load changes. Around
3.8 V, 60 mV is about 20 points. Android switches off at once at 0 % when the
battery isn't charging, so 0 is reported only after two reads below 3.2 V
(the stock cut-off), 50 s or more apart with none above it in between. A
voltage that can't be read, or is outside 2.5-4.7 V, keeps the last level, or
gives 1 % if there was none yet. If the ADC fails for good, the level
freezes; the kernel log says so. `current_now`, the charge counter and the
cycle count need the fuel gauge (QG), which has no driver.

**Temporary:** keyed test builds never shut down for an empty battery
(`config_shutdownIfNoPower` false, in the device folder
`overlay-temp-302-no-battery-shutdown`, added by `device-test.mk`). Remove
both once the level has been compared with LineageOS's. Until then a test
phone that runs empty goes down hard.

**To switch charging on** (attended only; not tested in Android):

1. Build with `qcom_pmi632_charger.allow_control=1` added to `CMDLINE_EXTRA`
   (both `mainline/build.sh` and `mainline/android/build.sh` take it). The
   parameter is read-only at run time. Test init: `chg_test()` passes it when
   it loads the module, so the `doha.chgon` images work as before.
2. Battery below 4.3 V (LineageOS fills it to 4.4 V; "on" is refused above
   4.3 V), 2 to 58 C.
3. As root: `echo on > /sys/class/power_supply/pmi632-charger/charge_control`,
   then read it back. `echo off` stops it and also suspends the USB input.

Nothing does step 3 by itself, after a boot or after a fault. Open before it
can be left on: in suspend the monitor sleeps, so the watchdog isn't petted
and charging stops after about 2 minutes while `charge_control` still says
"on" (whether it restarts after resume is untested). Termination and recharge
at 4.2 V have never been run. The limit stays 4.2 V (owner, 2026-12-17),
about 85 % on this scale.

To leave the driver out of a boot: `initcall_blacklist=pmi632_chg_driver_init`.

## State after #153 (2026-12-06): phase 0 and 1 done, 10 min charging run passed

Ticket #153 prepared phase 0 (type-C) and phase 1 (charger driver,
charging off by default) and a voltage-only battery estimate (phase 2,
rough). **The driver can charge, in a kernel-only test boot; mainline
Android doesn't** (see above): the third attended run (2026-12-06,
`boot-chgon-153c-ATTENDED.img`) charged for the full 10 minutes at
4.2 V / 500 mA, flat temperatures, and switched off cleanly. The first
two runs stopped after about 80 s because nothing petted the PMIC's
charger watchdog; patch 0066 fixes that. Details: "First attended run"
and "Runs 2 and 3" at the end of this section. After a review, 0066 was
reworked (2026-12-13, "Review fixes to patch 0066"): the pet now comes
only after all checks pass with charging enabled; that version still
needs an attended run (`boot-chgon-153d-ATTENDED.img`).

### What changed

Kernel patches (`mainline/patches/`):

| Patch | What |
|---|---|
| 0053 | ADC5: the `ADC5_BAT_THERM_100K_PU` channel (0x4a). Mainline's ADC5 driver didn't know it, so a DT node for it would have failed the whole ADC probe. Scaling: the existing 100k NTC table (`SCALE_HW_CALIB_THERM_100K_PULLUP`) |
| 0054 | binding `qcom,pmi632-charger.yaml` |
| 0055 | driver `drivers/power/supply/qcom_pmi632_charger.c` (`CONFIG_CHARGER_QCOM_PMI632`) |
| 0056 | `pmi632.dtsi`: the `bat_therm` ADC channel, a disabled `charger@1000` node |
| 0057 | doha DT: include `pmi632.dtsi`, type-C connector, VBUS regulator, `dr_mode = "otg"`, charger enabled |

`config-doha.fragment`: `TYPEC`, `TYPEC_TCPM`, `TYPEC_QCOM_PMIC`,
`REGULATOR_QCOM_USB_VBUS`, `QCOM_SPMI_ADC5` built in; the charger is a
module (`=m`) on purpose: the test init loads it after a register dump,
so dumps before and after prove its probe writes nothing. Nothing else
loads modules, so normal test-init runs go without the charger driver
(the charger then stays on the bootloader's setup). Mainline Android has it
built in since #302, report only (section above).

Why our own driver and not `qcom_smbx`: upstream `qcom_smbx` is SMB2
only; Casey Connolly's SMB5 series (2025-06, v1, pm8150b/pm7250b) was
never merged apart from the rename, has no PMI632 table, and its probe
reprograms the charger (`smb_init_hw`). No newer version or PMI632
follow-up was found (web search 2026-12-05; lore itself refuses
automated fetches). A later upstream attempt could fold this driver's
PMI632 table and safety layer into `qcom_smbx`.

### Corrections to the research above

- **Zone rows are upper bounds.** `mmi_find_temp_zone()`
  (`qpnp-smbcharger-mmi.c:1553`) picks zone *i* for
  `zones[i-1].temp_c <= T < zones[i].temp_c`; above the last row is
  `ZONE_HOT`, below the first row at the start of a charge is
  `ZONE_COLD`. So doha's zones are: below 0 C no charge (stock keeps
  charging down to -20 C in the first row once started); 0-10 C: 1940 mA
  up to 4.2 V, then 776 mA; 10-15 C: 1940 mA, full 4.4 V; **15-45 C: 3000
  mA up to 4.2 V, then 2500 mA to 4.4 V** (doha's own overlay, row
  `45 4200 3000 2500`; the common Moto overlay has 3600/2000); 45-60 C:
  1940 mA up to 4.2 V, then hold at 4.2 V; from 60 C no charge. The
  "Moto-specific behaviour" paragraph above (45 C zone capping at 3.6 A)
  read the rows the other way round.
- **The battery NTC is a 100k part** (beta about 4250), on the
  `BAT_THERM` input with the internal 100k pull-up
  (`ADC_BAT_THERM_PU2`, 0x4a, downstream `pmi632.dtsi:96`): the
  downstream table puts 0 C at 1475 mV and 60 C at 343 mV of 1.875 V.
  The "10 kohm, beta 3380" from the battery profile is not what the ADC
  sees. Mainline's NTCG104EF104FB table matches within about 1 C.
- Mainline `pmi632.dtsi` had no `bat_therm` channel (now patch 0056).

### The driver

- Probe and every property **only read**. It logs the bootloader's
  state: `type 0x.../0x..., bootloader state: enable E, float F uV, fast
  charge C uA, state S; hands-off`.
- Two power supplies: `pmi632-charger` (USB: online, status, charge
  type, USB input voltage and current, input limit from `ICL_MAX_STATUS`,
  programmed float voltage and fast charge current, charger temperature)
  and `pmi632-battery` (present, status, health, voltage, temperature,
  capacity estimated from the voltage with the 25 C OCV column of the ATL
  profile: wrong under load or while charging, a few percent off at
  rest).
- `charge_control` attribute on `pmi632-charger`, default `hands-off`.
  Since patch 0144 it takes writes only with `allow_control=1`.
  `echo on` switches charging on under the driver's limits, `echo off`
  switches it off (it stays off until the next `on`). Reading shows the
  mode and, if paused or switched off, why.
- "Off" (user, fault, pause, unbind, shutdown) clears the enable bit
  **and suspends the USB input** (`0x1340` bit 0), both read back: the
  charger then has no input even if the enable bit weren't in control.
  SMB5's enable source/polarity setting isn't in downstream
  `smb5-reg.h` (SMB2 had it in `CHGR_CFG2`), so the driver can't check
  it; `0x1051` read 0x2c. The phone runs from the battery until the
  next `on`, or until LineageOS unsuspends the input (it sets the input
  limit at each plug-in; to confirm after the first attended run).
- `regs` attribute: one line of the charger registers that matter (for
  logs).
- On `on`: refuses unless the battery is present, its temperature reads
  plausibly (-25..85 C) and lies in 2..58 C, and the battery voltage is
  readable and not above the float voltage + 0.1 V. Then it programs,
  each write read back: USB input 500 mA (USB 2.0 mode, ICL override, as
  downstream for an SDP), float voltage 4.2 V, fast charge 500 mA,
  input unsuspended, charging enabled.
- Hard caps: float voltage 4.2 V (cell rated 4.4 V; 4.4 V only after the
  stock step logic is ported and tested), fast charge 1 A, input 500 mA.
  `constant_charge_current` / `constant_charge_voltage` are writable but
  clamped to these and to the zone, and act only while `on`.
- Monitor every 5 s while `on`: zones as above (0-60 C, stricter than
  stock below 0 C and with no 4.4 V), 2 C hysteresis at the pause
  edges, pause above 80 C charger temperature (resume below 70 C;
  the charger temperature is skipped only while VBUS is clearly gone:
  plugin status 0 and USBIN read below 2.5 V; a failed read counts as
  present, and a pause for it stays until a reading below 70 C with VBUS
  back). When all checks pass and charging is enabled (read back), the
  monitor pets the PMIC charger watchdog (patch 0066); while paused,
  switched off or after a fault it doesn't, so the watchdog's bite
  stops charging if the driver stops running.
  **Latching faults** (charging off, mode `off`, needs a new `on`):
  battery temperature unreadable or implausible, battery missing, battery
  voltage above float + 0.1 V, the float voltage register found above
  4.2 V after our write, a register write that doesn't read back.
- Never touched: hardware JEITA (`0x1090`), the safety timer (`0x10a0`,
  `0x10a2`), termination settings, HVDCP. On unbind or shutdown it
  switches charging off if it had switched it on.
- Not done: the PMI632 termination work-around (`CHG_TERMINATION_WA`;
  at 4.2 V on a 4.4 V cell a charger that keeps holding 4.2 V is
  harmless), AICL tuning, input above 500 mA, parallel/PD/QC, interrupts
  (the monitor polls).

### Phase 0: type-C

- PMI632 type-C port as ginkgo: dual role, no PD, VBUS (OTG) up to 1 A,
  high-speed graph to dwc3, `dr_mode = "otg"`. dwc3 maps
  `USB_ROLE_NONE` (and its start-up role) to peripheral, so the gadget
  keeps working even without the type-C driver; the `notypec` run below
  checks exactly that.
- The init waits up to 5 s for the UDC, since a dual-role dwc3 registers
  its gadget side from a work item.
- The stock dtbo the bootloader applies still targets the
  `dtbo-sink` stubs (`pmi632_charger`, `pmi632_gpios`, `pmi632_vib`,
  `pmi632_adc_tm`, ... are in its hand-made `__symbols__`), not the new
  real nodes: checked in the built DTB.
- `pmi632.dtsi` also brings the temp alarm, SDAM, PBS (modules, not
  loaded) and the PMI632 GPIO controller (built in, read only at
  probe).
- Not tried: mainline Android's adb with the dual-role controller (same
  UDC name `4e00000.usb`, same default role, so expected to work, but
  only the test init's ACM gadget was run), OTG (source/host with an
  adapter), and another G8 Plus variant (only `<test-unit>`, XT2019-1).

### Hardware check (read only)

Three `fastboot boot` runs on `<test-unit>`, 2026-12-05, battery at
96-100 %, phone on the PC's USB port (logs in `~/doha/mainline/logs/hw/`:
`chg153{a,b-notypec,c}-acm.txt` and `-console-ramoops.txt`). Image
`boot-mainline-153` (`NO_FIRMWARE=1`, `CMDLINE_EXTRA="msm.separate_gpu_kms=1
doha.chgtest"`); `boot-mainline-153-notypec` adds
`initcall_blacklist=qcom_pmic_typec_driver_init,qcom_usb_vbus_regulator_driver_init`.
Each run took about 40 s from the kernel to its own reboot into
LineageOS. Nothing was flashed, and nothing wrote `charge_control`.

The init's `doha.chgtest` mode (`chg_test()`): dump A of
0x1000-0x13ff and 0x1500-0x15ff at `/init` (regmap debugfs of SPMI
slave 2, read only), report 1, dump A2, `finit_module` of the charger,
three rounds of all `power_supply` properties 3 s apart, dump B,
reboot.

- **USB device mode works with dual role:** ACM came up in all three
  runs (`udc 4e00000.usb: configured`, `usb_role ... device`).
- **Type-C reports sink and UFP with the PC cable:**
  `power source [sink], data host [device], opmode default, partner
  present`; the TCPM source supply shows 5 V online.
- **Fallback without the type-C driver works:** in the `notypec` run
  `/sys/class/typec` is empty, dwc3 stays in device mode, ACM works.
- **The type-C and VBUS drivers write no charger register:** dump A
  with type-C against dump A without it differs only in the type-C
  block (0x15xx), `0x1152` (DCDC `OTG_CURRENT_LIMIT_CFG`, 0x00 ->
  0x01: the regulator core applying the 500-1000 mA constraint; boost
  only), ICL/AICL status (`0x1107-0x1109`) and `0x10e3`, `0x12ea`,
  which also change by themselves between A and A2 in one boot.
  CHGR, BATIF and USBIN configuration are identical.
- **The charger driver writes nothing:** dump B (after the module load
  and all property reads) against A2 (just before) differs only in
  `0x110a` (DCDC `AICL_STATUS`) and `0x12ea`/`0x12eb`; the same
  registers change between A and A2 without the driver, and in the
  `notypec` run too. Charger state before and after: `charge_control`
  reads `hands-off`.
- **Readings agree with LineageOS:** battery thermistor 24.1 C (LineageOS
  `dumpsys battery` just before: 24.1 C), battery 4.337 V (LineageOS
  4.338 V), charger temperature 22-23 C, die 25 C, USB input 4.915 V
  and 150 mA (`usb_in_i_uv` 60.6 mV x 2.5 mA/mV), VPH 4.48 V. The
  ADC5 driver returns uV and millidegrees, as the driver assumes.
  Capacity estimate 96 % at 4.338 V (LineageOS: 99-100 %; the estimate
  is from a table, see above).
- **What LineageOS and the bootloader leave** (battery full): charging
  **disabled** (`0x1042` = 0, state 7 `DISABLE_CHARGE`), float 4.4 V (`0x1070` = 0x50), fast
  charge 2.0 A (`0x1061` = 0x28), USB 2.0 500 mA mode
  (`0x1366` = 0x02, `ICL_MAX_STATUS` 500 mA; `0x1370` = 1.5 A unused),
  input not suspended, APSD result SDP, HVDCP detection on but not
  autonomous (`0x1362` = 0x0c), hardware JEITA on (`0x1090` = 0x1b),
  safety timer on (`0x10a0` = 0x03) at 768 min (`0x10a2` = 0x02). The
  enable bit is why a mainline boot doesn't charge: mainline finds it
  that way. The later runs found it 0 at 68-70 % too, so a full battery
  isn't the reason; what clears it isn't known.
- A fourth run after the review fixes (`chg153d`) gave the same
  result: B vs A2 differs only in `0x12ea`.
- The dumps cover the charger and type-C blocks only: every ADC reading
  (the init's and the driver's) starts an ADC5 conversion, which writes
  the ADC peripheral at 0x3100. That is a measurement, not a charger
  setting.
- Driver probe line: `type 0x2/0x80, bootloader state: enable 0, float
  4400000 uV, fast charge 2000000 uA, state 7; hands-off`.

### Attended charging test (owner present)

The recipe for an attended run (used for the runs of 2026-12-06 below; the
current driver version still needs one). Only with the owner at the phone.
Test unit `<test-unit>` only, never `<himax-unit>`.

**Before**

1. In LineageOS: battery between 30 and 80 % (`adb shell dumpsys
   battery`: `level`, `temperature` below 300 = 30.0 C), room
   temperature, phone out of any case, flat on a hard surface where
   you can see it, display up. Mobile data off as usual.
2. Charger: the PC's USB port that adb uses (a USB 2.0/3.0 SDP: 5 V,
   500 mA is all the driver asks for anyway). Not a QC/PD wall charger
   for this first run. A USB power meter between PC and phone helps
   (not required).
3. Image: `~/doha/mainline/boot-chgon-153-ATTENDED.img` (sha256 in
   `boot-chgon-153-ATTENDED.sha256`), built by
   `NAME=boot-chgon-153-ATTENDED NO_FIRMWARE=1
   CMDLINE_EXTRA="msm.separate_gpu_kms=1 doha.chgon=10" mainline/build.sh
   all` (with the #153 config). `doha.chgon=N` = N minutes of charging,
   1-30; start with 10.

**Run**

```
mainline/acm-capture.sh ~/doha/mainline/logs/hw/chgon153-acm.txt 900 &
adb reboot bootloader
fastboot boot ~/doha/mainline/boot-chgon-153-ATTENDED.img
```

What the init does (`mainline/initramfs/init.c`, `chgon_test()`):
after 20 s it does the read-only part of the check below (dump A,
module load, property reads, dump B), then writes `on` to
`charge_control` and logs one line every 10 s:

```
chgon +40s: bat 24.5 C 3912000 uV ~55%, chg 31.0 C, usb 5050000 uV 410000 uA, fv 4200000 fcc 500000, Charging/Fast, on
chgon regs: chg_en=01 st1=03 ...
```

After N minutes it writes `off`, dumps the registers again (dump C,
compared with A), and reboots to LineageOS by itself.

**Limits in force**

- Driver: float 4.2 V, fast charge 500 mA, input 500 mA (USB 2.0
  mode); zones 0-60 C with pauses; latching off on any bad reading.
- The init's own stop limits (stricter than the driver's): battery at
  40 C or below 5 C, both as the driver reports it and straight from
  the ADC5 channel (and the two may not differ by more than 3 C),
  charger 70 C, battery 4.25 V, USB input 650 mA, float above 4.2 V or
  fast charge above 500 mA in the registers, any reading failing, or
  `charge_control` anything but plain `on` (a pause counts as a stop).
  Any of them: `off`, then the normal end (dump C, reboot). After
  `off` the init reads the registers back and logs either "registers
  confirm it (chg_en=00, usb_il=01)" or "DO NOT CONFIRM IT: UNPLUG THE
  CABLE".

**Watch / stop criteria for the owner**

- Expect: `st1` 1-4 (trickle/pre/full-on/taper) with the cable in,
  battery temperature rising by at most a few degrees, USB input at or
  below about 500 mA, battery voltage slowly rising or flat (the screen
  and CPUs use a good part of 500 mA).
- Stop at once if the phone gets warm to the touch on the back, the
  battery temperature in the log passes 38 C, it smells or swells, or
  the log stops for more than 30 s while the cable is in.

**Abort**

1. Pull the USB cable: charging stops immediately (no input). The init
   keeps running on battery and reboots at the end; the ACM log stops,
   the rest is in ramoops.
2. To end the run too: hold power + volume down about 10 s (PMIC
   reset), the phone boots LineageOS.
3. Nothing is flashed: any reboot ends in LineageOS, whose own charger
   driver reprograms the PMIC.

**Afterwards**

- Check that LineageOS charges again (`adb shell dumpsys battery`:
  `status: 2`, or the charging icon). If not, unplug and replug the
  cable (the driver left the USB input suspended; see "The driver").
- In LineageOS: `adb root; adb shell cat
  /sys/fs/pstore/console-ramoops-0 > ~/doha/mainline/logs/hw/chgon153-ramoops.txt`
  (the full mainline log, also when the ACM capture was cut).
- Keep: battery temperature curve, USB input current, `st1` over time,
  dumps A/B/C (C should differ from A only in the registers the driver
  writes: 0x1042, 0x1061, 0x1070, 0x1340, 0x1342, 0x1365, 0x1366,
  0x1370, plus status registers).
- Next steps if it behaves: a 30 min run; a run started at about 25 C
  ending near full (should stop at 4.2 V, FULL/TERMINATE or taper
  holding); only then input above 500 mA (HC mode) and, once the stock
  step logic is ported, 4.4 V in the 15-45 C zone.

### First attended run (2026-12-06)

Test unit `<test-unit>`, LineageOS at 68 %, 23.3 C, the PC's USB port,
image `boot-chgon-153-ATTENDED.img` (`doha.chgon=10`). Logs:
`~/doha/mainline/logs/hw/chgon153-acm.txt` (ACM, until the unplug) and
`chgon153-ramoops.txt` (whole run, from LineageOS pstore).

What happened (times after `charge_control on`):

| Time | State | USB in | Battery | `st1` | Notes |
|------|-------|--------|---------|-------|-------|
| +10..+51 s | Charging/Fast | 4.73 V, 500 mA | 4.119 to 4.128 V, 23.7-23.9 C | `03` (FULLON) | as designed; input exactly at the 500 mA limit |
| +61 s | Not charging | 5.01 V, 500 mA | 4.130 V | `46` (PAUSE) | `icl=00`, `path=13`, `usb_rt=18`: some input event |
| +71 s | Charging/Fast | 4.73 V, 500 mA | 4.132 V | `03` | resumed by itself |
| +81..+223 s | Not charging | 4.93 V, ~125 mA | 4.022 down to 4.009 V | `47` (DISABLE) | `chg_en=01` all along, `st7=00` (no JEITA flag), driver state `on`, no driver message |
| +233 s | Discharging | cable pulled | 3.96 V | | charger temperature read **377.4 C** |

- **Charging works under our limits**: float 4.2 V and 500 mA in the
  registers (`fv=3c`, `fcc=0a`), input current held at 500 mA,
  temperatures flat (+0.2 C on the battery). Nothing got warm.
- **Open: why the PMIC went to DISABLE.** `st1` low bits 7 = DISABLE_CHARGE
  in the downstream enum (`smb5-reg.h`: 0 inhibit, 1 trickle, 2 pre, 3
  full-on, 4 taper, 5 terminate, 6 pause, 7 disable), with bit 6 set from
  the first event on (not named in the 4.14 header). The enable command
  was still 1, the battery was far from 4.2 V and no temperature limit
  was flagged. Candidate: the input sagging to 4.73 V at 500 mA (PC port
  and cable) set off AICL/input collapse handling at +61 s, and the
  charger then latched off. Not confirmed. Next run should log the
  interrupt latched/real-time registers (0x1010-0x101f, 0x1310-0x131f)
  and 0x1006-0x100d on every line, and try a stronger 5 V source still
  limited to 500 mA. Downstream `qpnp-smb5`/`smb5-lib` should be read
  for what LineageOS does after such an event (e.g. toggling the enable
  command or rerunning AICL).
- **The reboot on unplug was the init's own stop, not a crash.** With
  VBUS gone the charger temperature read 377.4 C (the reading is invalid
  without input power), which tripped the init's 70 C charger limit: it
  wrote `off` ("registers confirm it (chg_en=00, usb_il=01)"), took dump
  C and rebooted to LineageOS as designed. Fix before the next run: the
  init (and the driver's 80 C pause) must ignore the charger temperature
  while USB input is absent, or treat an impossible value as "no
  reading" without counting it as a stop. The owner's abort procedure
  ("the init keeps running on battery") was wrong for this build.
- **Dump C vs A**: the driver's own registers changed as expected
  (0x1061, 0x1070, 0x1340, 0x1342, 0x1370; 0x1042 back to 0). The other
  differences are in status blocks (0x1009/0x100b, 0x10e4/0x10e6,
  0x1107-0x1110, 0x12e2-0x12ef, 0x150a, 0x15e2-0x15eb); not yet checked
  one by one.
- **Afterwards**: LineageOS charges again by itself (`dumpsys battery`
  status 2, USB powered), without replugging.

### Runs 2 and 3 (2026-12-06): the charger watchdog

**Run 2** (`boot-chgon-153b-ATTENDED.img`, log `chgon153b-acm.txt`):
the init no longer stops on the charger temperature without VBUS, and the
driver's `regs` line adds the pause command, status 3-6, the CHGR, DCDC
and USB interrupt registers, `CHGR_CFG2` and the termination thresholds.
It stopped at **+81 s again**, this time without the +61 s blip: `st1`
`03` to `47`, `chg_en=01`, `pause=00`, no interrupt latched, `cfg2=2c`.
The same delay in both runs pointed to a timer, not to the charge current.
(The termination thresholds are about -100/+50 mA, if PMI632's ADC
scale is 5 A full range: `iterm` `fd65`/`0146`, `term_cfg=0a`. They
didn't fire.)

**Cause: the charger watchdog.** Downstream `qpnp-smb5` turns on the
MISC-block watchdog (`WD_CFG` 0x1651, `SNARL_BARK_BITE_WD_CFG` 0x1653
with `BITE_WDOG_DISABLE_CHARGING_CFG_BIT`) and pets it
(`BARK_BITE_WDOG_PET` 0x1643) from its bark interrupt. On doha the
values left behind are `wd_cfg=62` (bark interrupt on, timer on at
plugin) and `wd_bb=8c` (bite disables charging, bark field 3, i.e.
128 s by downstream's `ilog2(bark/16)` formula). The timer runs from
LineageOS's last pet before the reboot, so the bite landed about 120 s
into the mainline kernel, about 80 s after `charge_control on`. `st1`
bit 6 is `CC_SOFT_TERMINATE_BIT` in downstream `smb-reg.h` (SMB2); with
the watchdog explained it isn't needed as a cause.

**Fix (patch 0066):** the driver pets the watchdog from its 5 s monitor
while charging is on. The watchdog stays a safety net: if the driver
stops running, the PMIC stops charging by itself within the bite time.
The driver's own 80 C charger pause now also skips the reading while
USB is unplugged. (Run 3 tested the first version, which petted at the
start of every check; see "Review fixes to patch 0066" for the current
one.)

**Run 3** (`boot-chgon-153c-ATTENDED.img`, logs `chgon153c-acm.txt`,
`chgon153c-ramoops.txt`): LineageOS at about 70 %, 25.4 C. Charging/Fast
the whole 10 minutes, `st1=03`, input 500 mA at 4.73 V, battery
4.141 to 4.181 V, battery 25.5 to 25.3 C, charger 24.0-24.2 C. No
"watchdog pet failed". At the end: "charging off (time up): write ok,
registers confirm it (chg_en=00, usb_il=01)", dump C with 27 changed
registers, reboot; LineageOS then charged again (status 2).

Battery gain was small (LineageOS 70 % before and after): with the
screen and CPUs on, most of the 500 mA goes to the system.

Next, per the plan above: a 30 min run; a run ending near full (does it
stop at 4.2 V with taper/terminate?); then input above 500 mA. The
driver should also log or handle the watchdog bark interrupt, and the
27 changed registers of dump C still need checking one by one.

### Review fixes to patch 0066 (2026-12-13)

A review of the run-3 version found two safety blockers and some
smaller points; patch 0066 was redone as one commit:

- **Pet only when charging is really on.** The first version petted at
  the top of `pmi632_check()`, before the battery, voltage and
  temperature checks, so a check that then paused or faulted had still
  reset the watchdog. Now `pmi632_wdog_pet()` runs at the end of
  `pmi632_check()`, only after every check passed and `pmi632_apply()`
  enabled charging (each write read back), and refuses (WARN) unless
  `control == CTRL_ON` and not paused. Paused, off, faulted, unbound or
  hung: no pet, and the bite stops charging.
- **Charger temperature gate on VBUS, not on "online".** The first
  version checked the 80 C pause only when `USBIN_PLUGIN_RT_STS` was
  set, so a charger that was plugged in but not reported online skipped
  it. `pmi632_vbus_maybe_present()` now skips it only when the plugin
  status reads 0 **and** USBIN reads below 2.5 V; any failed read counts
  as present. 2.5 V: a removed source reads near 0 V, while a connected
  one sagging under load stays well above it (the buck can't run below
  about 3.6 V). `chg_hot` is kept while VBUS is absent (cleared only by
  a reading below 70 C, or a new `on`).
- **No pet after a disable.** `pmi632_check()` runs from the monitor
  work and once from `on` (`pmi632_control_on()`), both with
  `chg->lock` held and `control == CTRL_ON`. "Off", faults and
  `pmi632_stop()` (unbind and shutdown) set another state under that
  lock, so a pet can't follow them; `pmi632_stop()` also does
  `cancel_delayed_work_sync()`. "Off" keeps the non-sync cancel (a
  sync cancel under the lock would deadlock with the monitor; after the
  unlock it would cancel a following `on`'s monitor), which is safe
  because of the state check.
- `regs`: the extra registers have names (`CHGR_STATUS_3`..`6`,
  `CHGR_INT_*`, `CHGR_CFG2`, `CHGR_ITERM_*`, `CHGR_TERM_CFG`,
  `DCDC_INT_*`, `USBIN_INT_LATCHED_STS`, `CHGR_CHARGING_PAUSE_CMD`); a
  `static_assert` checks the line fits in a page.
- Test init (`chgon_test()`): the 70 C charger stop is skipped only when
  the USB voltage was read and is below 2.5 V (`CHGON_VBUS_ABSENT_UV`,
  was: skipped below 4 V or when the read failed); a failed voltage
  read stops the test.

To retest on hardware (`boot-chgon-153d-ATTENDED.img`, same recipe and
run steps as above with `NAME=boot-chgon-153d-ATTENDED`): charging
holds for the full 10 minutes (the pet still lands every 5 s), no
`watchdog pet failed` and no WARN in the log, and the end of the run
switches off cleanly. Not yet covered: a pause longer than the bite
time followed by a resume (does `on` again charge after a bite?), and
unplug/replug during a run.

## Summary

- doha charges and measures its battery with two blocks inside the **PMI632**
  PMIC: the SMB5 charger ("schg gen3 lite", SPMI peripherals 0x10..0x16) and
  the QG fuel gauge (0x48 plus SDAM 0xb1). The PM6125 is not involved.
- There is **no ADSP battery manager** on doha. The downstream DT has no
  `pmic_glink`, `battery_charger` or battmgr node (grep over `trinket*.dtsi`
  and `sm6150*.dtsi` finds nothing), so mainline `qcom_battmgr.c` (ADSP glink,
  sc8280xp/x1e/sm8550 class) does not apply.
- Mainline today: the charger driver `drivers/power/supply/qcom_smbx.c` is
  **SMB2 only** (`pmi8998`, `pm660`, match table at lines 1100-1103). The SMB5
  patch that would add pm8150b/pm7250b is still pending upstream (see Lore).
  Nothing in mainline drives the PMI632 charger block or QG.
- Mainline does carry PMI632 for: `pmi632.dtsi` (typec, usb vbus regulator,
  temp-alarm, ADC5 plus ADC-TM5, PBS, SDAM, GPIO, LPG, vibrator), the
  `qcom,pmi632-typec` compatible in `qcom_pmic_typec.c`, and ginkgo wires them
  up. doha's DT includes none of the charger parts yet.
- Without these drivers: the phone boots mainline with no battery level and
  the charger runs on its power-on defaults (see Safety).
- The downstream QG driver is ~4.7k lines plus ~2k lines of support, built on
  Qualcomm's votable framework. A mainline-quality QG driver does not exist
  anywhere; the closest upstream work is a gen3 FG RFC for PMI8998, which is a
  different block.
- Fastest useful path: (1) add `qcom,pmi632-charger` to `qcom_smbx.c` after
  the SMB5 patch lands, using the PMI632 typec/vbus blocks that already exist;
  (2) a small "voltage-based" gauge (VBAT from QG's own ADC plus an OCV table
  from the battery profile) as a first percentage; (3) full QG later.
- Effort: charger 1-2 weeks of focused work once SMB5 support is in hand;
  voltage-only gauge a few days; full QG port 3-6 weeks.
- Motorola-specific: a 4.6k-line `qpnp-smbcharger-mmi` wrapper driver, with
  temperature zones, a charging limit and hvdcp tweaks. We do not need it for
  safe charging but we must carry its temperature-zone limits over.

## What mainline covers today

### Charger: `drivers/power/supply/qcom_smbx.c`

- 1120 lines, author Casey Connolly (Linaro), header says "switch-mode battery
  charger and boost hardware found in pmi8998 and related PMICs".
- Match table, `qcom_smbx.c:1100-1103`: `qcom,pmi8998-charger` and
  `qcom,pm660-charger` only. Binding:
  `Documentation/devicetree/bindings/power/supply/qcom,pmi8998-charger.yaml`.
- Register offsets are relative to the single `reg = <0x1000>` node, for
  example `USBIN_CMD_IL` 0x340, `USBIN_CURRENT_LIMIT_CFG` 0x370 (lines 137,
  270). The pmi8998 DT node has four interrupts and two RRADC channels
  (`arch/arm64/boot/dts/qcom/pmi8998.dtsi:12-27`).
- No typec handling inside: it reacts to USBIN plug-in and APSD only. It
  expects a separate typec/extcon provider.

### PMI632 blocks, mainline

`arch/arm64/boot/dts/qcom/pmi632.dtsi` (two PMIC slave IDs, `pmic@2`,
`pmic@3`):

| Block | Node / compatible | Status |
|---|---|---|
| usb vbus regulator | `qcom,pmi632-vbus-reg`, falls back to `qcom,pm8150b-vbus-reg` | in tree |
| typec / pdphy | `qcom,pmi632-typec` (`qcom_pmic_typec.c`, `pmi632_typec_res`) | in tree, unverified on doha |
| temp alarm | `qcom,spmi-temp-alarm` | in tree |
| VADC | `qcom,spmi-adc5`, channels incl. die_temp, usb_in_i, usb_in_v_div_16, chg_temp, bat_id (lines 84-147) | in tree |
| ADC-TM | `qcom,spmi-adc-tm5` | in tree |
| PBS, SDAM | `qcom,pmi632-pbs`, `qcom,spmi-sdam` (0xb100 etc.) | in tree |
| GPIO | `qcom,pmi632-gpio` | in tree |
| LPG, vibrator | `qcom,pmi632-lpg`, `qcom,pmi632-vib` | in tree |
| charger, QG, BCL, revid | none | **missing** |

Upstream series that added the PMI632 typec bits: Dmitry Baryshkov, January
2024, "pmi632 typec"
(<https://lore.kernel.org/20240113-pmi632-typec-v2-3-182d9aa0a5b3@linaro.org/>,
v3 at <https://patchwork.kernel.org/project/linux-usb/patch/20240130-pmi632-typec-v3-1-b05fe44f0a51@linaro.org>).

Users in mainline: `sm6125-xiaomi-ginkgo-common.dtsi:15,123-152`
(`pmi632_typec` with a `usb-c-connector`, `pmi632_vbus`, `pmi632_vib`). No
mainline board enables a PMI632 charger or gauge. doha's DT
(`sm6125-motorola-doha.dts`) has no battery node today.

### Pending upstream

- **SMB5 in qcom_smbx** (Casey Connolly, 2025-06-19), "power: supply:
  pmi8998 charger improvements and smb5 support", 11 patches. Patch 09/11 is
  "power: supply: qcom_smbx: add smb5 support"; patch 01 adds pm8150b and
  pm7250b to the binding. Per patchew only patches 03, 04 (rename to
  `qcom_smbx`), 10, 02 and 05 had been applied; 01 and 06-09, 11 had no
  applied status. Links:
  <https://patchew.org/linux/20250619-smb2-smb5-support-v1-0-ac5dec51b6e1@linaro.org>,
  <https://lkml.indiana.edu/hypermail/linux/kernel/2506.2/06610.html>.
  Luca Weiss replied on 09/11 that he plans to look at what PMI632 (Fairphone
  3, sdm632, also SMB5) needs
  (<https://lkml.indiana.edu/hypermail/linux/kernel/2506.2/07607.html>). I did
  not find a PMI632 follow-up on lore (one search round, so not proof). Our
  tree (v7.4-rc5) has the rename but not patch 09, so the SMB5 code is not in
  our base and must be taken from that series.
- **PMI8998/PM660 fuel gauge (gen 3 FG)**: David Heidelberg, RFC v1 2025-11-24,
  8 patches, `pmi8998_fg` driver
  (<https://patchew.org/linux/20251124-pmi8998._5Ffuel._5Fgauge-v1-0-dd3791f61478@ixit.cz>,
  <https://lkml.iu.edu/2511.3/01492.html>). It is a different generation (SRAM
  based, sdm835/845/660) and does not cover QG. Useful only as a model for how
  upstream wants a Qualcomm FG to look (power_supply props, battery from
  `monitored-battery`, `charge-full`, `voltage-max-design`).
- QG: I found no mainline series. Downstream trees carry binding text for
  `qcom,pmi632-qg` and `qcom,pm7250b-qg` (e.g. Fairphone kernels on
  gitlab.e.foundation), not upstream. Other QG users: Fairphone 3 (pmi632),
  Fairphone 4/5 (pm7250b/pm7325b with QG-lite), Xiaomi nabu. postmarketOS
  sm6125/sm6115/sdm632 trees: the search found nothing usable for charging;
  ginkgo (sm6125, also PMI632) has no charger or gauge upstream either.
  A repeat search on lore/postmarketOS GitLab for "qpnp-qg" and "pmi632 qg"
  before starting is worthwhile; I did not open lore pages directly.

## Downstream reference (`~/android/doha-kernel`)

### Drivers (`drivers/power/supply/qcom/`)

| File | Lines | Role |
|---|---|---|
| `qpnp-smb5.c` | 3604 | probe, DT parsing, per-PMIC params, hw init |
| `smb5-lib.c` | 7988 | all charger logic (APSD, ICL/FCC/FV votes, AICL, JEITA, typec, OTG) |
| `smb5-reg.h` | | register map (`CHGR_BASE 0x1000`, `DCDC 0x1100`, `BATIF 0x1200`, `USBIN 0x1300`, `DCIN 0x1400`, `TYPEC 0x1500`, `MISC 0x1600`, `MISC_PBS 0x7500`, lines 18-25) |
| `battery.c` | 2123 | parallel charger glue (`qcom,sec-charger-config = <0>` for doha: not used) |
| `step-chg-jeita.c` | 920 | software JEITA/step charging (no tables in doha's DT) |
| `pmic-voter.c` | 869 | the "votable" framework; the whole driver is built on it |
| `schgm-flash.c` | | PMI632 flash (camera LED) interlock |
| `qpnp-qg.c` | 4722 | QG core, power_supply, S2/S3 state machine, FIFO |
| `qg-soc.c` | 601 | SoC smoothing/scaling (`qg_scale_soc`, line 535) |
| `qg-sdam.c` | 319 | persists SoC, OCV and learnt data across reboots in SDAM |
| `qg-battery-profile.c`, `qg-profile-lib.c` | 543, 311 | profile lookup (OCV/SoC/temperature tables, FCC) |
| `qg-util.c` | 464 | VBAT/IBAT/temp helpers, `iio_read_channel_processed` |
| `fg-alg.c` | | capacity learning, cycle counter |

Config: `CONFIG_QPNP_SMB5` and `CONFIG_QPNP_QG` (`Kconfig:64`, `:22`; used in
`arch/arm64/configs/vendor/atoll*_defconfig`). Motorola wrapper:
`drivers/power/qpnp-smbcharger-mmi/qpnp-smbcharger-mmi.c`, 4620 lines.

### How SMB5 treats PMI632 (`qpnp-smb5.c`)

- `case PMI632_SUBTYPE:` at lines 306-322: work-arounds `WEAK_ADAPTER_WA |
  USBIN_OV_WA | CHG_TERMINATION_WA | USBIN_ADC_WA | SKIP_MISC_PBS_IRQ_WA`,
  `use_extcon`, **PD not supported**, **LPD disabled**, ICL cap 3 A
  (`PMI632_MAX_ICL_UA`, line 264).
- PMI632 parameter table `smb5_pmi632_params`, lines 34-: FCC 0-3 A in 50 mA
  steps (reg `CHGR_BASE+0x61`), float voltage 3.6-4.8 V in 10 mV steps
  (`CHGR_BASE+0x70`), USB ICL 0-3 A in 50 mA steps (`USBIN_BASE+0x70`),
  OTG current 0.5-1 A, JEITA CC compensation 0-1.575 A in 25 mA steps
  (`CHGR_BASE+0x92/0x93`).
- PMI632-only init: `schgm_flash_init`, `smblib_rerun_apsd_if_required`
  (line ~2480); connector type from `PMI632_TYPEC_MICRO_USB_MODE_REG` (line
  2438); iterm limit `ITERM_LIMITS_PMI632_MA` (line 2198); no DC input
  peripheral (line 2331).
- Software thermal regulation work-around `SW_THERM_REGULATION_WA` is set for
  PM6150 only, not PMI632; PMI632 relies on hardware JEITA (enabled by
  default, `JEITA_EN_CFG_REG`; `smblib_disable_hw_jeita` at `smb5-lib.c:2687`
  only runs when software JEITA tables exist, and doha provides none).

### DT downstream

- Base nodes: `arch/arm64/boot/dts/qcom/pmi632.dtsi:187-300` (charger:
  `qcom,chgr@1000`, `dcdc@1100`, `batif@1200`, IIO channels usb_in_voltage,
  usb_in_current, chg_temp, die_temp) and `:350-382` (QG: `qgauge@4800`,
  `qg-sdam@b100`, IIO channels batt-therm and batt-id, 5 interrupts).
  Also `bcl@3d00` (battery current limit, thermal sensor; `:384-`, not needed
  at first).
- ADC channels for the battery: `bat_therm`, `bat_therm_30k`, `bat_therm_400k`,
  `bat_id`, `vbat_sns` (`pmi632.dtsi:72-145`). Mainline `pmi632.dtsi`
  lists die_temp, usb_in_i/v, chg_temp and bat_id but I did not confirm a
  `bat_therm` channel; check before relying on it.
- Common Motorola overlay `trinket-moto-common-overlay.dtsi:83-155`:
  - `&pmi632_charger`: `qcom,fcc-max-ua = <3600000>`, `fv-max-uv = <4400000>`,
    `usb-icl-ua = <3000000>`, `charger-temp-max/smb-temp-max = <800>`,
    `auto-recharge-soc = <99>`, `thermal-mitigation = <3600000 2500000 2000000
    1500000 1200000 900000 600000 300000>`, `typec-legacy-rp-icl`,
    `lpd-disable`, `disable-suspend-on-collapse`, `dpdm-supply = <&qusb_phy0>`.
  - `&pmi632_qg`: `qg-iterm-ma = <250>` (doha overrides to 300,
    `trinket-doha-common-overlay.dtsi:44-47`), `vbatt-cutoff-mv = <3200>`,
    `vbatt-empty-mv = <3000>`, `rbat-conn-mohm = <10>`, `qg-use-s7-ocv`,
    `linearize-soc`, `hold-soc-while-full`, capacity learning
    (`cl-*`), S3 thresholds.
  - **Motorola only**: `pmi632_mmi` (`qcom,qpnp-smbcharger-mmi`, lines
    136-150): `qcom,mmi-temp-zones` (degC, mV, FCC mA, taper mA):
    `<0 4200 776 0> <10 4200 1940 776> <15 0 1940 1940> <45 4200 3600 2000>
    <60 4200 1940 0>`, `iterm-ma = 194`, `vfloat-comp-uv = 20000`,
    `force-hvdcp-5v`, charging limit mode (`enable-charging-limit`,
    upper 75 %, lower 60 %, a "demo mode" for retail). doha's own overlay
    has its own zones (`trinket-doha-common-overlay.dtsi:49-54`): the same
    except `<45 4200 3000 2500>`.
- Battery profile: `&mtp_batterydata` in the Moto overlay includes
  `qg-batterydata-kd40-atl-4000mah.dtsi` and
  `qg-batterydata-kd40-scud-4000mah.dtsi` (two cell suppliers, both
  `batt-id-kohm = 0`, 4.4 V max, 3.6 A fast charge, 4000 mAh,
  `battery-beta = 3380`, 10 kohm NTC). Each contains `fcc1/fcc2-temp-lut`,
  `pc-temp-v1-lut` (SoC vs. voltage per temperature, ~12 x 5 table), plus
  rbat/ESR tables. The two cells are told apart by `serialnum` strings rather
  than ID resistor; check `qg_load_battery_profile` (`qpnp-qg.c:2899`) for how
  the match works before reusing the tables. Both profiles are GPL DT data
  that a port can copy.

### What QG actually needs (from `qpnp-qg.c`)

- Registers at `0x4800` (state machine, fifo length, interval, OCV data
  regs `QG_S3_GOOD_OCV_V_DATA0`, `QG_S7_PON_OCV_V_DATA0`, lines 94-102) and an
  SDAM page (`0xb100`) for persistence: SoC, temperature, OCV, ibat, rbat,
  ESR deltas, learned capacity (`qg-sdam.h:20-34`, magic number
  `0x12345678` at `qpnp-qg.c:3312`). QG has **no SRAM** like gen3 FG; the
  "SRAM/ADC reads" are FIFO registers (voltage and current samples) plus
  IIO reads.
- IIO: battery temperature (`qg-util.c:364`) and battery ID
  (`qpnp-qg.c:2873`) from the PMI632 VADC (via `iio_channel_get`, lines
  4480-4489). VBAT and IBAT come from QG's own ADC through the FIFO.
- Interrupts: batt-missing, vbat-low, vbat-empty, fifo-done, good-ocv.
- Data model: profile tables in DT, SoC from OCV plus coulomb counting,
  Qualcomm-specific smoothing (`qg-soc.c`), capacity learning (`fg-alg.c`).
  Charger interaction: QG gets charge status and the charger reads QG's SoC
  for recharge (`auto-recharge-soc = 99`) and step-charging via
  `power_supply` properties between the two drivers.

## Port plan

### Phase 0: no new drivers, safe state (days)

1. Add to `sm6125-motorola-doha.dts`: `pmi632_typec` with `usb-c-connector`
   and `pmi632_vbus`, as ginkgo does (`sm6125-xiaomi-ginkgo-common.dtsi:123-152`).
   This gives USB device mode and OTG on mainline. It does not touch charge
   limits.
2. Do **not** add any charger node. The PMI632 SMB5 powers up with ROM/boot
   defaults (the bootloader already configured it: Motorola ABL charges the
   phone in fastboot). Charging then proceeds on hardware defaults.
3. Keep boot images that do not need the battery; run boot 1 only on a charged
   phone, and note battery state before and after.

### Phase 1: SMB5 charger via qcom_smbx (1-2 weeks)

Base: Casey's series patch 09 ("add smb5 support"). Then PMI632 additions:

- Binding: `qcom,pmi632-charger`; add to `qcom,pmi8998-charger.yaml` (the
  series' patch 01 adds pm8150b and pm7250b).
- Driver: `.compatible = "qcom,pmi632-charger"`, params from downstream
  `smb5_pmi632_params` (FCC 3 A / 50 mA, FV 3.6-4.8 V / 10 mV, ICL 3 A /
  50 mA, JEITA comp 25 mA step), and these register-level differences from the
  SMB2 code in `qcom_smbx.c`:
  - Peripheral map: SMB2 `OTG_BASE 0x1100` is `DCDC_BASE 0x1100` on SMB5,
    plus new `TYPEC_BASE 0x1500` (SMB2 typec lives elsewhere) and `MISC_PBS`
    0x7500; SMB5 has no `CHGR_FREQ_BASE 0x1900`
    (compare `smb5-reg.h:18-25` with `smb-reg.h:18-24`).
  - Same CHGR/USBIN offsets for the main knobs: `CHARGING_ENABLE_CMD` 0x42,
    `FAST_CHARGE_CURRENT_CFG` 0x61, `FLOAT_VOLTAGE_CFG` 0x70,
    `USBIN_CMD_IL` 0x340, `USBIN_CURRENT_LIMIT_CFG` 0x370. SMB5 adds
    `ICL_STATUS`, `AICL_STATUS (DCDC+0x0A)`, the JEITA registers
    (`CHGR+0x92..0x9f`) and APSD result at `USBIN+0x08`.
  - PMI632: ADC via VADC (ADC5) channels instead of pmi8998 RRADC; USB-in
    voltage/current channels are in `pmi632.dtsi` already.
  - PMI632 quirks (workaround flags above) need porting only if observed:
    `USBIN_ADC_WA` and `CHG_TERMINATION_WA` first, `WEAK_ADAPTER_WA` and
    `USBIN_OV_WA` as needed.
  - Skip: DC input, parallel charger, PD, step-charge, flash interlock
    (`schgm-flash`), LPD (disabled on doha), SW thermal work-around.
- Keep the votable concept small: a mainline version should take
  `constant-charge-current-max-microamp`, `voltage-max-design-microvolt` and
  `charge-term-current-microamp` from a `monitored-battery` node (the series
  already honours the last one).
- DT for doha: `charger@1000` node (reg 0x1000, interrupts chg-state-change,
  usbin-plugin, usbin-icl-change, bat-ov at the numbers in `pmi632.dtsi:187-`),
  io-channels from `pmi632_vadc`, `monitored-battery = <&battery>` with
  `constant-charge-current-max-microamp = <1940000>` to start (Moto's mid
  zone) and `voltage-max-design-microvolt = <4400000>` only after the
  safety review below, otherwise 4.35 V or lower.

### Phase 2: first gauge (days to a week)

Option A (recommended first): `simple-battery` plus a small new driver or an
existing generic path that reads VBAT from the PMI632 and maps OCV to a
percentage with a table taken from `pc-temp-v1-lut` (25 degC column, resting
OCV). Gives a rough percentage, wrong under load, fine for "is it charged".
Option B (full): port QG, below.

### Phase 3: QG port (3-6 weeks)

- Write `qcom_qg.c` from scratch against the downstream register docs
  (register names in `qg-reg.h`), not by copying the votable stack. Minimum:
  read PON/good OCV and the FIFO (VBAT, IBAT), compute SoC from OCV tables
  plus coulomb counting, expose `power_supply` capacity, voltage, current,
  temperature, status, health, `charge_full`, persist state in SDAM through
  `nvmem` (mainline already has `qcom,spmi-sdam` at `pmi632.dtsi`).
- Drop: capacity learning, ESR learning, S3 tuning options, debugfs, and the
  battery-profile selection by ID resistor (both doha cells report 0 kohm; the
  two profiles are chosen by what firmware/DT says, check before porting).
- DT binding YAML for `qcom,pmi632-qg`, with profile data as a child
  `qcom,battery-data` node or, preferably, standard `monitored-battery` plus
  OCV tables (`ocv-capacity-table-0`, `ocv-capacity-celsius`), which mainline
  power_supply already parses.
- Interface with the charger: through `monitored-battery` and
  `power_supply` properties, not shared votables.

### Moto-specific behaviour to decide on

- Temperature zones (mmi-temp-zones) are the real safety limits. Port them as
  a software JEITA table in the charger driver, or as a small thermal/cooling
  device. (Corrected in #153: each row's temperature is the zone's upper
  bound, so 15-45 C is the 3 A zone on doha and 45-60 C the 1.94 A one; see
  "Corrections" above.)
- Charging limit 60-75 % and demo mode: retail feature, not needed. A sysfs
  `charge_control_end_threshold` (mainline `power_supply` ABI) is the right
  replacement if wanted; patch 05/11 in Casey's series already allows
  disabling charging.
- `force-hvdcp-5v`: PMI632 hvdcp is in the APSD logic; leave HVDCP off.

## Safety concerns

- **Default charge state.** If no driver runs, the PMIC keeps whatever the
  bootloader programmed. Not necessarily JEITA-compliant for a 4.4 V
  (high-voltage chemistry) 4000 mAh cell; do not assume.
- **Float voltage 4.4 V.** The cell (`max-voltage-uv = 4400000`) is a
  high-voltage Li-ion type. Programming a standard 4.2/4.35 V value is safe;
  programming 4.4 V without the temperature steps above is not. Use 4.2 V
  until zones exist.
- **JEITA.** PMI632 has hardware JEITA (thresholds `CHGR+0x94..`, comp
  `+0x92/93`). Check its reset defaults against the Moto zones (0, 10, 15, 45,
  60 degC) and program them explicitly. A wrong battery NTC read (see
  `battery-beta 3380`, 10 kohm) means no temperature protection: read
  `bat_therm` from VADC and compare with the downstream value before enabling
  charging.
- **Thermal.** Downstream thermal-mitigation table steps FCC from 3.6 A down
  to 0.3 A and limits charger/smb temperature to 80 degC. Mainline has no
  equivalent hook for the charger; initial cap should be 1.5 A and no
  thermal-driven increase. Charger die temp is in the VADC.
- **ICL / USB.** Never program ICL above what the cable and source advertise;
  AICL (rerun every 3 s in the SMB5 series, patch 11) must be on. Type-C Rp
  detect (`typec-legacy-rp-icl`) is relevant for non-PD chargers.
- **Fuel gauge errors** show up as wrong percentage or shutdown at 20 percent.
  Not a hazard by itself, but a gauge-driven recharge threshold must never
  stop the temperature limits.
- **Termination.** `CHG_TERMINATION_WA` exists for PMI632: without it the
  charger may fail to terminate and keep trickling at full. Iterm 194-300 mA
  must be set.
- Variants: XT2019-1 and -2 and other doha units use the same PMIC; the
  battery supplier (ATL or SCUD) is the variable, both profiles share limits.
  Tested on our unit only.

## What could be tested without risk later

(None of this now; no adb or fastboot while the owner has no USB.)

1. Read-only first: with the downstream (stock-kernel) system running, dump
   the PMIC peripherals' registers (charger 0x1000-0x16ff, QG 0x4800, SDAM
   0xb100) over `adb shell` via the SPMI regmap debugfs, with the phone on
   a charger, to capture the real defaults and the JEITA values. (Careful with
   debugfs: reading `/sys/kernel/debug/gpio` rebooted the phone, #132. Use
   regmap debugfs only on named PMIC nodes, one at a time, or read
   registers through a dedicated small test module.)
2. Mainline boot 1 (already built): add typec/vbus only; check
   `/sys/class/typec`, USB gadget works; no charger driver loaded. Watch the
   battery voltage from downstream before and after with a charger plugged.
3. Charger driver with a hard cap (FCC 500 mA, FV 4.2 V, charging off by
   default), enable via sysfs and compare against the downstream readings for
   VBAT, IBAT, USB in. Only on a phone with the display off, powered, and
   within sight; battery temperature logged.
4. Gauge: log VBAT and the downstream QG's SoC (read from the stock kernel)
   against the mainline estimate over one discharge and one charge; no write
   access needed.
5. Unit tests off-device: profile table parsing and OCV-to-SoC interpolation
   as userspace code with the DT tables.

Do not test: float voltage above 4.2 V, ICL above 1.5 A, disabling hardware
JEITA, or any run without a temperature reading.

## Effort estimate

| Piece | Estimate | Depends on |
|---|---|---|
| typec/vbus in doha DT | 0.5 day | boot 1 result |
| SMB5 in qcom_smbx for PMI632 | 1-2 weeks | SMB5 patch (Casey) |
| battery profile as `simple-battery` + OCV tables | 1-2 days | profile data (available) |
| voltage-only gauge | 3-5 days | VADC VBAT |
| full QG driver | 3-6 weeks | register docs from downstream, SDAM nvmem |
| Moto temp zones as software JEITA | 3-5 days | charger driver |
| Upstreaming (binding, review iterations) | weeks to months | maintainer queue |

## Open questions

- How the downstream QG tells the ATL and SCUD cells apart when both profiles
  have `batt-id-kohm = 0` (`qg_load_battery_profile`, `qpnp-qg.c:2899`;
  `df-serialnum` in the overlay).
- ~~Whether mainline `pmi632.dtsi` exposes `bat_therm`~~: it didn't; added
  in #153 (patches 0053, 0056).
- Whether Luca Weiss posted PMI632 SMB5 support after June 2025: none found
  (#153, web search 2026-12-05).
- ~~Whether the PMIC boot defaults are safe~~: what LineageOS and the
  bootloader leave is in the #153 hardware check (charging disabled, float
  4.4 V, 2 A, 500 mA input, JEITA and safety timer on), seen with a full
  battery only.

## Sources

- <https://patchew.org/linux/20250619-smb2-smb5-support-v1-0-ac5dec51b6e1@linaro.org>
- <https://lkml.indiana.edu/hypermail/linux/kernel/2506.2/06610.html>
- <https://lkml.indiana.edu/hypermail/linux/kernel/2506.2/07607.html>
- <https://lore.kernel.org/20240113-pmi632-typec-v2-3-182d9aa0a5b3@linaro.org/>
- <https://patchwork.kernel.org/project/linux-usb/patch/20240130-pmi632-typec-v3-1-b05fe44f0a51@linaro.org>
- <https://patchew.org/linux/20251124-pmi8998._5Ffuel._5Fgauge-v1-0-dd3791f61478@ixit.cz>
- <https://lkml.iu.edu/2511.3/01492.html>
- Downstream: `drivers/power/supply/qcom/`, `drivers/power/qpnp-smbcharger-mmi/`,
  `arch/arm64/boot/dts/qcom/{pmi632,trinket-moto-common-overlay,
  trinket-doha-common-overlay,qg-batterydata-kd40-*}.dtsi`
