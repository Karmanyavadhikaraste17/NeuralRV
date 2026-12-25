"""ONNX (float, batch=1) -> NeuralRV float IR.

IR conventions
--------------
* Every activation tensor is channels-last (H, W, C).  ONNX [1,C,L] -> (1, L, C);
  [1,C,H,W] -> (H, W, C); [1,N] -> (1, 1, N).
* Weights: fc  W[O][K];  conv W[O][kh][kw][C];  dwconv W[C][kh][kw] (depth multiplier 1).
* Activation functions (Relu, Relu6/Clip) are fused into the producer as a float
  (lo, hi) clamp which later becomes the int8 act_min/act_max.
"""
import numpy as np
import onnx
from onnx import numpy_helper, shape_inference


class Node:
    def __init__(self, op, name, inputs, outputs, **attrs):
        self.op = op
        self.name = name
        self.inputs = list(inputs)
        self.outputs = list(outputs)
        self.attrs = attrs
        self.clamp = (-np.inf, np.inf)  # fused activation range (float)

    def __repr__(self):
        return f"Node({self.op} {self.name}: {self.inputs}->{self.outputs})"


class Graph:
    def __init__(self):
        self.nodes = []
        self.shapes = {}      # tensor -> (H,W,C)
        self.perm = {}        # tensor -> flat permutation (ONNX index -> memory index) or None
        self.inputs = []
        self.outputs = []
        self.onnx_input_shape = None
        self.notes = []

    def consumers(self, t):
        return [n for n in self.nodes if t in n.inputs]

    def producer(self, t):
        for n in self.nodes:
            if t in n.outputs:
                return n
        return None


def _attr(node, name, default=None):
    for a in node.attribute:
        if a.name == name:
            return onnx.helper.get_attribute_value(a)
    return default


def _cl_shape(onnx_shape):
    s = [int(d) for d in onnx_shape]
    if len(s) == 0:
        return (1, 1, 1)
    if s[0] != 1:
        raise NotImplementedError(f"batch must be 1, got shape {s}")
    if len(s) == 2:
        return (1, 1, s[1])
    if len(s) == 3:
        return (1, s[2], s[1])
    if len(s) == 4:
        return (s[2], s[3], s[1])
    raise NotImplementedError(f"unsupported rank {len(s)}")


