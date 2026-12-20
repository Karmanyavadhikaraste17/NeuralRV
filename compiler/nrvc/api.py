"""High-level compile API used by the CLI, tests and model scripts."""
import json
import os
import pickle
import numpy as np

from . import quantize, planner, codegen, tiling, golden


def model_stats(Q):
    params = 0
    macs = 0
    wbytes = 0
    for op in Q.ops:
        if op["op"] in ("fc", "conv", "dwconv"):
            n = op["W"].size
            params += n + op["bias"].size
            wbytes += (n * op["wbits"] + 7) // 8 + 4 * op["bias"].size + 5 * op["bias"].size
            H, W, C = Q.tensors[op["output"]]["shape"]
            if op["op"] == "fc":
                macs += n
            elif op["op"] == "conv":
                macs += H * W * n
            else:
                macs += H * W * n
    return dict(params=int(params), macs=int(macs), const_bytes=int(wbytes))


def compile_model(onnx_path, calib, out_dir, name="model", int4_layers=(), early_exit=None,
                  input_qparams=None, npu_n=4, buf_bytes=1024, verbose=True, bitplane=None, cascade=None):
    """Quantize + plan + generate. Returns dict with Q, plan, report, paths.
    bitplane: list of fc/conv node/output names or "all" (CONTRACTS.md 5 bit-plane cascade);
    cascade: dict(threshold=int8 margin, min_level=..., skip_level=...)."""
    if isinstance(calib, str):
        calib = np.load(calib)
    calib = np.asarray(calib, dtype=np.float32)
    Q, G, model = quantize.quantize_model(onnx_path, calib, name=name, int4_layers=int4_layers,
                                          early_exit=early_exit, input_qparams=input_qparams,
                                          bitplane=bitplane, cascade=cascade)
    pl = planner.plan(Q)
    hdr, src = codegen.generate(Q, pl, name=name, banner=f"from {os.path.basename(onnx_path)}")
    os.makedirs(out_dir, exist_ok=True)
    paths = dict(c=os.path.join(out_dir, f"{name}.c"), h=os.path.join(out_dir, f"{name}.h"),
                 qgraph=os.path.join(out_dir, f"{name}.qgraph.pkl"),
                 report=os.path.join(out_dir, f"{name}.report.json"))
    with open(paths["h"], "w") as f:
        f.write(hdr)
    with open(paths["c"], "w") as f:
        f.write(src)
    with open(paths["qgraph"], "wb") as f:
        pickle.dump(Q, f)
    tiles = tiling.report(Q, npu_n, buf_bytes)
    stats = model_stats(Q)
    rep = dict(name=name, arena_bytes=pl["arena"], naive_bytes=pl["naive"], **stats,
               layers=[dict(i=i, op=op["op"], name=op["name"], out=list(Q.tensors[op["output"]]["shape"]),
                            wbits=op.get("wbits"), bitplane=bool(op.get("bitplane")),
                            macs=golden.op_macs(Q, op),
                            offset=pl["offsets"][op["output"]]) for i, op in enumerate(Q.ops)],
               cascade=(dict(layers=Q.cascade["layers"], reuse_op=Q.cascade["first"],
                             threshold=Q.cascade["threshold"], min_level=Q.cascade["min_level"],
                             skip_level=Q.cascade["skip_level"],
                             store_bytes=4 * Q.size(Q.ops[Q.cascade["first"]]["output"]))
                        if Q.cascade else None),
               tiling=tiles, notes=Q.notes,
               early_exit=(dict(tensor=Q.exit["tensor"], threshold=Q.exit["threshold"], after_op=Q.exit["after"])
                           if Q.exit else None),
               input=dict(scale=Q.tensors[Q.input]["scale"], zp=Q.tensors[Q.input]["zp"],
                          shape=list(Q.tensors[Q.input]["shape"])))
    with open(paths["report"], "w") as f:
        json.dump(rep, f, indent=1, default=lambda o: o.item() if hasattr(o, "item") else str(o))
    if verbose:
        print_report(rep)
    return dict(Q=Q, plan=pl, report=rep, paths=paths, G=G, onnx=model)


def print_report(rep):
    print(f"[nrvc] model '{rep['name']}': params={rep['params']}  MACs={rep['macs']}  "
          f"const={rep['const_bytes']} B  arena(peak SRAM)={rep['arena_bytes']} B (naive {rep['naive_bytes']} B)")
    for l in rep["layers"]:
        w = (" bp" if l.get("bitplane") else f" w{l['wbits']}") if l["wbits"] else ""
        print(f"   [{l['i']:2d}] {l['op']:8s}{w:4s} -> {str(tuple(l['out'])):16s} @arena+{l['offset']}  {l['name']}")
    for t in rep["tiling"]:
        if t["on_npu"]:
            print(f"   tile {t['name']}: M={t['M']} O={t['O']} K={t['K']} launches={t['launches']} "
                  f"util={t['util']*100:.0f}% staged={t['staged_bytes']}B (weight-stationary {t['ws_staged_bytes']}B) "
                  f"tiles={t['tiles']} fit1KB={t['fits_one_buffer']}")
    if rep.get("cascade"):
        cc = rep["cascade"]
        print(f"   bit-plane cascade: layers {cc['layers']} reuse@op{cc['reuse_op']} (store {cc['store_bytes']} B) "
              f"threshold={cc['threshold']} min_level={cc['min_level']} skip_level={cc['skip_level']}")
    if rep["early_exit"]:
        print(f"   early exit after op {rep['early_exit']['after_op']} on '{rep['early_exit']['tensor']}' "
              f"threshold={rep['early_exit']['threshold']}")


def load_qgraph(path):
    with open(path, "rb") as f:
        return pickle.load(f)
