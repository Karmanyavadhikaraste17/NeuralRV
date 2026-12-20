"""Test harness: build generated model C with host gcc (reference or emulated-NPU kernels),
run it on int8 inputs and compare against the numpy golden model bit-exactly."""
import os
import subprocess
import sys
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "compiler"))
NN = os.path.join(ROOT, "sw", "nrv_nn")

from nrvc import golden  # noqa: E402

RUNNER = r"""
#include <stdio.h>
#include <stdlib.h>
#ifdef _WIN32
#include <io.h>
#include <fcntl.h>
#endif
#include "%(name)s.h"
int main(int argc, char **argv) {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#endif
    int n = atoi(argv[1]);
    static int8_t in[%(U)s_INPUT_SIZE], out[%(U)s_OUTPUT_SIZE];
    for (int s = 0; s < n; s++) {
        if (fread(in, 1, sizeof in, stdin) != sizeof in) return 2;
        nrv_exit_info_t info = {0, 0, 0, 0};
        int t = %(name)s_run(in, out, &info);
        fwrite(out, 1, sizeof out, stdout);
        int32_t meta[3] = {t, info.exited, info.margin};
        fwrite(meta, 4, 3, stdout);
    }
    return 0;
}
"""


def build_host(gen_dir, name, npu=False, extra=()):
    runner = os.path.join(gen_dir, f"run_{name}.c")
    with open(runner, "w") as f:
        f.write(RUNNER % dict(name=name, U=name.upper()))
    exe = os.path.join(gen_dir, f"run_{name}{'_npu' if npu else ''}")
    srcs = [runner, os.path.join(gen_dir, f"{name}.c"), os.path.join(NN, "nrv_nn.c")]
    flags = ["-std=c99", "-O2", "-Wall", "-Wextra", "-Werror", "-Wno-unused-parameter",
             "-I", gen_dir, "-I", NN]
    if npu:
        flags += ["-DNRV_USE_NPU", "-I", os.path.join(HERE, "host_npu")]
        srcs += [os.path.join(NN, "backend_npu_legacy.c"), os.path.join(HERE, "host_npu", "npu_emul.c")]
    cmd = ["gcc"] + flags + list(extra) + srcs + ["-o", exe]
    subprocess.run(cmd, check=True)
    return exe


def run_c(exe, Q, xq_list):
    n_in = Q.size(Q.input)
    n_out = Q.size(Q.outputs[0])
    data = b"".join(np.asarray(x, dtype=np.int8).reshape(-1).tobytes() for x in xq_list)
    p = subprocess.run([exe, str(len(xq_list))], input=data, capture_output=True, check=True)
    rec = n_out + 12
    raw = p.stdout
    assert len(raw) == rec * len(xq_list), (len(raw), rec)
    outs = []
    for i in range(len(xq_list)):
        chunk = raw[i * rec:(i + 1) * rec]
        o = np.frombuffer(chunk[:n_out], dtype=np.int8).astype(np.int64)
        meta = np.frombuffer(chunk[n_out:], dtype=np.int32)
        outs.append((o, int(meta[0]), int(meta[1]), int(meta[2])))
    return outs


def check_bitexact(Q, exe, xq_list):
    """Returns (n_pass, n_total, first_failure_msg)."""
    c_res = run_c(exe, Q, xq_list)
    n_ok = 0
    msg = None
    for x, (o, t, ex, m) in zip(xq_list, c_res):
        g = golden.run(Q, x)
        go = golden.final_output(Q, g).reshape(-1)
        ok = np.array_equal(go, o)
        if Q.exit is not None:
            ok = ok and (bool(ex) == g["exited"]) and (m == g["margin"])
        if ok:
            n_ok += 1
        elif msg is None:
            msg = f"golden={go[:16]} c={o[:16]} exit(g={g['exited']},c={ex}) margin(g={g['margin']},c={m})"
    return n_ok, len(xq_list), msg


def random_inputs(Q, n, seed=0, calib=None):
    """Mix of quantized calibration-like samples and fully random int8 tensors."""
    rng = np.random.default_rng(seed)
    shape = Q.tensors[Q.input]["shape"]
    xs = []
    for i in range(n):
        if calib is not None and i % 2 == 0:
            xs.append(golden.quantize_input(Q, calib[rng.integers(len(calib))]))
        else:
            xs.append(rng.integers(-128, 128, size=shape))
    return xs
