#!/usr/bin/env python3
# Build the file tree hexagonrpcd serves to doha's ADSP sensors PD (#87,
# #156). mainline/firmware/stage-firmware.sh calls it for the initramfs.
#
# Usage: make-hexagonrpcd-tree.sh [OUT_DIR]
#        (default OUT_DIR: ~/doha/mainline/hexagonrpcd-tree; it is wiped and
#        rebuilt, so only point it at a directory this script owns)
# Env overrides (inputs are all read only):
#   VENDOR_TREE   LineageOS vendor tree (sns_reg_config, config-doha/)
#   PERSIST_IMG   the phone's persist partition (ext4, .zst ok), read with
#                 debugfs (no mount, no -w); default the test unit's backup
#                 ~/doha/backup-20261110-<test-unit>/partitions/persist.img.zst
#   REGISTRY_TAR  instead of PERSIST_IMG: a tar of persist's sensors/ dir
#   SNS_CONFIG    "empty" (default) serves an empty sensors/config, as the
#                 4.14 LineageOS build does (#132: the config-doha bind
#                 mount is missing there, and sensors work from the persist
#                 registry alone); "doha" serves config-doha/*.json
#   KERNEL_TREE   mainline checkout, only grepped for the soc0 report
#   QUIET=1       print only the summary line (for stage-firmware.sh)
#
# Layout source (fetched 2026-12-01):
#  - README of https://github.com/linux-msm/hexagonrpc ("HexagonFS" table):
#      acdb              /vendor/etc/acdbdata
#      dsp               /vendor/dsp
#      sensors/config    /vendor/etc/sensors/config
#      sensors/registry  /mnt/vendor/persist/sensors/registry/registry
#      sensors/sns_reg.conf /vendor/etc/sensors/sns_reg_config
#      socinfo           /sys/devices/soc0
#    searched from the -R directory (default /usr/share/qcom); convention
#    -R /usr/share/qcom/SOC/VENDOR/DEVICE, i.e. sm6125/Motorola/doha here.
#  - hexagonrpcd/rpcd_builder.c: the same mapping in code. It serves ONLY
#    those six subtrees (read only, virtual). /mnt/vendor/persist/sensors/
#    registry/ exposes only the entry "registry", so files that live next
#    to it in persist (file1, sns_reg_version, ...) are not reachable and
#    are not copied.
#  - The tree's `registry` dir is the INNER persist dir
#    (persist/sensors/registry/registry), as the backup tar stores it.
#  - sns_reg.conf is copied verbatim; its paths are the Android ones the
#    DSP asks for, which rpcd_builder.c maps onto this tree.
import os, re, shutil, subprocess, sys, tarfile, tempfile

HOME = os.path.expanduser("~")
VENDOR = os.environ.get("VENDOR_TREE", HOME + "/android/doha-24.0/vendor/motorola")
SENS_COMMON = VENDOR + "/amogus/proprietary/vendor/etc/sensors"
SENS_DOHA = VENDOR + "/amogus_doha/proprietary/vendor/etc/sensors"
PERSIST = os.environ.get("PERSIST_IMG",
                         HOME + "/doha/backup-20261110-<test-unit>/partitions/persist.img.zst")
TAR = os.environ.get("REGISTRY_TAR") or None
SNS_CONFIG = os.environ.get("SNS_CONFIG", "empty")
QUIET = os.environ.get("QUIET") == "1"
KERNEL = os.environ.get("KERNEL_TREE", HOME + "/android/doha-mainline-kernel")
OUT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1
                      else HOME + "/doha/mainline/hexagonrpcd-tree")

# soc0 values read on the test phone under 4.14 (docs/clean-room/sensors.md:324;
# platform_subtype_id and platform_version: #87, 2026-12-04). Mainline's
# socinfo has only soc_id and revision in sysfs; hexagonrpcd serves the
# DSP's /sys/devices/soc0 from this tree's socinfo/ anyway, never from the
# kernel (rpcd_builder.c), so these files are what the DSP sees (#156).
SOC0_OBSERVED = {"hw_platform": "IDP", "platform_subtype": "Unknown",
                 "platform_subtype_id": "0", "platform_version": "65536",
                 "soc_id": "394", "revision": "1.0"}

def die(msg):
    sys.exit("error: " + msg)

if SNS_CONFIG not in ("empty", "doha"):
    die("SNS_CONFIG must be empty or doha")
for p in (SENS_COMMON + "/sns_reg_config", SENS_DOHA + "/config-doha", TAR or PERSIST):
    if not os.path.exists(p):
        die("missing input " + p)
if os.path.exists(OUT):
    if not os.path.exists(OUT + "/sensors/sns_reg.conf"):
        die(OUT + " exists and is not a tree made by this script; refusing to wipe")
    shutil.rmtree(OUT)

