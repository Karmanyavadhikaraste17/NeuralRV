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
        if op.get("cip"):                                       # padding is the number 0 = the zero point
            s = s + (op["kh"] * op["kw"] - cnt) * tensors[op["inputs"][0]]["zp"]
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


# ---------------------------------------------------------------------------
# Bit-plane cascade (CONTRACTS.md 5).  Mirrors the generated C exactly.
# ---------------------------------------------------------------------------
ACT_NONE, ACT_EXIT, ACT_ESCALATE, ACT_ACCEPT_CHEAP, ACT_SKIP = 0, 1, 2, 3, 4
ACT_NAMES = {0: "NONE", 1: "EXIT", 2: "ESCALATE", 3: "ACCEPT_CHEAP", 4: "SKIP"}


def op_macs(Q, op):
    """Dense MAC count of one op (0 for non-MAC ops)."""
    if op["op"] == "fc":
        return int(op["W"].size)
    if op["op"] in ("conv", "dwconv"):
        H, W, _ = Q.tensors[op["output"]]["shape"]
        return int(H * W * op["W"].size)
    return 0


def bp_planes(op):
    return qmath.bitplane_split(op["W"])


def run_op_cheap(op, env, tensors):
    """Cheap pass of a bit-plane layer: weights 16*hi, same bias / M0 / shift."""
    hi, _ = bp_planes(op)
    op2 = dict(op)
    op2["W"] = 16 * hi
    return run_op(op2, env, tensors)


def _wkind(op):
    return "w4" if op.get("wbits") == 4 else "w8"


def run_cascade(Q, xq, threshold=None, energy_level=None, min_level=None, skip_level=None,
                keep_env=False):
    """Returns dict(action, output (int8 logits returned by C), top1, margin, cheap_output,
    macs={phase: {w8, w4, bp2}}).  'w4' = one 4-bit plane (or an INT4 layer) x int8 act,
    'bp2' = both planes of a bit-plane layer in one pass (== INT8 weights)."""
    C = Q.cascade
    assert C is not None, "model has no bit-plane cascade"
    thr = C["threshold"] if threshold is None else threshold
    lvl = (1 << 30) if energy_level is None else energy_level
    mn = C["min_level"] if min_level is None else min_level
    sk = C["skip_level"] if skip_level is None else skip_level
    bp = set(C["layers"])
    f0 = C["first"]
    macs = dict(cheap=dict(w8=0, w4=0, bp2=0), esc=dict(w8=0, w4=0, bp2=0))
    res = dict(action=ACT_SKIP, output=None, top1=-1, margin=0, cheap_output=None, macs=macs)
    if lvl < sk:
        return res
    env = {Q.input: np.asarray(xq, dtype=np.int64).reshape(Q.tensors[Q.input]["shape"])}
    for i, op in enumerate(Q.ops):
        m = op_macs(Q, op)
        if i in bp:
            env[op["output"]] = run_op_cheap(op, env, Q.tensors)
            macs["cheap"]["w4"] += m
        else:
            env[op["output"]] = run_op(op, env, Q.tensors)
            macs["cheap"][_wkind(op)] += m
    out_t = Q.outputs[0]
    cheap = env[out_t].reshape(-1).copy()
    res["cheap_output"] = cheap
    margin, top1 = margin_top1(cheap)
    res["margin"], res["top1"] = margin, top1
    if keep_env:
        res["env_cheap"] = dict(env)
    if margin >= thr:
        res["action"], res["output"] = ACT_EXIT, cheap
        return res
    if lvl < mn:
        res["action"], res["output"] = ACT_ACCEPT_CHEAP, cheap
        return res
    for i, op in enumerate(Q.ops):
        if i < f0:
            continue
        m = op_macs(Q, op)
        env[op["output"]] = run_op(op, env, Q.tensors)       # exact INT8 (W == 16*hi + lo)
        if i == f0:
            macs["esc"]["w4"] += m                            # low plane only, hi partial sums reused
        elif i in bp:
            macs["esc"]["bp2"] += m
        else:
            macs["esc"][_wkind(op)] += m
    full = env[out_t].reshape(-1)
    res["action"], res["output"] = ACT_ESCALATE, full
    res["margin"], res["top1"] = margin, int(np.argmax(full))
    if keep_env:
        res["env_full"] = env
    return res


# ---------------------------------------------------------------------------
# Batched golden model (fast evaluation of whole test sets).  Same integer results as
# run(): the inner products use float64 BLAS, which is exact because every partial sum
# is an integer below 2^53 (|acc| < 2^31 for valid int32 models); asserted below.
# ---------------------------------------------------------------------------
def _batch_windows(xp, kh, kw, sh, sw, dh, dw, OH, OW):
    N, _, _, C = xp.shape
    out = np.empty((N, OH, OW, kh, kw, C), dtype=xp.dtype)
    for i in range(kh):
        for j in range(kw):
            out[:, :, :, i, j, :] = xp[:, i * dh: i * dh + sh * (OH - 1) + 1: sh,
                                       j * dw: j * dw + sw * (OW - 1) + 1: sw, :]
    return out


