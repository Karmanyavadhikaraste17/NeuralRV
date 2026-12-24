#!/usr/bin/env python3
"""Self-tests of the host tools (no simulator needed). Exit status 0 = all pass.

  * scripts/elf2hex.py --lanes and sdk/tools/flash_jtag.py: DMEM byte-lane files and the
    byte-lane-aware Quartus .hdl.mif updater (rtl/data_mem.v NEURALRV_QUARTUS_BRAM path)
  * tools/energy/ina226_logger.py --selftest and on the stored power_monitor simulation log
  * tools/energy/estimate.py on the stored always_on_vibration simulation logs (FPGA + ASIC YAML)
"""
import shutil
import os, random, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PY = sys.executable
fails = 0


def check(name, ok, detail=""):
    global fails
    print(f"{'PASS' if ok else 'FAIL'}  {name} {detail}")
    fails += not ok


def run(args):
    r = subprocess.run([PY] + [str(a) for a in args], capture_output=True, text=True)
    return r.returncode, r.stdout + r.stderr


tmp = Path(tempfile.mkdtemp(prefix="nrv_tools_"))
rnd = random.Random(3)
# ---- elf2hex lanes
img = bytes(rnd.getrandbits(8) for _ in range(256))
(tmp / "a.bin").write_bytes(img)
rc, out = run([ROOT / "scripts" / "elf2hex.py", tmp / "a.bin", tmp / "a.hex", "--words", "128", "--lanes"])
lanes = [(tmp / f"a.hex.lane{k}").read_text().split() for k in range(4)]
ok = rc == 0 and all(len(l) == 128 for l in lanes) and all(int(lanes[k][i], 16) == img[4 * i + k] for k in range(4) for i in range(64))
check("elf2hex --lanes", ok)
# ---- flash_jtag MIF updater
sys.path.insert(0, str(ROOT / "sdk" / "tools"))
import flash_jtag as fj  # noqa: E402
old = [rnd.getrandbits(32) for _ in range(64)]
new = [rnd.getrandbits(32) for _ in range(64)]
(tmp / "new.hex").write_text("".join(f"{w:08x}\n" for w in new))
for k in range(4):
    fj.write_mif(tmp / f"proj.ram{k}_data_mem_1.hdl.mif", [(w >> 8 * k) & 0xFF for w in old], 8, 64)
fj.write_mif(tmp / "proj.ram_mem_lane2_x.hdl.mif", [0] * 64, 8, 64)
fj.write_mif(tmp / "proj.imem_0.hdl.mif", old, 32, 64)
ok = True
for k in range(4):
    fj.hex_to_mif(tmp / "new.hex", tmp / f"proj.ram{k}_data_mem_1.hdl.mif", None, old)
    v = fj.mif_values(tmp / f"proj.ram{k}_data_mem_1.hdl.mif")
    ok &= all(v[i] == (new[i] >> 8 * k) & 0xFF for i in range(64))
fj.hex_to_mif(tmp / "new.hex", tmp / "proj.ram_mem_lane2_x.hdl.mif", None, None)
ok &= fj.mif_values(tmp / "proj.ram_mem_lane2_x.hdl.mif")[7] == (new[7] >> 16) & 0xFF
fj.hex_to_mif(tmp / "new.hex", tmp / "proj.imem_0.hdl.mif", None, old)
ok &= fj.mif_values(tmp / "proj.imem_0.hdl.mif")[9] == new[9]
check("flash_jtag byte-lane MIF update", ok)
# ---- energy tools
E = ROOT / "tools" / "energy"
rc, out = run([E / "ina226_logger.py", "--selftest"])
check("ina226_logger --selftest", rc == 0 and "SELFTEST PASSED" in out)
rc, out = run([E / "ina226_logger.py", "--file", E / "examples" / "sim_power_monitor.log"])
check("ina226_logger on sim log", rc == 0 and "events 4/4" in out, out.splitlines()[-2] if out else "")
if shutil.which("g++"):
    rc, out = run([E / "ina226_meter" / "host_test" / "test_meter.py"])
    check("ina226_meter sketch on a mock board, read by the logger", rc == 0 and "METER HOST TEST PASSED" in out)
for y in ("power_fpga_de2115.yaml", "power_asic_sky130.yaml"):
    for lg in ("sim_always_on_cascade.log", "sim_always_on_cascade_vmm.log"):
        rc, out = run([E / "estimate.py", "--power", E / y, "--from-log", E / "examples" / lg])
        check(f"estimate.py {y} {lg}", rc == 0 and "per inference" in out)
print("tools:", "ALL PASSED" if not fails else f"{fails} FAILED")
sys.exit(fails)