# sensors/sns_reg.conf, sensors/config/
os.makedirs(OUT + "/sensors/config")
shutil.copyfile(SENS_COMMON + "/sns_reg_config", OUT + "/sensors/sns_reg.conf")
n_cfg = 0
if SNS_CONFIG == "doha":
    for f in sorted(os.listdir(SENS_DOHA + "/config-doha")):
        shutil.copyfile(SENS_DOHA + "/config-doha/" + f, OUT + "/sensors/config/" + f)
        n_cfg += 1

# sensors/registry/: the inner persist registry dir
# (persist/sensors/registry/registry). Only its plain files are taken.
os.makedirs(OUT + "/sensors/registry")
PFX = "sensors/registry/registry/"
n_reg = 0
def add_reg(name, data):
    global n_reg
    if "/" in name or name in ("", ".", ".."):
        die("unexpected registry member " + name)
    with open(OUT + "/sensors/registry/" + name, "wb") as o:
        o.write(data)
    n_reg += 1
if TAR:
    with tarfile.open(TAR) as t:
        for m in t.getmembers():
            if m.name.startswith(PFX) and m.isreg():
                add_reg(m.name[len(PFX):], t.extractfile(m).read())
else:
    with tempfile.TemporaryDirectory() as tmp:
        img = PERSIST
        if img.endswith(".zst"):
            img = tmp + "/persist.img"
            subprocess.run(["zstd", "-dqf", "-o", img, PERSIST], check=True)
        # debugfs opens the image read only unless -w is given
        subprocess.run(["debugfs", "-R", "rdump /sensors/registry/registry " + tmp, img],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        d = tmp + "/registry"
        if not os.path.isdir(d):
            die("no /sensors/registry/registry in " + PERSIST)
        for f in sorted(os.listdir(d)):
            if os.path.isfile(d + "/" + f) and not os.path.islink(d + "/" + f):
                add_reg(f, open(d + "/" + f, "rb").read())
if not n_reg:
    die("empty sensor registry")

# socinfo/: shim for /sys/devices/soc0 (mainline lacks some attributes).
os.makedirs(OUT + "/socinfo")
conf = open(OUT + "/sensors/sns_reg.conf").read()
want = re.findall(r"^file=(\w+)=/sys/devices/soc0/(\w+)$", conf, re.M)
missing_shim = []
for key, attr in want:
    if attr in SOC0_OBSERVED:
        with open(OUT + "/socinfo/" + attr, "w") as o:
            o.write(SOC0_OBSERVED[attr] + "\n")
    else:
        missing_shim.append(attr)
if missing_shim:
    die("no soc0 value for " + ", ".join(missing_shim))

# Empty dirs the README lists; fill from firmware if wanted (not needed
# for the sensors PD per SENSORS.md).
os.makedirs(OUT + "/acdb"); os.makedirs(OUT + "/dsp")

# soc0 diff against mainline socinfo.c (read only).
if not QUIET:
    src = open(KERNEL + "/drivers/soc/qcom/socinfo.c").read()
    sysfs = set(re.findall(r"attr\.(\w+)\s*=", src))      # soc_device_attribute
    sysfs |= {"soc_id", "revision", "family", "machine", "serial_number"} & sysfs
    dbg = set(re.findall(r'debugfs_create_\w+\(\s*"(\w+)"', src))
    dbg_name = {"hw_platform": "hardware_platform",
                "platform_subtype": "hardware_platform_subtype",
                "platform_subtype_id": "hardware_platform_subtype",
                "platform_version": "platform_version"}
    print("== soc0 keys sns_reg.conf reads vs mainline socinfo.c ==")
    print("mainline sysfs attrs in /sys/devices/soc0:", ", ".join(sorted(sysfs)))
    lack = []
    for key, attr in want:
        if attr in sysfs:
            st = "ok (sysfs)"
        elif dbg_name.get(attr) in dbg:
            st = "MISSING in sysfs; only debugfs '%s' (numeric, not at soc0)" % dbg_name[attr]
            lack.append(attr)
        else:
            st = "MISSING"; lack.append(attr)
        obs = SOC0_OBSERVED.get(attr, "not recorded")
        print("  %-20s android value: %-12s mainline: %s" % (attr, obs, st))
    m = re.search(r"qcom_board_id\(SM6125\)", src)
    print("SM6125 (id 394) in socinfo soc_id table:", "yes" if m else "NO")
    print("lacking in sysfs:", ", ".join(lack) or "none")
    print("(shim written in tree: socinfo/ has", ", ".join(sorted(os.listdir(OUT + "/socinfo"))) + ";",
          "no value for:", ", ".join(missing_shim) or "none", ")")

# Summary
nf = sum(len(f) for _, _, f in os.walk(OUT))
sz = sum(os.path.getsize(os.path.join(d, x)) for d, _, f in os.walk(OUT) for x in f)
if QUIET:
    print("hexagonrpcd tree: %d files (config %d, registry %d), %d bytes" % (nf, n_cfg, n_reg, sz))
else:
    print("\n== tree %s ==" % OUT)
    print("files: %d (config %d, registry %d), %d bytes" % (nf, n_cfg, n_reg, sz))
    print("run hexagonrpcd with: -R %s -s" % OUT)
