#!/usr/bin/env python3
"""
All host tests of libnrv and nrvcc (no board, no RTL; needs gcc or clang). About one minute.

    python sw/nrv/tests/run_tests.py [--cases N]

 1 fuzz_core   random loop nests on 9 hardware profiles against a bounds-checked model of the array
 2 test_easy   every function of nrv.h, all element types, as C and as C++
 3 nrvcc       kernels of loops.c, as written and as translated, give the same bytes
 4 refusals    loops that nrvcc must not touch, with the reason it has to give
"""
import argparse
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.dirname(HERE)
sys.path.insert(0, LIB)
import nrvcc  # noqa: E402

PRE = "int8_t a[64][64], b[64][64]; int8_t x[64]; int32_t y[64], c[64][64]; int s, i, j, k, n; "
REFUSE = [  # (loop, part of the reason)
    ("for (i = 0; i < 8; i++) { s = 0; while (k < 3) s += x[k] * x[k]; y[i] = s; }", "contains `while`"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) { if (x[k]) s += x[k] * a[i][k]; } y[i] = s; }", "contains `if`"),
    ("for (i = 0; i < 8; i++) y[i] = x[i];", "no sum of products"),
    ("for (i = 0; i < 8; i++) y[i] += x[i] * a[0][i];", "adds to another element"),
    ("for (i = 0; i < 8; i++) for (k = 0; k < 8; k++) y[i + k] += x[i] * a[0][k];", "nrv_convolve"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += x[(i + k) % 9] * a[i][k]; y[i] = s; }", "wraps around"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += x[i * k] * a[i][k]; y[i] = s; }", "multiplies two loop variables"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += (x[k] - 3) * a[i][k]; y[i] = s; }", "multiply out"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += x[k] * a[i][k] * n; y[i] = s; }", "more than two factors"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += (uint8_t)x[k] * a[i][k]; y[i] = s; }", "converted to uint8_t"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += x[k]; y[i] = s; }", "not a product"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += *p++ * x[k]; y[i] = s; }", "moves a pointer"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += x[y[k]] * a[i][k]; y[i] = s; }", "not linear"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += x[k + n] * a[i][k]; y[i] = s; n++; }", "changes inside the loop"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += x[k] * a[i][k]; x[i] = s; }", "also uses it as a factor"),
    ("for (i = 0; i < n; i++) { s = 0; for (k = 0; k < 9; k++) s += x[k] * a[i][k]; y[i] = s; n = s; }", "changes inside the nest"),
    ("for (i = 0; i < 8; i++) { s = 0; for (k = 0; k < 9; k++) s += x[k] * a[i][k]; y[i] = s; if (s > 9) break; }", "contains `if`"),
    ("for (i = 0; i < f(3); i++) { s = 0; for (k = 0; k < 9; k++) s += x[k] * a[i][k]; y[i] = s; }", "calls a function"),
    ("for (i = 1; i < 64; i *= 2) { s = 0; for (k = 0; k < 9; k++) s += x[k] * a[i][k]; y[i] = s; }", "how much `i` changes"),
    ("for (i = 0; i < 8; i++) { s = 0;\n#if 1\n for (k = 0; k < 9; k++) s += x[k] * a[i][k];\n#endif\n y[i] = s; }", "preprocessor line"),
    ("for (i = 0; i < 8; i--) { s = 0; for (k = 0; k < 9; k++) s += x[k] * a[i][k]; y[i] = s; }", "counts away"),
]