def _pads(node, nd, in_hw, k, stride, dil):
    pads = _attr(node, "pads", None)
    auto = _attr(node, "auto_pad", b"NOTSET")
    if isinstance(auto, bytes):
        auto = auto.decode()
    if pads is None:
        pads = [0] * (2 * nd)
    pads = list(pads)
    if auto in ("SAME_UPPER", "SAME_LOWER"):
        pads = [0] * (2 * nd)
        for i in range(nd):
            out = -(-in_hw[i] // stride[i])
            tot = max(0, (out - 1) * stride[i] + (k[i] - 1) * dil[i] + 1 - in_hw[i])
            a, b = tot // 2, tot - tot // 2
            if auto == "SAME_LOWER":
                a, b = b, a
            pads[i], pads[i + nd] = a, b
    if nd == 1:
        return (0, pads[0], 0, pads[1])  # top,left,bottom,right
    return (pads[0], pads[1], pads[2], pads[3])


def not_after_activation(prod, name, what):
    """An activation is already fused into prod: what follows acts on the clamped value and cannot be folded in front."""
    if tuple(prod.clamp) != (-np.inf, np.inf):
        raise NotImplementedError(f"{name}: {what} after an activation; put it before the activation")


def load_onnx(path):
    model = onnx.load(path)
    try:
        model = shape_inference.infer_shapes(model)
    except Exception:
        pass
    g = model.graph
    inits = {i.name: numpy_helper.to_array(i).astype(np.float64) if numpy_helper.to_array(i).dtype.kind == "f"
             else numpy_helper.to_array(i) for i in g.initializer}
    vshape, dynamic, shape_only = {}, set(), set()
    for vi in list(g.value_info) + list(g.input) + list(g.output):
        tt = vi.type.tensor_type
        if tt.HasField("shape"):
            dims = []
            for d in tt.shape.dim:
                dims.append(d.dim_value if d.HasField("dim_value") else 1)
                if dims[-1] == 1 and not d.HasField("dim_value") and len(dims) > 1:
                    dynamic.add(vi.name)
            vshape[vi.name] = dims

    G = Graph()
    real_inputs = [i for i in g.input if i.name not in inits]
    if len(real_inputs) != 1:
        raise NotImplementedError("exactly one graph input supported")
    inp = real_inputs[0].name
    if inp in dynamic:
        raise NotImplementedError(f"input {inp} has a dynamic size (only the batch size may be): export with fixed shapes")
    G.inputs = [inp]
    G.onnx_input_shape = vshape[inp]
    G.shapes[inp] = _cl_shape(vshape[inp])
    G.perm[inp] = None
    G.outputs = [o.name for o in g.output]
    alias = {}
    n_cons = {}
    for nd in g.node:
        for t in nd.input:
            n_cons[t] = n_cons.get(t, 0) + 1

    def ncons(t):
        """number of ONNX consumers of tensor t (or of any name aliased to it)"""
        return sum(c for nm, c in n_cons.items() if nm == t or A(nm) == t)

    def A(t):
        while t in alias:
            t = alias[t]
        return t

    for i, n in enumerate(g.node):
        name = n.name or f"{n.op_type}_{i}"
        ins = [A(x) for x in n.input]
        outs = list(n.output)
        op = n.op_type
        if op == "Constant":
            inits[outs[0]] = numpy_helper.to_array(_attr(n, "value"))
            continue
        if op in ("Identity", "Dropout"):
            alias[outs[0]] = ins[0]
            continue
        x = ins[0]
        if op in ("Shape",):
            # torch x.view(x.size(0), -1) pattern: shape arithmetic only feeds a Reshape (batch=1)
            inits[outs[0]] = np.array(vshape.get(x, [1, 1]), dtype=np.int64)
            shape_only.add(outs[0])
            continue
        if op in ("Gather", "Unsqueeze", "Concat", "Cast") and all((y in inits) for y in ins if y):
            inits[outs[0]] = np.array([1, -1], dtype=np.int64)
            shape_only.add(outs[0])
            continue
        if op != "Reshape" and any(y in shape_only for y in ins):
            raise NotImplementedError(f"{name}: {op} uses a constant computed by Gather/Concat/Unsqueeze/Cast; fold constants before export")
        in_shape = G.shapes.get(x)
        if op == "Conv":
            W = inits[ins[1]].astype(np.float64)
            b = inits[ins[2]].astype(np.float64) if len(ins) > 2 and ins[2] else np.zeros(W.shape[0])
            nd = W.ndim - 2
            k = list(W.shape[2:])
            stride = list(_attr(n, "strides", [1] * nd))
            dil = list(_attr(n, "dilations", [1] * nd))
            group = _attr(n, "group", 1)
            H, Wd, C = in_shape
            in_hw = [Wd] if nd == 1 else [H, Wd]
            pads = _pads(n, nd, in_hw, k, stride, dil)
            if nd == 1:
                kh, kw, sh, sw, dh, dw = 1, k[0], 1, stride[0], 1, dil[0]
                W4 = W[:, :, None, :]
            else:
                kh, kw = k
                sh, sw = stride
                dh, dw = dil
                W4 = W
            O = W.shape[0]
            oh = (H + pads[0] + pads[2] - dh * (kh - 1) - 1) // sh + 1
            ow = (Wd + pads[1] + pads[3] - dw * (kw - 1) - 1) // sw + 1
            geo = dict(kh=kh, kw=kw, sh=sh, sw=sw, dh=dh, dw=dw, pad=pads, is1d=(nd == 1))
            if group == 1:
                node = Node("conv", name, [x], outs, W=W4.transpose(0, 2, 3, 1).copy(), b=b, **geo)
            elif group == C and O == C and W.shape[1] == 1:
                node = Node("dwconv", name, [x], outs, W=W4[:, 0, :, :].copy(), b=b, **geo)
            else:
                raise NotImplementedError(f"{name}: grouped conv group={group} (only 1 or depthwise)")
            G.nodes.append(node)
            G.shapes[outs[0]] = (oh, ow, O)
        elif op in ("Gemm", "MatMul"):
            if op == "Gemm":
                B = inits[ins[1]].astype(np.float64)
                alpha = _attr(n, "alpha", 1.0)
                beta = _attr(n, "beta", 1.0)
                if _attr(n, "transA", 0):
                    raise NotImplementedError("Gemm transA")
                W = B if _attr(n, "transB", 0) else B.T
                W = W * alpha
                b = (inits[ins[2]].astype(np.float64).ravel() * beta if len(ins) > 2 and ins[2]
                     else np.zeros(W.shape[0]))
                if b.size == 1 and W.shape[0] > 1:
                    b = np.full(W.shape[0], b[0])
            else:
                if ins[1] not in inits:
                    raise NotImplementedError("MatMul with two activation inputs")
                W = inits[ins[1]].astype(np.float64).T
                b = np.zeros(W.shape[0])
            K = int(np.prod(in_shape))
            if W.shape[1] != K:
                raise ValueError(f"{name}: K mismatch {W.shape} vs input {in_shape}")
            node = Node("fc", name, [x], outs, W=W.copy(), b=b.copy())
            G.nodes.append(node)
            G.shapes[outs[0]] = (1, 1, W.shape[0])
            G.perm[outs[0]] = None
        elif op == "BatchNormalization":
            scale, bias, mean, var = [inits[t].astype(np.float64) for t in ins[1:5]]
            eps = _attr(n, "epsilon", 1e-5)
            prod = G.producer(x)
            if prod is None or prod.op not in ("conv", "dwconv", "fc") or ncons(x) != 1:
                raise NotImplementedError(f"{name}: BatchNorm not foldable")
            not_after_activation(prod, name, "BatchNorm")
            f = scale / np.sqrt(var + eps)
            prod.attrs["W"] = prod.attrs["W"] * f.reshape((-1,) + (1,) * (prod.attrs["W"].ndim - 1))
            prod.attrs["b"] = (prod.attrs["b"] - mean) * f + bias
            prod.outputs = [outs[0]]
            G.shapes[outs[0]] = G.shapes.pop(x)
            G.perm[outs[0]] = G.perm.pop(x, None)
        elif op == "Add" or op == "Sum":
            consts = [t for t in ins if t in inits]
            acts = [t for t in ins if t not in inits]
            if len(acts) == 2:
                if G.shapes[acts[0]] != G.shapes[acts[1]]:
                    raise NotImplementedError(f"{name}: Add of different shapes {G.shapes[acts[0]]} and {G.shapes[acts[1]]}")
                G.nodes.append(Node("add", name, acts, outs))
                G.shapes[outs[0]] = G.shapes[acts[0]]
                G.perm[outs[0]] = G.perm.get(acts[0])
            elif len(acts) == 1 and len(consts) == 1:
                prod = G.producer(acts[0])
                if prod is None or prod.op not in ("fc", "conv", "dwconv") or ncons(acts[0]) != 1:
                    raise NotImplementedError(f"{name}: Add with constant not foldable")
                not_after_activation(prod, name, "Add with a constant")
                c = inits[consts[0]].astype(np.float64)
                H, Wd, O = G.shapes[acts[0]]
                rank = len(vshape.get(acts[0], [0] * 4)) - 1          # without the batch dimension
                per_channel = (1,) * (c.ndim - rank) + (O,) + (1,) * (rank - 1)
                if c.size != 1 and c.shape != per_channel:
                    raise NotImplementedError(f"{name}: Add constant of shape {c.shape}; only one value, or one per channel")
                c = c.ravel()
                prod.attrs["b"] = prod.attrs["b"] + (c if c.size > 1 else c[0])
                prod.outputs = [outs[0]]
                G.shapes[outs[0]] = G.shapes.pop(acts[0])
                G.perm[outs[0]] = G.perm.pop(acts[0], None)
            else:
                raise NotImplementedError(f"{name}: Add form")
        elif op in ("Relu", "Clip"):
            if op == "Relu":
                lo, hi = 0.0, np.inf
            else:
                lo = _attr(n, "min", None)
                hi = _attr(n, "max", None)
                if len(ins) > 1 and ins[1]:
                    lo = float(inits[ins[1]])
                if len(ins) > 2 and ins[2]:
                    hi = float(inits[ins[2]])
                lo = -np.inf if lo is None else float(lo)
                hi = np.inf if hi is None else float(hi)
            prod = G.producer(x)
            if prod is not None and prod.op in ("fc", "conv", "dwconv", "add") and ncons(x) == 1 \
                    and x not in G.outputs:
                prod.clamp = (max(prod.clamp[0], lo), min(prod.clamp[1], hi))
                prod.outputs = [outs[0]]
                G.shapes[outs[0]] = G.shapes.pop(x)
                G.perm[outs[0]] = G.perm.pop(x, None)
            else:
                node = Node("relu", name, [x], outs)
                node.clamp = (lo, hi)
                G.nodes.append(node)
                G.shapes[outs[0]] = in_shape
                G.perm[outs[0]] = G.perm.get(x)
        elif op in ("MaxPool", "AveragePool"):
            k = list(_attr(n, "kernel_shape"))
            nd = len(k)
            stride = list(_attr(n, "strides", [1] * nd))
            if _attr(n, "ceil_mode", 0):
                raise NotImplementedError("pool ceil_mode=1")
            cip = int(op == "AveragePool" and _attr(n, "count_include_pad", 0) and any(_attr(n, "pads", [0])))
            if any(d != 1 for d in _attr(n, "dilations", [1])):
                raise NotImplementedError(f"{name}: pool dilations")
            H, Wd, C = in_shape
            in_hw = [Wd] if nd == 1 else [H, Wd]
            pads = _pads(n, nd, in_hw, k, stride, [1] * nd)
            if nd == 1:
                kh, kw, sh, sw = 1, k[0], 1, stride[0]
            else:
                (kh, kw), (sh, sw) = k, stride
            oh = (H + pads[0] + pads[2] - kh) // sh + 1
            ow = (Wd + pads[1] + pads[3] - kw) // sw + 1
            G.nodes.append(Node("maxpool" if op == "MaxPool" else "avgpool", name, [x], outs,
                                kh=kh, kw=kw, sh=sh, sw=sw, pad=pads, cip=cip))
            G.shapes[outs[0]] = (oh, ow, C)
        elif op in ("GlobalAveragePool", "GlobalMaxPool"):
            H, Wd, C = in_shape
            G.nodes.append(Node("avgpool" if op == "GlobalAveragePool" else "maxpool", name, [x], outs,
                                kh=H, kw=Wd, sh=1, sw=1, pad=(0, 0, 0, 0), cip=0))
            G.shapes[outs[0]] = (1, 1, C)
        elif op == "ReduceMean":
            axes = _attr(n, "axes", None)
            if axes is None and len(ins) > 1 and ins[1] in inits:
                axes = list(inits[ins[1]])
            H, Wd, C = in_shape
            nd = len(vshape.get(n.input[0], [1, 1, 1, 1]))
            if sorted(int(a) % nd for a in axes) not in ([2], [2, 3]):
                raise NotImplementedError("ReduceMean over non-spatial axes")
            G.nodes.append(Node("avgpool", name, [x], outs, kh=H, kw=Wd, sh=1, sw=1, pad=(0, 0, 0, 0), cip=0))
            G.shapes[outs[0]] = (1, 1, C)
            if not _attr(n, "keepdims", 1):
                pass
        elif op in ("Flatten", "Reshape", "Squeeze"):
            H, Wd, C = in_shape
            if op == "Reshape":
                tgt = vshape.get(outs[0])
                if tgt is not None and len(tgt) not in (2,):
                    if H * Wd == 1:
                        pass
                    else:
                        raise NotImplementedError(f"{name}: only flatten-style Reshape supported")
            src_perm = G.perm.get(x)
            if H * Wd > 1 and C > 1:
                # ONNX flattens CHW order; memory is HWC
                hh, ww, cc = np.meshgrid(np.arange(H), np.arange(Wd), np.arange(C), indexing="ij")
                mem = (hh * Wd + ww) * C + cc  # memory index of element (h,w,c)
                # ONNX flat index j = c*H*W + h*W + w
                onnx_idx = cc * H * Wd + hh * Wd + ww
                perm = np.empty(H * Wd * C, dtype=np.int64)
                perm[onnx_idx.ravel()] = mem.ravel()
                if src_perm is not None:
                    raise NotImplementedError("double flatten")
            else:
                perm = src_perm
            alias[outs[0]] = x
            G.shapes[x] = G.shapes[x]
            G.perm[x] = perm
            G.notes.append(f"{name}: {op} lowered to alias" + (" (CHW permutation folded)" if perm is not None else ""))
            # mark that x is now viewed flat
            G.attrs_flat = getattr(G, "attrs_flat", set()) | {x}
        elif op == "Softmax":
            if in_shape[0] * in_shape[1] != 1:
                raise NotImplementedError(f"{name}: Softmax over a feature map (only over the values of one position)")
            G.nodes.append(Node("softmax", name, [x], outs))
            G.shapes[outs[0]] = in_shape
        elif op == "ArgMax":
            if int(np.prod(in_shape)) > 128:
                raise NotImplementedError(f"{name}: ArgMax over {int(np.prod(in_shape))} values (the int8 output holds 0..127); leave it out and call nrv_argmax_s8()")
            G.nodes.append(Node("argmax", name, [x], outs))
            G.shapes[outs[0]] = (1, 1, 1)
        else:
            raise NotImplementedError(f"unsupported ONNX op {op} ({name})")
    G.outputs = [A(o) for o in G.outputs]
    G.alias = alias
    G.inits = inits
    _postprocess_flat(G)
    return G, model


def _postprocess_flat(G):
    """Tensors that were flattened become (1,1,N) for FC consumers; fold CHW perm into FC weights."""
    flat = getattr(G, "attrs_flat", set())
    for n in G.nodes:
        if n.op == "fc":
            x = n.inputs[0]
            perm = G.perm.get(x)
            if perm is not None:
                W = n.attrs["W"]
                Wn = np.zeros_like(W)
                Wn[:, perm] = W
                n.attrs["W"] = Wn
        elif n.op in ("softmax", "argmax"):
            pass
    for t in G.outputs:
        if G.perm.get(t) is not None:
            G.notes.append(f"output {t} is a flattened spatial tensor: emitted in HWC memory order")
    G.flat = flat
