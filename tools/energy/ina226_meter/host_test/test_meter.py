#!/usr/bin/env python3
"""Compile the meter sketch against a mock board, feed its output to ina226_logger, check the energy.
Load in the mock: idle 2.4 W, busy 3.0 W. Before the program starts, the marker floats high for 1.5 s like during
FPGA configuration, and must not count as an event."""
import json
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
fails = 0
with tempfile.TemporaryDirectory() as d:
    main = os.path.join(d, "main.cpp")
    open(main, "w").write('#include "%s"\nint main() { setup(); while (mock_us < 9000000) loop(); return 0; }\n'
                          % os.path.join(HERE, "..", "ina226_meter.ino").replace("\\", "/"))
    for ms in (137, 60):                                # array and short events
        exe, log, out = (os.path.join(d, n) for n in ("meter", "log.csv", "r.json"))
        subprocess.run(["g++", "-Wall", f"-DEVENT_MS={ms}", "-I", HERE, main, "-o", exe], check=True)
        open(log, "w").write(subprocess.run([exe], capture_output=True, text=True, check=True, timeout=60).stdout)
        subprocess.run([sys.executable, os.path.join(HERE, "..", "..", "ina226_logger.py"), "--file", log,
                        "--json", out, "--reps", "40"], check=True)
        r = json.load(open(out))
        want = 600.0 * ms                               # uJ above idle
        ok = r["events"] == r["events_used"] == 10 and abs(r["p_idle_mw"] - 2400) < 5 and abs(r["e_inference_net_uj"] / want - 1) < 0.01
        print(f"{'ok' if ok else 'FAIL'}: events of {ms} ms, {r['e_inference_net_uj']:.0f} uJ measured, {want:.0f} uJ true\n")
        fails += not ok
print("METER HOST TEST", "FAILED" if fails else "PASSED")
sys.exit(fails)