def refusals():
    bad = 0
    for code, reason in REFUSE:
        out, report, done, refused = nrvcc.translate(PRE + "\n#pragma nrv\n" + code + "\n", "t.c")
        ok = done == 0 and refused == 1 and len(report) == 1 and reason in report[0]
        if not ok:
            bad += 1
            print("FAIL  %s\n      expected: %s\n      got:      %s" % (code, reason, report))
    print("%s refusals: %d loops left alone with the right reason" % ("FAIL" if bad else "PASS", len(REFUSE) - bad))
    return bad


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cases", type=int, default=2500, help="random nests per hardware profile")
    n = ap.parse_args().cases
    bad = refusals()
    cc = next((c for c in (os.environ.get("HOSTCC"), "gcc", "clang") if c and shutil.which(c)), None)
    if cc is None:
        print("SKIP the other tests: no host C compiler (gcc or clang)")
        return bad
    cxx = {"gcc": "g++", "clang": "clang++"}.get(cc, "g++")
    tmp = tempfile.mkdtemp(prefix="nrv_")
    exe = os.path.join(tmp, "t.exe")
    lib = [os.path.join(LIB, f) for f in ("nrv_core.c", "nrv_hw.c", "nrv.c", "nrv_loops.c")]
    warn = ["-g", "-O1", "-Wall", "-Wextra", "-Wno-unknown-pragmas", "-Wno-maybe-uninitialized", "-I", LIB, "-I", HERE]
    probe = os.path.join(tmp, "p.c")
    open(probe, "w").write("int main(void) { return 0; }\n")
    san = ["-fsanitize=address,undefined", "-fno-sanitize-recover=undefined"]
    if subprocess.run([cc] + san + [probe, "-o", exe], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
        san = []                                            # e.g. MinGW has no sanitizers
        print("note: no address sanitizer here, memory errors are only caught by the hardware model")

    def step(name, cmds, args=(), want="PASSED"):
        for c in cmds:
            r = subprocess.run(c, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
            if r.returncode:
                print("FAIL  %s does not compile\n%s" % (name, r.stdout))
                return 1
            if "warning" in r.stdout:
                print(r.stdout)
        r = subprocess.run([exe] + [str(x) for x in args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
        lines = r.stdout.strip().split("\n")
        ok = r.returncode == 0 and want in lines[-1]
        print("%s %s: %s" % ("PASS" if ok else "FAIL", name, lines[-1] if ok else "\n" + r.stdout))
        return not ok

    try:
        t = lambda f: os.path.join(HERE, f)                 # noqa: E731
        o = lambda f: os.path.join(tmp, f)                  # noqa: E731
        bad += step("fuzz_core", [[cc] + san + warn + [t("fuzz_core.c")] + lib + ["-o", exe]], [n])
        bad += step("test_easy (C)", [[cc] + san + warn + [t("test_easy.c")] + lib + ["-lm", "-o", exe]])
        objs = [o(os.path.basename(f) + ".o") for f in lib]
        if shutil.which(cxx):
            bad += step("test_easy (C++)", [[cc] + warn + ["-c", f, "-o", ob] for f, ob in zip(lib, objs)] +
                        [[cxx, "-std=c++11"] + warn + ["-x", "c++", t("test_easy.c"), "-x", "none"] + objs + ["-lm", "-o", exe]])
        src = open(t("loops.c"), encoding="utf-8").read()
        for auto in (False, True):                          # marked loops; then --auto on the same file without marks
            text = src.replace("#pragma nrv", "/* no mark */") if auto else src
            out, report, done, refused = nrvcc.translate(text, t("loops.c"), auto)
            open(o("loops_nrv.c"), "w").write(out)
            if refused:
                bad += 1
                print("FAIL  nrvcc refused a loop of loops.c:\n" + "\n".join(report))
            bad += step("nrvcc%s (%d nests of loops.c)" % (" --auto" if auto else "", done), [
                [cc] + san + warn + ["-c", t("loops.c"), "-o", o("lc.o")],
                [cc] + san + warn + ["-DTRANSLATED", "-c", o("loops_nrv.c"), "-o", o("ln.o")],
                [cc] + san + warn + [t("test_loops.c"), o("lc.o"), o("ln.o")] + lib + ["-o", exe]])
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("LIBNRV HOST TESTS " + ("FAILED" if bad else "PASSED"))
    return bad


if __name__ == "__main__":
    sys.exit(main())
