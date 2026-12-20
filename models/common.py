"""Shared helpers for NeuralRV model scripts (export, float/int8 eval, C checks, rv32 size)."""
import os
import re
import subprocess
import sys
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
sys.path.insert(0, os.path.join(ROOT, "compiler"))
sys.path.insert(0, os.path.join(ROOT, "compiler", "tests"))

from nrvc import golden, compile_model, qmath  # noqa: E402,F401
from nrvc.quantize import run_float  # noqa: E402
import harness  # noqa: E402

NN = os.path.join(ROOT, "sw", "nrv_nn")
HAL = os.path.join(ROOT, "sw", "hal")
RV_CC = "riscv64-unknown-elf-gcc"
RV_FLAGS = ["-march=rv32im_zicsr", "-mabi=ilp32", "--specs=picolibc.specs", "-O2", "-std=c99",
            "-ffunction-sections", "-fdata-sections"]


def export_onnx(model, shape, path, outs=("out",)):
    import torch
    model.eval()
    torch.onnx.export(model, torch.zeros(1, *shape), path, input_names=["in"], output_names=list(outs),
                      opset_version=13, dynamo=False)


def float_logits(onnx_model, X, names):
    return run_float(onnx_model, X, names)


def int8_eval(Q, X, threshold=None, force_full=True):
    """Run golden on all X. Returns list of golden result dicts."""
    return [golden.run(Q, golden.quantize_input(Q, x), threshold=threshold, force_full=force_full) for x in X]


def c_bitexact(gen_dir, name, Q, xs):
    out = {}
    for npu in (False, True):
        exe = harness.build_host(gen_dir, name, npu=npu)
        ok, tot, msg = harness.check_bitexact(Q, exe, xs)
        out["npu_emul" if npu else "ref"] = (ok, tot)
        if msg:
            print(f"   MISMATCH ({'npu' if npu else 'ref'}): {msg}")
    return out


def _size(objs):
    """Sum .text / .rodata (+.srodata) / .data / .bss sections over objects (rv32)."""
    tot = dict(text=0, rodata=0, data=0, bss=0)
    for o in objs:
        p = subprocess.run(["riscv64-unknown-elf-size", "-A", o], capture_output=True, text=True, check=True)
        for line in p.stdout.splitlines():
            m = re.match(r"^(\.\S+)\s+(\d+)", line)
            if not m:
                continue
            sec, sz = m.group(1), int(m.group(2))
            if sec.startswith(".text"):
                tot["text"] += sz
            elif sec.startswith(".rodata") or sec.startswith(".srodata"):
                tot["rodata"] += sz
            elif sec.startswith(".data") or sec.startswith(".sdata"):
                tot["data"] += sz
            elif sec.startswith(".bss") or sec.startswith(".sbss"):
                tot["bss"] += sz
    return tot


def _section_bytes(obj, prefixes=(".rodata", ".srodata", ".data", ".sdata")):
    """Concatenated contents of the initialised data sections of an rv32 object."""
    p = subprocess.run(["riscv64-unknown-elf-objdump", "-h", obj], capture_output=True, text=True, check=True)
    secs = [l.split()[1] for l in p.stdout.splitlines() if l.strip()[:1].isdigit()]
    blob = b""
    for s in secs:
        if s.startswith(prefixes):
            out = obj + ".sec.bin"
            subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", "--only-section=" + s, obj, out], check=True)
            b = open(out, "rb").read()
            blob += b + b"\0" * ((-len(b)) % 4)
            os.remove(out)
    return blob


def dinit_bytes(objs):
    """IMEM bytes that sdk/tools/nrv_image.py 'dinit' spends to initialise these objects' .rodata/.data
    in the own-core SoC (IMEM is fetch-only, DMEM is filled by li/sw sequences at boot):
    zero word -> sw (4 B); new value -> li (4 or 8 B) + sw (4 B)."""
    tot, last = 0, None
    for o in objs:
        b = _section_bytes(o)
        for i in range(0, len(b), 4):
            w = int.from_bytes(b[i:i + 4], "little", signed=True)
            if w == 0:
                tot += 4
                continue
            if w != last:
                tot += 4 if -2048 <= w < 2048 else 8
                last = w
            tot += 4
    return tot


IMEM_BYTES = DMEM_BYTES = 32 * 1024
RUNTIME_TEXT = 3000    # crt0 + HAL + printf-free main of a typical sdk app (approx.)
STACK_BYTES = 4096     # sdk/ld/neuralrv.ld default __nrv_stack_size


def soc_fit(sz):
    """Does model + nrv_nn fit the own-core SoC (IMEM 32 KiB fetch-only, DMEM 32 KiB)?"""
    m, l = sz["model"], sz["lib"]
    imem = m["text"] + l["text"] + sz["dinit"] + RUNTIME_TEXT
    dmem = m["rodata"] + m["data"] + l["rodata"] + l["data"] + m["bss"] + l["bss"] + STACK_BYTES
    return dict(imem=imem, dmem=dmem, fits=bool(imem <= IMEM_BYTES and dmem <= DMEM_BYTES))


def rv32_build(gen_dir, name, npu=False):
    """Cross-compile model + nrv_nn (+ hal/npu.c) for rv32im and link a tiny ELF. Returns size dict."""
    suf = "_npu" if npu else ""
    objdir = os.path.join(gen_dir, f"rv32{suf}")
    os.makedirs(objdir, exist_ok=True)
    srcs = [os.path.join(gen_dir, f"{name}.c"), os.path.join(NN, "nrv_nn.c")]
    flags = RV_FLAGS + ["-I", gen_dir, "-I", NN]
    if npu:
        flags += ["-DNRV_USE_NPU", "-I", HAL]
        srcs += [os.path.join(NN, "backend_npu_legacy.c"), os.path.join(HAL, "npu.c")]
    objs = []
    for s in srcs:
        o = os.path.join(objdir, os.path.basename(s).replace(".c", ".o"))
        subprocess.run([RV_CC] + flags + ["-c", s, "-o", o], check=True)
        objs.append(o)
    model_only = _size(objs[:1])
    lib = _size(objs[1:])
    # link check with a minimal main (picolibc default crt0/linker script)
    mainc = os.path.join(objdir, "main_link.c")
    U = name.upper()
    with open(mainc, "w") as f:
        f.write(f'#include "{name}.h"\nstatic int8_t in[{U}_INPUT_SIZE], out[{U}_OUTPUT_SIZE];\n'
                f'int main(void) {{ return {name}_run(in, out, 0); }}\n')
    elf = os.path.join(objdir, f"{name}.elf")
    link = subprocess.run([RV_CC] + flags + [mainc] + objs + ["-Wl,--gc-sections", "-o", elf],
                          capture_output=True, text=True)
    res = dict(model=model_only, lib=lib, dinit=dinit_bytes(objs), linked=(link.returncode == 0),
                link_err=link.stderr[-400:] if link.returncode else "")
    res["own_soc"] = soc_fit(res)
    return res
