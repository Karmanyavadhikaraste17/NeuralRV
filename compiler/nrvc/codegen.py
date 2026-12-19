"""QGraph -> C99 source (<name>.c / <name>.h) that calls only nrv_nn."""
import re
import numpy as np
from . import qmath


def _ident(s):
    s = re.sub(r"[^0-9A-Za-z_]", "_", s)
    return s if not s[0].isdigit() else "_" + s


def _arr(ctype, name, vals, per_line=16, attrs=""):
    vals = [int(v) for v in np.ravel(vals)]
    lines = []
    for i in range(0, len(vals), per_line):
        lines.append("    " + ", ".join(str(v) for v in vals[i:i + per_line]))
    body = ",\n".join(lines) if vals else "    0"
    return f"static const {ctype} {name}[{max(1, len(vals))}]{attrs} = {{\n{body}\n}};\n"


def _flt(x):
    return repr(float(x)) + "f"


def generate(Q, plan, name=None, banner=""):
    name = _ident(name or Q.name)
    U = name.upper()
    offs = plan["offsets"]
    t_in = Q.tensors[Q.input]

    def ptr(t):
        return "input" if t == Q.input else f"(A + {offs[t]})"

    data, code = [], []
    max_k = 0
    for i, op in enumerate(Q.ops):
        p = f"L{i}"
        kind = op["op"]
        x = op["inputs"][0]
        y = op["output"]
        ish, osh = Q.tensors[x]["shape"], Q.tensors[y]["shape"]
        code.append(f"    /* [{i}] {kind} '{op['name']}'  {tuple(ish)} -> {tuple(osh)} */")
        if kind in ("fc", "conv", "dwconv"):
            O = op["W"].shape[0]
            W2 = op["W"].reshape(O, -1)
            K = W2.shape[1]
            if op["wbits"] == 4:
                data.append(_arr("uint8_t", f"{p}_W", qmath.pack_int4(W2), attrs=" NRV_WALIGN"))
            else:
                data.append(_arr("int8_t", f"{p}_W", W2, attrs=" NRV_WALIGN"))
            if kind == "dwconv":
                data.append(_arr("int32_t", f"{p}_B", op["bias"], 8))
            else:
                data.append("#ifndef NRV_USE_NPU\n" + _arr("int32_t", f"{p}_B", op["bias"], 8) + "#endif\n")
            data.append(_arr("int32_t", f"{p}_M0", op["M0"], 8))
            data.append(_arr("int8_t", f"{p}_SH", op["shift"]))
            if kind != "dwconv":
                bnpu = op["bias"] - op["in_zp"] * W2.sum(axis=1)
                data.append("#ifdef NRV_USE_NPU\n" + _arr("int32_t", f"{p}_BNPU", bnpu, 8) + "#endif\n")
                if kind == "conv":
                    max_k = max(max_k, K)
            data.append(f"static const nrv_qp_t {p}_Q = {{ {op['in_zp']}, {op['out_zp']}, {op['act_min']}, "
                        f"{op['act_max']}, {p}_M0, {p}_SH }};\n")
            if kind == "fc":
                code.append("#ifdef NRV_USE_NPU")
                code.append(f"    nrv_fc_s8_npu({ptr(x)}, {K}, {p}_W, {op['wbits']}, {p}_BNPU, {O}, &{p}_Q, {ptr(y)});")
                code.append("#else")
                code.append(f"    nrv_fc_s8({ptr(x)}, {K}, {p}_W, {op['wbits']}, {p}_B, {O}, &{p}_Q, {ptr(y)});")
                code.append("#endif")
            else:
                pt, pl, pb, pr = op["pad"]
                data.append(f"static const nrv_conv_geo_t {p}_G = {{ {ish[0]}, {ish[1]}, {ish[2]}, {osh[0]}, "
                            f"{osh[1]}, {osh[2]}, {op['kh']}, {op['kw']}, {op['sh']}, {op['sw']}, {op['dh']}, "
                            f"{op['dw']}, {pt}, {pl} }};\n")
                if kind == "dwconv":
                    if op["wbits"] != 8:
                        raise NotImplementedError("int4 depthwise")
                    code.append(f"    nrv_dwconv_s8({ptr(x)}, &{p}_G, {p}_W, {p}_B, &{p}_Q, {ptr(y)});")
                else:
                    fn = "nrv_conv1d_s8" if op["is1d"] else "nrv_conv2d_s8"
                    code.append("#ifdef NRV_USE_NPU")
                    code.append(f"    nrv_conv2d_s8_npu({ptr(x)}, &{p}_G, {p}_W, {op['wbits']}, {p}_BNPU, &{p}_Q, "
                                f"{ptr(y)}, nrv_scratch);")
                    code.append("#else")
                    code.append(f"    {fn}({ptr(x)}, &{p}_G, {p}_W, {op['wbits']}, {p}_B, &{p}_Q, {ptr(y)});")
                    code.append("#endif")
        elif kind in ("maxpool", "avgpool"):
            pt, pl, pb, pr = op["pad"]
            data.append(f"static const nrv_pool_geo_t {p}_G = {{ {ish[0]}, {ish[1]}, {ish[2]}, {osh[0]}, {osh[1]}, "
                        f"{op['kh']}, {op['kw']}, {op['sh']}, {op['sw']}, {pt}, {pl}, {op['cip']} }};\n")
            code.append(f"    nrv_{kind}_s8({ptr(x)}, &{p}_G, {ptr(y)});")
        elif kind == "relu":
            n = Q.size(y)
            code.append(f"    nrv_clamp_s8({ptr(x)}, {n}, {op['act_min']}, {op['act_max']}, {ptr(y)});")
        elif kind == "add":
            b = op["inputs"][1]
            data.append(f"static const nrv_add_t {p}_P = {{ {op['in1_zp']}, {op['in2_zp']}, {op['left_shift']}, "
                        f"{op['M1']}, {op['M2']}, {op['Mo']}, {op['sh1']}, {op['sh2']}, {op['sho']}, "
                        f"{op['out_zp']}, {op['act_min']}, {op['act_max']} }};\n")
            code.append(f"    nrv_add_s8({ptr(x)}, {ptr(b)}, {Q.size(y)}, &{p}_P, {ptr(y)});")
        elif kind == "softmax":
            data.append(_arr("int32_t", f"{p}_LUT", op["lut"], 8))
            code.append(f"    nrv_softmax_s8({ptr(x)}, {Q.size(y)}, {p}_LUT, {ptr(y)});")
        elif kind == "argmax":
            code.append(f"    {ptr(y)}[0] = (int8_t)nrv_argmax_s8({ptr(x)}, {Q.size(x)});")
        else:
            raise NotImplementedError(kind)
        if Q.exit is not None and i + 1 == Q.exit["after"]:
            code.append(_exit_block(Q, ptr, U))

    out_t = Q.outputs[0]
    n_out = Q.size(out_t)
    if Q.exit is not None and Q.size(Q.exit["tensor"]) != n_out:
        raise ValueError("early-exit head and main head must have the same number of outputs")
    t_out = Q.tensors[out_t]
    is_argmax = any(op["op"] == "argmax" and op["output"] == out_t for op in Q.ops)
    tail = [f"    for (int i = 0; i < {n_out}; i++) output[i] = {ptr(out_t)}[i];"]
    if is_argmax:
        tail.append("    top1 = output[0];")
    else:
        tail.append(f"    top1 = nrv_argmax_s8(output, {n_out});")
    tail.append("    if (info) { info->exited = 0; info->top1 = top1; }")
    tail.append("    return top1;")

    hdr = f"""/* Generated by nrvc (NeuralRV compiler) - do not edit. {banner}
 * Model '{name}': input {tuple(t_in['shape'])} int8 channels-last (H,W,C), output {n_out} int8.
 * Arena: {plan['arena']} bytes (naive sum {plan['naive']}).
 */
#ifndef NRV_MODEL_{U}_H
#define NRV_MODEL_{U}_H
#include <stdint.h>
#include "nrv_nn.h"

#define {U}_INPUT_H      {t_in['shape'][0]}
#define {U}_INPUT_W      {t_in['shape'][1]}
#define {U}_INPUT_C      {t_in['shape'][2]}
#define {U}_INPUT_SIZE   {Q.size(Q.input)}
#define {U}_INPUT_SCALE  {_flt(t_in['scale'])}   /* q = round(x / scale) + zp */
#define {U}_INPUT_ZP     ({t_in['zp']})
#define {U}_OUTPUT_SIZE  {n_out}
#define {U}_OUTPUT_SCALE {_flt(t_out['scale'])}
#define {U}_OUTPUT_ZP    ({t_out['zp']})
#define {U}_ARENA_SIZE   {plan['arena']}
#define {U}_HAS_EARLY_EXIT {1 if Q.exit is not None else 0}

{"extern int " + name + "_exit_threshold;  /* margin threshold (int8 logit units), runtime tunable */" if Q.exit is not None else ""}

/* Runs the model. input: {U}_INPUT_SIZE int8; output: {U}_OUTPUT_SIZE int8 logits.
 * Returns the top-1 class index. info may be NULL. */
int {name}_run(const int8_t *input, int8_t *output, nrv_exit_info_t *info);

#endif
"""
    src = [f"/* Generated by nrvc (NeuralRV compiler) - do not edit. {banner} */",
           "#include \"nrv_nn.h\"", f"#include \"{name}.h\"", "",
           "#if defined(__GNUC__)", "#define NRV_WALIGN __attribute__((aligned(4)))",
           "#else", "#define NRV_WALIGN", "#endif", ""]
    src.append(f"static int8_t nrv_{name}_arena[{max(4, plan['arena'])}] NRV_WALIGN;")
    if max_k:
        src.append(f"#ifdef NRV_USE_NPU\nstatic int8_t nrv_scratch[{max_k}] NRV_WALIGN;  /* im2col column */\n#endif")
    if Q.exit is not None:
        src.append(f"int {name}_exit_threshold = {Q.exit['threshold']};")
    src.append("")
    src.extend(data)
    src.append(f"int {name}_run(const int8_t *input, int8_t *output, nrv_exit_info_t *info)")
    src.append("{")
    src.append(f"    int8_t *const A = nrv_{name}_arena;")
    src.append("    int top1 = 0;")
    src.append("    (void)A;")
    if Q.exit is not None:
        src.append("    int margin = 0;")
    src.extend(code)
    if Q.exit is not None:
        src.append("    if (info) info->margin = margin;")
    src.extend(tail)
    src.append("}")
    return hdr, finalize("\n".join(src) + "\n", name)


def _exit_block(Q, ptr, U):
    et = Q.exit["tensor"]
    n = Q.size(et)
    name = None
    return (f"    /* ---- early exit (CONTRACTS.md 3): margin = top1 - top2 of int8 exit logits ---- */\n"
            f"    margin = nrv_margin_s8({ptr(et)}, {n}, &top1);\n"
            f"    if (margin >= EXIT_THRESHOLD) {{\n"
            f"        for (int i = 0; i < {n}; i++) output[i] = {ptr(et)}[i];\n"
            f"        if (info) {{ info->exited = 1; info->margin = margin; info->top1 = top1; }}\n"
            f"        return top1;\n"
            f"    }}")


def finalize(src, name):
    return src.replace("EXIT_THRESHOLD", f"{name}_exit_threshold")
