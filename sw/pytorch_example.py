#!/usr/bin/env python3
"""
NeuralRV PyTorch end-to-end example:  define -> model.to("neuralrv") -> C for the RV32 SoC.

    python sw/pytorch_example.py

Writes models/build_nrvc/simpleai/simpleai.{c,h}; link them with sw/nrv_nn/nrv_nn.c and call
    int8_t out[SIMPLEAI_OUTPUT_SIZE];
    int cls = simpleai_run(input_int8, out, NULL);
The returned device object runs the bit-exact int8 golden model on the PC, so you can
check what the board will output before flashing.
"""
import numpy as np
import torch
import torch.nn as nn
import neuralrv_pytorch  # noqa: F401  (registers model.to("neuralrv"))


class SimpleAI(nn.Module):
    def __init__(self):
        super().__init__()
        self.fc1 = nn.Linear(16, 16)
        self.relu = nn.ReLU()
        self.fc2 = nn.Linear(16, 10)

    def forward(self, x):
        return self.fc2(self.relu(self.fc1(x)))


def main():
    torch.manual_seed(0)
    model = SimpleAI()
    calib = np.random.default_rng(0).standard_normal((256, 16)).astype(np.float32)
    model.neuralrv_input_shape = (16,)
    model.neuralrv_calib = calib
    dev = model.to("neuralrv")
    x = calib[:4]
    with torch.no_grad():
        f = model(torch.tensor(x)).numpy()
    q = dev(x, dequant=True)
    print("float  top-1:", f.argmax(1), "\nint8   top-1:", q.argmax(1))
    print("max |float - int8(dequant)|:", float(np.abs(f - q).max()))


if __name__ == "__main__":
    main()
