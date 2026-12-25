#!/usr/bin/env python3
"""Compare every generated or copied file in the repository with its source, without changing anything.

    python3 scripts/check_generated.py        exit status 1 and one STALE line per file that differs
Checked: both Arduino cores and the NRV library, the AXI interconnect, the ASIC copies of the NPU RTL.
"""
import filecmp
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PLAT = "arduino/hardware/neuralrv/rv32"
stale = []


def compare(fresh, old, how):
    names = {p.relative_to(fresh) for p in fresh.rglob("*") if p.is_file()} | {p.relative_to(old) for p in old.rglob("*") if p.is_file()}
    for n in sorted(names):
        a, b = fresh / n, old / n
        if not a.exists() or not b.exists() or a.read_bytes().replace(b"\r\n", b"\n") != b.read_bytes().replace(b"\r\n", b"\n"):
            stale.append(f"{(old / n).relative_to(ROOT)} (run: {how})")


with tempfile.TemporaryDirectory() as t:
    t = Path(t)
    for d in ("sdk", "sw/nrv", "tools", "arduino"):             # the sync scripts work relative to their own place
        shutil.copytree(ROOT / d, t / d, ignore=shutil.ignore_patterns("build", "__pycache__"))
    for script in ("sync_sdk.py", "sync_litex.py"):
        subprocess.run([sys.executable, str(t / "arduino" / script)], check=True, stdout=subprocess.DEVNULL)
    compare(t / PLAT, ROOT / PLAT, "python arduino/sync_sdk.py; python arduino/sync_litex.py")
    subprocess.run([sys.executable, str(ROOT / "scripts" / "gen_axi4_interconnect.py"), str(t / "x.v")], check=True, stdout=subprocess.DEVNULL)
    if (t / "x.v").read_bytes() != (ROOT / "rtl/axi4_interconnect.v").read_bytes():
        stale.append("rtl/axi4_interconnect.v (run: python scripts/gen_axi4_interconnect.py)")

for name in ("nrv_vmm_core.v", "nrv_vmm_row.v", "nrv_requant.v", "nrv_confidence.v"):      # nrv_icg.v differs on purpose
    for d in ("asic/src", "asic/tt_submission/src"):
        if not filecmp.cmp(ROOT / "rtl/npu_v2" / name, ROOT / d / name, shallow=False):
            stale.append(f"{d}/{name} (copy of rtl/npu_v2/{name})")

for s in stale:
    print("STALE", s)
print("generated files:", f"{len(stale)} stale" if stale else "all up to date")
sys.exit(1 if stale else 0)
