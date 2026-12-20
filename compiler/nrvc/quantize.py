"""Post-training quantization (TFLite int8 scheme) of the float IR -> quantized graph (QGraph).

* weights: per-output-channel symmetric int8 [-127,127] (or int4 [-7,7] for selected layers)
* activations: per-tensor asymmetric int8 from calibration min/max (0 exactly representable)
* bias: int32 at scale s_in * s_w[c]
* requant: M = s_in*s_w[c]/s_out -> (M0, shift) per output channel (CONTRACTS.md 1)
"""
import copy
import numpy as np
import onnx
from onnx import helper, TensorProto

from . import qmath
from .frontend import load_onnx


class QGraph:
    def __init__(self):
        self.tensors = {}   # name -> dict(shape, scale, zp)
        self.ops = []       # schedule order; dicts
        self.input = None
        self.outputs = []
        self.exit = None    # dict(tensor, threshold, after_op_index) or None
        self.cascade = None  # bit-plane cascade: dict(layers, first, threshold, min_level, skip_level)
        self.name = "model"
        self.notes = []
        self.onnx_input_shape = None
        self.input_perm_note = ""

    def size(self, t):
        H, W, C = self.tensors[t]["shape"]
        return H * W * C


def _ort_session(model):
    import onnxruntime as ort
    so = ort.SessionOptions()
    so.log_severity_level = 3
    so.graph_optimization_level = ort.GraphOptimizationLevel.ORT_DISABLE_ALL
    return ort.InferenceSession(model.SerializeToString(), so, providers=["CPUExecutionProvider"])


def run_float(model, x_batch, names=None):
    """Run the float ONNX model on each sample of x_batch (N, *input_shape without batch).
    Returns dict name -> array (N, ...) for requested names (default: graph outputs)."""
    m = copy.deepcopy(model)
    existing = {o.name for o in m.graph.output}
    if names is None:
        names = [o.name for o in m.graph.output]
    for nm in names:
        if nm not in existing:
            m.graph.output.append(helper.make_tensor_value_info(nm, TensorProto.FLOAT, None))
    sess = _ort_session(m)
    in_name = sess.get_inputs()[0].name
    res = {nm: [] for nm in names}
    for x in x_batch:
        outs = sess.run(names, {in_name: x[None].astype(np.float32)})
        for nm, o in zip(names, outs):
            res[nm].append(o[0])
    return {k: np.stack(v) for k, v in res.items()}


def _schedule(G, exit_tensor):
    if exit_tensor is None:
        return list(G.nodes), None
    prod = {o: n for n in G.nodes for o in n.outputs}
    if exit_tensor not in prod:
        # allow node name
        for n in G.nodes:
            if n.name == exit_tensor:
                exit_tensor = n.outputs[0]
                break
    if exit_tensor not in prod:
        raise ValueError(f"early-exit tensor/node '{exit_tensor}' not found")
    anc = set()
    stack = [prod[exit_tensor]]
    while stack:
        n = stack.pop()
        if n.name in anc:
            continue
        anc.add(n.name)
        for t in n.inputs:
            if t in prod:
                stack.append(prod[t])
    first = [n for n in G.nodes if n.name in anc]
    rest = [n for n in G.nodes if n.name not in anc]
    return first + rest, (exit_tensor, len(first))


def _act_range(qp, lo, hi):
    s, zp = qp
    amin = -128 if not np.isfinite(lo) else max(-128, zp + int(round(lo / s)))
    amax = 127 if not np.isfinite(hi) else min(127, zp + int(round(hi / s)))
    return amin, amax


def _match(n, y, names):
    return n.name in names or y in names


