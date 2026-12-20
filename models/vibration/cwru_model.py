"""1D-CNN for CWRU (same topology as VibNet in train.py, 10 classes) + its BN-folded,
quantization-aware twin used for QAT / bit-plane-aware training and ONNX export."""
import torch
import torch.nn as nn
import torch.nn.functional as F
import os
import sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from qat import QConv1d, QLinear, fold_bn  # noqa: E402

# (cin, cout, k, stride, pad, maxpool-after)
ARCH = {
    "base":  [(1, 16, 15, 4, 7, True), (16, 16, 5, 1, 2, True), (16, 32, 5, 1, 2, True), (32, 32, 3, 1, 1, False)],
    # smaller variant: fewer channels, for tight memory / energy budgets
    "small": [(1, 8, 15, 4, 7, True), (8, 16, 5, 1, 2, True), (16, 16, 5, 1, 2, True), (16, 16, 3, 1, 1, False)],
}


class VibNetBN(nn.Module):
    """Float training model: conv-BN-ReLU(-maxpool) x4, GAP, FC.  Optional exit head after block 1
    (global max pool -> FC) for the early-exit variant."""

    def __init__(self, n_cls=10, arch="base", exit_head=False):
        super().__init__()
        self.arch = ARCH[arch]
        self.convs = nn.ModuleList([nn.Conv1d(ci, co, k, stride=s, padding=p) for ci, co, k, s, p, _ in self.arch])
        self.bns = nn.ModuleList([nn.BatchNorm1d(co) for _, co, _, _, _, _ in self.arch])
        self.fc = nn.Linear(self.arch[-1][1], n_cls)
        self.exit_fc = nn.Linear(self.arch[0][1], n_cls) if exit_head else None

    def forward(self, x):
        e = None
        for i, (c, bn, a) in enumerate(zip(self.convs, self.bns, self.arch)):
            x = F.relu(bn(c(x)))
            if a[5]:
                x = F.max_pool1d(x, 2)
            if i == 0 and self.exit_fc is not None:
                e = self.exit_fc(F.max_pool1d(x, x.shape[2]).flatten(1))
        y = self.fc(x.mean(dim=2))
        return (y, e) if self.exit_fc is not None else y


class VibNetQ(nn.Module):
    """BN-folded twin with fake-quant layers (qat.set_modes); exports to the same ONNX graph."""

    def __init__(self, n_cls=10, arch="base", exit_head=False):
        super().__init__()
        self.arch = ARCH[arch]
        self.convs = nn.ModuleList([QConv1d(ci, co, k, stride=s, padding=p) for ci, co, k, s, p, _ in self.arch])
        self.fc = QLinear(self.arch[-1][1], n_cls)
        self.exit_fc = QLinear(self.arch[0][1], n_cls) if exit_head else None

    def forward(self, x):
        e = None
        for i, (c, a) in enumerate(zip(self.convs, self.arch)):
            x = F.relu(c(x))
            if a[5]:
                x = F.max_pool1d(x, 2)
            if i == 0 and self.exit_fc is not None:
                e = self.exit_fc(F.max_pool1d(x, x.shape[2]).flatten(1))
        y = self.fc(x.mean(dim=2))
        return (y, e) if self.exit_fc is not None else y

    @staticmethod
    def from_bn(m):
        q = VibNetQ(m.fc.out_features, exit_head=m.exit_fc is not None,
                    arch=[k for k, v in ARCH.items() if v == m.arch][0])
        with torch.no_grad():
            for qc, c, bn in zip(q.convs, m.convs, m.bns):
                w, b = fold_bn(c, bn)
                qc.weight.copy_(w)
                qc.bias.copy_(b)
            q.fc.load_state_dict(m.fc.state_dict())
            if m.exit_fc is not None:
                q.exit_fc.load_state_dict(m.exit_fc.state_dict())
        return q.eval()


class MainOnly(nn.Module):
    def __init__(self, m):
        super().__init__()
        self.m = m

    def forward(self, x):
        return self.m(x)[0]


def layer_macs(arch, n_cls=10, L=1024):
    out = []
    for ci, co, k, s, p, mp in arch:
        L = (L + 2 * p - k) // s + 1
        out.append(L * co * ci * k)
        if mp:
            L //= 2
    out.append(arch[-1][1] * n_cls)
    return out
