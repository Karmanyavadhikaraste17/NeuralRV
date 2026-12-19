"""Bit-exact numpy golden model of a QGraph.

This is THE reference: generated C (reference kernels or NPU kernels) and RTL must
produce identical int8 tensors.  All arithmetic is integer (int64 holding int32 values).
"""
import numpy as np
from . import qmath


def quantize_input(Q, x_onnx):
    """Float input in ONNX layout (without batch dim) -> int8 channels-last (H,W,C) int64 array."""
    t = Q.tensors[Q.input]
    x = np.asarray(x_onnx, dtype=np.float64)
    H, W, C = t["shape"]
    if x.ndim == 1:
        x = x.reshape(1, 1, C)
    elif x.ndim == 2:            # (C, L)
        x = x.T.reshape(1, W, C)
    elif x.ndim == 3:            # (C, H, W)
        x = x.transpose(1, 2, 0)
    return qmath.quantize_tensor(x, t["scale"], t["zp"]).reshape(H, W, C)


def _pad(x, pad, val):
    pt, pl, pb, pr = pad
    H, W, C = x.shape
    xp = np.full((H + pt + pb, W + pl + pr, C), val, dtype=np.int64)
    xp[pt:pt + H, pl:pl + W] = x
    return xp


def _windows(xp, kh, kw, sh, sw, dh, dw, OH, OW):
    """-> (OH, OW, kh, kw, C)"""
    C = xp.shape[2]
    out = np.empty((OH, OW, kh, kw, C), dtype=np.int64)
    for i in range(kh):
        for j in range(kw):
            out[:, :, i, j, :] = xp[i * dh: i * dh + sh * (OH - 1) + 1: sh,
                                    j * dw: j * dw + sw * (OW - 1) + 1: sw, :]
    return out


def _requant(acc, op):
    return qmath.requant(acc, op["M0"], op["shift"], op["out_zp"], op["act_min"], op["act_max"])


def run_op(op, env, tensors):
    kind = op["op"]
    x = env[op["inputs"][0]]
    oshape = tensors[op["output"]]["shape"]
    if kind == "fc":
        xv = x.reshape(-1) - op["in_zp"]
        acc = op["W"].reshape(op["W"].shape[0], -1) @ xv + op["bias"]
        return _requant(acc, op).reshape(oshape)
    if kind in ("conv", "dwconv"):
        OH, OW, O = oshape
        xs = _pad(x, op["pad"], op["in_zp"]) - op["in_zp"]
        win = _windows(xs, op["kh"], op["kw"], op["sh"], op["sw"], op["dh"], op["dw"], OH, OW)
        if kind == "conv":
            K = op["kh"] * op["kw"] * x.shape[2]
            acc = win.reshape(OH * OW, K) @ op["W"].reshape(O, K).T + op["bias"]
            acc = acc.reshape(OH, OW, O)
        else:
            Wd = op["W"].transpose(1, 2, 0)  # (kh,kw,C)
            acc = (win * Wd[None, None]).sum(axis=(2, 3)) + op["bias"]
        return _requant(acc, op)
    if kind == "maxpool":
        OH, OW, C = oshape
        xp = _pad(x, op["pad"], -(1 << 20))
        win = _windows(xp, op["kh"], op["kw"], op["sh"], op["sw"], 1, 1, OH, OW)
        return win.max(axis=(2, 3))
    if kind == "avgpool":
        OH, OW, C = oshape
        xp = _pad(x, op["pad"], 0)
        mp = _pad(np.ones_like(x), op["pad"], 0)
        s = _windows(xp, op["kh"], op["kw"], op["sh"], op["sw"], 1, 1, OH, OW).sum(axis=(2, 3))
        cnt = _windows(mp, op["kh"], op["kw"], op["sh"], op["sw"], 1, 1, OH, OW).sum(axis=(2, 3))
        if op.get("cip"):
            cnt = np.full_like(cnt, op["kh"] * op["kw"])
        return np.clip(qmath.round_div_away(s, cnt), -128, 127)
    if kind == "relu":
        return np.clip(x, op["act_min"], op["act_max"])
    if kind == "add":
        b = env[op["inputs"][1]]
        ls = op["left_shift"]
        x1 = (x - op["in1_zp"]) << ls
        x2 = (b - op["in2_zp"]) << ls
        s1 = qmath.mbqm(x1, op["M1"], op["sh1"])
        s2 = qmath.mbqm(x2, op["M2"], op["sh2"])
        raw = qmath.mbqm(s1 + s2, op["Mo"], op["sho"]) + op["out_zp"]
        return np.clip(raw, op["act_min"], op["act_max"])
    if kind == "softmax":
        v = x.reshape(-1)
        d = v.max() - v
        e = op["lut"][d]
        s = e.sum()
        out = (e * 256 + s // 2) // s - 128
        return np.clip(out, -128, 127).reshape(oshape)
    if kind == "argmax":
        return np.array([int(np.argmax(x.reshape(-1)))], dtype=np.int64).reshape(oshape)
    raise NotImplementedError(kind)


def margin_top1(v):
    v = np.asarray(v).reshape(-1)
    top1 = int(np.argmax(v))
    if v.size < 2:
        return 0, top1
    rest = np.delete(v, top1)
    return int(v[top1] - rest.max()), top1


def run(Q, xq, threshold=None, force_full=False, keep_all=False):
    """xq: int8 input (H,W,C). Returns dict(outputs={name: arr}, exited, margin, top1, env?)."""
    env = {Q.input: np.asarray(xq, dtype=np.int64).reshape(Q.tensors[Q.input]["shape"])}
    res = dict(exited=False, margin=None, top1=None)
    thr = None
    if Q.exit is not None:
        thr = Q.exit["threshold"] if threshold is None else threshold
    for i, op in enumerate(Q.ops):
        if Q.exit is not None and i == Q.exit["after"]:
            m, t1 = margin_top1(env[Q.exit["tensor"]])
            res["margin"], res["top1"] = m, t1
            if m >= thr:
                res["exited"] = True
                if not force_full:
                    break
        env[op["output"]] = run_op(op, env, Q.tensors)
    if Q.exit is not None and Q.exit["after"] == len(Q.ops):
        m, t1 = margin_top1(env[Q.exit["tensor"]])
        res["margin"], res["top1"] = m, t1
        res["exited"] = m >= thr
    res["outputs"] = {o: env[o] for o in Q.outputs if o in env}
    if keep_all:
        res["env"] = env
    return res


def final_output(Q, res):
    """The tensor the C model writes to `output` (exit logits if exited, else main logits)."""
    if Q.exit is not None and res["exited"]:
        return res["outputs"][Q.exit["tensor"]]
    return res["outputs"][Q.outputs[0]]
