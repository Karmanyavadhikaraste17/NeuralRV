#!/usr/bin/env python3
"""
Export the reference 16->16->10 MLP to models/tiny/tiny_model.onnx plus a calibration set
models/tiny/tiny_model_calib.npy, ready for the compiler:

    python sw/gen_onnx.py
    python neuralrv_compiler.py models/tiny/tiny_model.onnx --calib models/tiny/tiny_model_calib.npy \
        -o models/tiny/build --name tiny
"""
import os
import numpy as np
import torch
import torch.nn as nn


class TinyModel(nn.Module):
    def __init__(self):
        super().__init__()
        self.fc1 = nn.Linear(16, 16)
        self.relu = nn.ReLU()
        self.fc2 = nn.Linear(16, 10)

    def forward(self, x):
        return self.fc2(self.relu(self.fc1(x)))


def main():
    torch.manual_seed(0)
    model = TinyModel().eval()
    here = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "models", "tiny")
    os.makedirs(here, exist_ok=True)
    out = os.path.join(here, "tiny_model.onnx")
    torch.onnx.export(model, torch.randn(1, 16), out, input_names=["input"], output_names=["output"],
                      opset_version=13, dynamo=False)
    np.save(os.path.join(here, "tiny_model_calib.npy"),
            np.random.default_rng(0).standard_normal((256, 16)).astype(np.float32))
    print(f"[+] wrote {out} and tiny_model_calib.npy")


if __name__ == "__main__":
    main()
