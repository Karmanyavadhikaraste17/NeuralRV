#!/usr/bin/env python3
"""Build and run sw/nrv_sys host verification + optional RISC-V compile check."""
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
NRV_SYS = os.path.join(ROOT, "sw", "nrv_sys")
NRV_NN = os.path.join(ROOT, "sw", "nrv_nn")


def find_host_cc():
    cc = shutil.which("gcc")
    if cc:
        return cc
    alt = r"C:\altera_lite\24.1std\questa_fse\gcc-7.4.0-mingw64vc16\bin\gcc.exe"
    if os.path.isfile(alt):
        return alt
    alt2 = r"C:\intelFPGA_lite\24.1std\questa_fse\gcc-7.4.0-mingw64vc16\bin\gcc.exe"
    if os.path.isfile(alt2):
        return alt2
    return shutil.which("clang")


def main():
    cc = find_host_cc()
    if not cc:
        print("FAIL: no host C compiler (gcc/clang) found")
        return 1

    d = tempfile.mkdtemp(prefix="nrv_sys_test_")
    exe = os.path.join(d, "test_nrv_sys_host" + (".exe" if os.name == "nt" else ""))
    cmd = [
        cc, "-std=c99", "-O2", "-Wall", "-Wextra", "-Werror", "-Wno-unused-parameter",
        "-I", NRV_SYS, "-I", NRV_NN,
        os.path.join(HERE, "test_nrv_sys_host.c"),
        os.path.join(NRV_SYS, "nrv_sys.c"),
        os.path.join(NRV_SYS, "nrv_sys_nn_bridge.c"),
        os.path.join(NRV_NN, "nrv_nn.c"),
        "-o", exe,
    ]
    subprocess.run(cmd, check=True)
    res = subprocess.run([exe], check=False)
    return res.returncode


if __name__ == "__main__":
    raise SystemExit(main())