def _bpad(x, pad, val):
    pt, pl, pb, pr = pad
    N, H, W, C = x.shape
    xp = np.full((N, H + pt + pb, W + pl + pr, C), val, dtype=x.dtype)
    xp[:, pt:pt + H, pl:pl + W] = x
    return xp


def _exact_int(a):
    assert np.abs(a).max(initial=0) < 2 ** 31, "accumulator outside int32"
    return np.rint(a).astype(np.int64)


def run_op_batch(op, env, tensors, W_override=None):
    kind = op["op"]
    x = env[op["inputs"][0]]
    N = x.shape[0]
    oshape = tensors[op["output"]]["shape"]
    Wt = op.get("W") if W_override is None else W_override
    if kind == "fc":
        xv = (x.reshape(N, -1) - op["in_zp"]).astype(np.float64)
        acc = _exact_int(xv @ Wt.reshape(Wt.shape[0], -1).T.astype(np.float64)) + op["bias"]
        return _requant(acc, op).reshape((N,) + tuple(oshape))
    if kind in ("conv", "dwconv"):
        OH, OW, O = oshape
        xs = (_bpad(x, op["pad"], op["in_zp"]) - op["in_zp"]).astype(np.float64)
        win = _batch_windows(xs, op["kh"], op["kw"], op["sh"], op["sw"], op["dh"], op["dw"], OH, OW)
        if kind == "conv":
            K = op["kh"] * op["kw"] * x.shape[3]
            acc = _exact_int(win.reshape(N * OH * OW, K) @ Wt.reshape(O, K).T.astype(np.float64))
            acc = acc.reshape(N, OH, OW, O) + op["bias"]
        else:
            Wd = Wt.transpose(1, 2, 0).astype(np.float64)
            acc = _exact_int((win * Wd[None, None, None]).sum(axis=(3, 4))) + op["bias"]
        return _requant(acc, op)
    if kind == "maxpool":
        OH, OW, C = oshape
        xp = _bpad(x, op["pad"], -(1 << 20))
        return _batch_windows(xp, op["kh"], op["kw"], op["sh"], op["sw"], 1, 1, OH, OW).max(axis=(3, 4))
    if kind == "avgpool":
        OH, OW, C = oshape
        xp = _bpad(x, op["pad"], 0)
        mp = _bpad(np.ones_like(x), op["pad"], 0)
        s = _batch_windows(xp, op["kh"], op["kw"], op["sh"], op["sw"], 1, 1, OH, OW).sum(axis=(3, 4))
        cnt = _batch_windows(mp, op["kh"], op["kw"], op["sh"], op["sw"], 1, 1, OH, OW).sum(axis=(3, 4))
        if op.get("cip"):                                       # padding is the number 0 = the zero point
            s = s + (op["kh"] * op["kw"] - cnt) * tensors[op["inputs"][0]]["zp"]
            cnt = np.full_like(cnt, op["kh"] * op["kw"])
        return np.clip(qmath.round_div_away(s, cnt), -128, 127)
    if kind == "relu":
        return np.clip(x, op["act_min"], op["act_max"])
    if kind == "add":
        b = env[op["inputs"][1]]
        ls = op["left_shift"]
        s1 = qmath.mbqm((x - op["in1_zp"]) << ls, op["M1"], op["sh1"])
        s2 = qmath.mbqm((b - op["in2_zp"]) << ls, op["M2"], op["sh2"])
        return np.clip(qmath.mbqm(s1 + s2, op["Mo"], op["sho"]) + op["out_zp"], op["act_min"], op["act_max"])
    if kind == "softmax":
        v = x.reshape(N, -1)
        e = op["lut"][v.max(axis=1, keepdims=True) - v]
        s = e.sum(axis=1, keepdims=True)
        return np.clip((e * 256 + s // 2) // s - 128, -128, 127).reshape((N,) + tuple(oshape))
    if kind == "argmax":
        return np.argmax(x.reshape(N, -1), axis=1).astype(np.int64).reshape((N,) + tuple(oshape))
    raise NotImplementedError(kind)


def quantize_input_batch(Q, X):
    """Float inputs (N, *onnx_shape_without_batch) -> int8 (N,H,W,C)."""
    return np.stack([quantize_input(Q, x) for x in X]) if len(X) else np.zeros((0,) + tuple(Q.tensors[Q.input]["shape"]), np.int64)


def run_batch(Q, Xq, cheap_layers=(), keep=False, start_env=None, start_op=0):
    """Plain (no exit/cascade control) batched forward pass.  cheap_layers: op indices run with
    16*hi weights (bit-plane cheap pass).  Returns dict tensor -> (N, H, W, C) int64."""
    env = dict(start_env) if start_env is not None else {Q.input: np.asarray(Xq, dtype=np.int64)}
    cheap_layers = set(cheap_layers)
    for i, op in enumerate(Q.ops):
        if i < start_op:
            continue
        Wo = 16 * qmath.bitplane_split(op["W"])[0] if i in cheap_layers else None
        env[op["output"]] = run_op_batch(op, env, Q.tensors, W_override=Wo)
    return env if keep else {o: env[o] for o in Q.outputs if o in env}