def quantize_model(onnx_path, calib, name="model", int4_layers=(), early_exit=None,
                   input_qparams=None, out_qparams=None, bitplane=None, cascade=None):
    """bitplane: iterable of fc/conv node or output names, or "all" -> weights in [-119,119] stored
    as two 4-bit planes (CONTRACTS.md 5).  cascade: dict(threshold, min_level, skip_level)."""
    """calib: float array (N, *onnx_input_shape[1:]).  Returns (QGraph, float IR graph, onnx model)."""
    G, model = load_onnx(onnx_path)
    int4_layers = set(int4_layers or ())
    bp_set = set() if bitplane in (None, "all") else set(bitplane)
    if bitplane is not None and early_exit:
        raise ValueError("--bitplane cascade and --early-exit cannot be combined")
    exit_tensor = early_exit[0] if early_exit else None
    order, exit_info = _schedule(G, exit_tensor)

    # ---- calibration ----
    names = sorted({o for n in G.nodes for o in n.outputs})
    fl = run_float(model, calib, names)
    ranges = {k: (float(v.min()), float(v.max())) for k, v in fl.items()}
    ranges[G.inputs[0]] = (float(calib.min()), float(calib.max()))

    Q = QGraph()
    Q.name = name
    Q.onnx_input_shape = G.onnx_input_shape
    Q.notes = list(G.notes)
    inp = G.inputs[0]
    Q.input = inp
    qp = {}
    qp[inp] = input_qparams if input_qparams else qmath.choose_qparams(*ranges[inp])
    Q.tensors[inp] = dict(shape=G.shapes[inp], scale=qp[inp][0], zp=qp[inp][1])
    out_qparams = out_qparams or {}

    def set_t(t, scale, zp):
        qp[t] = (scale, zp)
        Q.tensors[t] = dict(shape=G.shapes[t], scale=scale, zp=zp)

    for n in order:
        x = n.inputs[0]
        y = n.outputs[0]
        if n.op in ("fc", "conv", "dwconv"):
            s_in, zp_in = qp[x]
            s_out, zp_out = out_qparams.get(y) or qmath.choose_qparams(*ranges[y])
            set_t(y, s_out, zp_out)
            bits = 4 if _match(n, y, int4_layers) else 8
            is_bp = n.op in ("fc", "conv") and bits == 8 and bitplane is not None and \
                (bitplane == "all" or _match(n, y, bp_set))
            Wf = n.attrs["W"]
            Wq, sw = qmath.quantize_weights_per_channel(Wf, bits, qmax=qmath.BP_QMAX if is_bp else None)
            bias = np.clip(np.round(n.attrs["b"] / (s_in * sw)), -(2 ** 31), 2 ** 31 - 1).astype(np.int64)
            M0, sh = qmath.quantize_multiplier_arr(s_in * sw / s_out)
            amin, amax = _act_range((s_out, zp_out), *n.clamp)
            op = dict(op=n.op, name=n.name, inputs=[x], output=y, W=Wq, wbits=bits, bias=bias,
                      M0=M0, shift=sh, in_zp=zp_in, out_zp=zp_out, act_min=amin, act_max=amax,
                      w_scale=sw, bitplane=bool(is_bp))
            if n.op != "fc":
                for k in ("kh", "kw", "sh", "sw", "dh", "dw", "pad", "is1d"):
                    op[k] = n.attrs[k]
            Q.ops.append(op)
        elif n.op == "add":
            a, b = n.inputs
            (s1, z1), (s2, z2) = qp[a], qp[b]
            s_out, zp_out = out_qparams.get(y) or qmath.choose_qparams(*ranges[y])
            set_t(y, s_out, zp_out)
            left_shift = 20
            twice_max = 2 * max(s1, s2)
            m1, sh1 = qmath.quantize_multiplier(s1 / twice_max)
            m2, sh2 = qmath.quantize_multiplier(s2 / twice_max)
            mo, sho = qmath.quantize_multiplier(twice_max / ((1 << left_shift) * s_out))
            amin, amax = _act_range((s_out, zp_out), *n.clamp)
            Q.ops.append(dict(op="add", name=n.name, inputs=[a, b], output=y, left_shift=left_shift,
                              in1_zp=z1, in2_zp=z2, M1=m1, sh1=sh1, M2=m2, sh2=sh2, Mo=mo, sho=sho,
                              out_zp=zp_out, act_min=amin, act_max=amax))
        elif n.op in ("maxpool", "avgpool"):
            set_t(y, *qp[x])
            op = dict(op=n.op, name=n.name, inputs=[x], output=y)
            for k in ("kh", "kw", "sh", "sw", "pad", "cip"):
                op[k] = n.attrs[k]
            Q.ops.append(op)
        elif n.op == "relu":
            set_t(y, *qp[x])
            amin, amax = _act_range(qp[x], *n.clamp)
            Q.ops.append(dict(op="relu", name=n.name, inputs=[x], output=y, act_min=amin, act_max=amax))
        elif n.op == "softmax":
            s_in, _ = qp[x]
            set_t(y, 1.0 / 256.0, -128)
            d = np.arange(256)
            lut = np.round(np.exp(-d * s_in) * 65536.0).astype(np.int64)
            Q.ops.append(dict(op="softmax", name=n.name, inputs=[x], output=y, lut=lut))
        elif n.op == "argmax":
            set_t(y, 1.0, 0)
            Q.ops.append(dict(op="argmax", name=n.name, inputs=[x], output=y))
        else:
            raise NotImplementedError(n.op)

    Q.outputs = list(G.outputs)
    Q.cascade = None
    if bitplane is not None:
        bp_idx = [i for i, op in enumerate(Q.ops) if op.get("bitplane")]
        if not bp_idx:
            raise ValueError(f"--bitplane {bitplane}: no matching fc/conv layer")
        if bitplane != "all":
            found = {Q.ops[i]["name"] for i in bp_idx} | {Q.ops[i]["output"] for i in bp_idx}
            missing = bp_set - found
            if missing:
                raise ValueError(f"--bitplane: layers not found or not fc/conv int8: {sorted(missing)}")
        cc = dict(threshold=8, min_level=1, skip_level=0)
        cc.update(cascade or {})
        Q.cascade = dict(layers=bp_idx, first=bp_idx[0], **cc)
    if exit_info is not None:
        et, idx = exit_info
        thr = int(early_exit[1])
        Q.exit = dict(tensor=et, threshold=thr, after=idx)
        # main output is the non-exit graph output
        mains = [o for o in Q.outputs if o != et]
        Q.outputs = mains[:1] + [et]
    return Q, G, model
