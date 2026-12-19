#!/usr/bin/env python3
"""
NeuralRV PyTorch front door:  model.to("neuralrv")

Monkey-patches torch.nn.Module.to so that

    model.neuralrv_input_shape = (16,)          # per-sample shape (no batch); default (16,)
    model.neuralrv_calib = calib_numpy           # (N, *shape) float calibration data (recommended)
    model.neuralrv_name = "mymodel"              # C symbol prefix; default: class name lower-case
    dev = model.to("neuralrv")

exports the model to ONNX, runs the nrvc compiler (compiler/nrvc: per-channel int8 PTQ,
CONTRACTS.md requantization, static arena planning) and writes models/build_nrvc/<name>/<name>.{c,h}.

The returned NeuralRVDevice runs the *bit-exact integer golden model* on the host, so
`dev(x)` returns exactly the int8 logits the RV32 firmware will produce (dequantised to float
with dequant=True).  Optional extra attributes: neuralrv_int4 (list of layer names),
neuralrv_early_exit ((tensor, threshold)), neuralrv_input_qparams ((scale, zp)).
"""
import os
import sys
import tempfile

import numpy as np
import torch
import torch.nn as nn

_HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(_HERE, "..", "compiler"))

_original_module_to = nn.Module.to


class NeuralRVDevice:
    """Host handle on a compiled model; calling it runs the bit-exact int8 golden model."""

    def __init__(self, model, result):
        self.model = model
        self.Q = result["Q"]
        self.paths = result["paths"]
        self.report = result["report"]

    def __call__(self, x, dequant=False):
        from nrvc import golden, qmath
        x = x.detach().cpu().numpy() if isinstance(x, torch.Tensor) else np.asarray(x)
        single = x.ndim == len(self.Q.onnx_input_shape) - 1
        xs = [x] if single else list(x)
        outs = []
        for s in xs:
            r = golden.run(self.Q, golden.quantize_input(self.Q, s))
            o = golden.final_output(self.Q, r).reshape(-1)
            if dequant:
                t = self.Q.tensors[self.Q.outputs[0]]
                o = qmath.dequantize(o, t["scale"], t["zp"])
            outs.append(o)
        return outs[0] if single else np.stack(outs)

    def __repr__(self):
        return f"NeuralRVDevice({self.paths['c']}, arena={self.report['arena_bytes']} B, MACs={self.report['macs']})"


def compile_for_neuralrv(model, input_shape=(16,), calib=None, name=None, out_dir=None, **kw):
    from nrvc import compile_model
    name = name or model.__class__.__name__.lower()
    out_dir = out_dir or os.path.join(_HERE, "..", "models", "build_nrvc", name)
    model.eval()
    if calib is None:
        print("[NeuralRV] WARNING: no neuralrv_calib provided - calibrating on N(0,1) noise")
        calib = np.random.default_rng(0).standard_normal((64, *input_shape)).astype(np.float32)
    outs = kw.pop("output_names", None) or ["out"]
    with tempfile.TemporaryDirectory() as d:
        p = os.path.join(d, f"{name}.onnx")
        torch.onnx.export(model, torch.zeros(1, *input_shape), p, input_names=["in"], output_names=outs,
                          opset_version=13, dynamo=False)
        res = compile_model(p, np.asarray(calib, np.float32), out_dir, name=name, **kw)
    return NeuralRVDevice(model, res)


def _neuralrv_to(self, *args, **kwargs):
    device = args[0] if args else kwargs.get("device")
    if isinstance(device, str) and device == "neuralrv":
        kw = {}
        if getattr(self, "neuralrv_int4", None):
            kw["int4_layers"] = self.neuralrv_int4
        if getattr(self, "neuralrv_early_exit", None):
            kw["early_exit"] = self.neuralrv_early_exit
            kw["output_names"] = getattr(self, "neuralrv_output_names", ["out", "exit"])
        if getattr(self, "neuralrv_input_qparams", None):
            kw["input_qparams"] = self.neuralrv_input_qparams
        dev = compile_for_neuralrv(self, tuple(getattr(self, "neuralrv_input_shape", (16,))),
                                   getattr(self, "neuralrv_calib", None),
                                   getattr(self, "neuralrv_name", None), **kw)
        print(f"[NeuralRV] {dev}")
        return dev
    return _original_module_to(self, *args, **kwargs)


nn.Module.to = _neuralrv_to
