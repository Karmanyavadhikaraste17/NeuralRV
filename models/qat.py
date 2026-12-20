"""Quantization-aware / bit-plane-aware training helpers for nrvc models (weights only).

Weights are fake-quantized per output channel exactly as nrvc quantizes them, so exporting the
fake-quantized float weights to ONNX makes nrvc recover the same integers:
   mode '8'   : [-127, 127]                     (CONTRACTS.md 2)
   mode '4'   : [-7, 7]                         (W4A8)
   mode 'bp'  : [-119, 119] full bit-plane weight (CONTRACTS.md 5)
   mode 'bphi': 16*hi of the bit-plane weight (cheap pass), hi = floor((q + 8) / 16)
   mode 'f'   : float
Gradients use the straight-through estimator.  Activations are not fake-quantized (nrvc uses
int8 min/max PTQ for them; its error is measured by the bit-exact golden model).
"""
import copy
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

QMAX = {"8": 127, "4": 7, "bp": 119, "bphi": 119}


def fq_weight(w, mode):
    if mode == "f":
        return w
    qmax = QMAX[mode]
    dims = tuple(range(1, w.dim()))
    amax = w.detach().abs().amax(dim=dims, keepdim=True).clamp_min(1e-8)
    s = amax / qmax
    u = w / s
    q = u + (torch.round(u).clamp(-qmax, qmax) - u).detach()
    if mode == "bphi":
        h = q / 16
        q = 16 * (h + (torch.floor((q.detach() + 8) / 16) - h).detach())
    return q * s


class QConv1d(nn.Conv1d):
    mode = "f"

    def forward(self, x):
        return F.conv1d(x, fq_weight(self.weight, self.mode), self.bias, self.stride, self.padding,
                        self.dilation, self.groups)


class QConv2d(nn.Conv2d):
    mode = "f"

    def forward(self, x):
        return F.conv2d(x, fq_weight(self.weight, self.mode), self.bias, self.stride, self.padding,
                        self.dilation, self.groups)


class QLinear(nn.Linear):
    mode = "f"

    def forward(self, x):
        return F.linear(x, fq_weight(self.weight, self.mode), self.bias)


def qlayers(model):
    return [m for m in model.modules() if isinstance(m, (QConv1d, QConv2d, QLinear))]


def set_modes(model, modes):
    """modes: str (all layers) or list (one per quantizable layer, module order)."""
    L = qlayers(model)
    if isinstance(modes, str):
        modes = [modes] * len(L)
    assert len(modes) == len(L), (len(modes), len(L))
    for m, md in zip(L, modes):
        m.mode = md
    return model


def fold_bn(conv, bn):
    """Return (W, b) of conv followed by eval-mode BatchNorm."""
    w = conv.weight.detach().clone()
    b = conv.bias.detach().clone() if conv.bias is not None else torch.zeros(w.shape[0])
    g = bn.weight.detach() / torch.sqrt(bn.running_var + bn.eps)
    w = w * g.view(-1, *([1] * (w.dim() - 1)))
    b = (b - bn.running_mean) * g + bn.bias.detach()
    return w, b


def materialize(model, modes=None):
    """Deep copy whose Q-layer weights are replaced by their fake-quantized values (mode 'bphi'
    is exported as its full 'bp' weight so the bit-plane compiler gets the [-119,119] integers)."""
    m = copy.deepcopy(model).eval()
    if modes is not None:
        set_modes(m, modes)
    with torch.no_grad():
        for l in qlayers(m):
            md = "bp" if l.mode == "bphi" else l.mode
            l.weight.copy_(fq_weight(l.weight, md))
            l.mode = "f"
    return m


def train_loop(model, batches, steps, lr, loss_fn, wd=1e-4, log_every=500, tag=""):
    opt = torch.optim.Adam(model.parameters(), lr=lr, weight_decay=wd)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, max_lr=lr, total_steps=steps, pct_start=0.15)
    model.train()
    run = 0.0
    k = 0
    while k < steps:
        xb, yb = next(batches)
        if xb is None:
            continue
        loss = loss_fn(model, torch.from_numpy(xb), torch.from_numpy(yb))
        opt.zero_grad()
        loss.backward()
        opt.step()
        sched.step()
        run = 0.98 * run + 0.02 * loss.item() if k else loss.item()
        k += 1
        if log_every and k % log_every == 0:
            print(f"   [{tag}] step {k}/{steps} loss {run:.4f}", flush=True)
    model.eval()
    return model


def ce_modes(modes_list, weights=None):
    """loss = sum_i w_i * CE(model in modes_i).  E.g. bit-plane-aware: [('bp'), ('bphi')]."""
    weights = weights or [1.0] * len(modes_list)

    def f(model, x, y):
        tot = 0.0
        for md, w in zip(modes_list, weights):
            set_modes(model, md)
            out = model(x)
            out = out[0] if isinstance(out, tuple) else out
            tot = tot + w * F.cross_entropy(out, y)
        return tot
    return f


@torch.no_grad()
def float_acc(model, X, y, modes="f", bs=512):
    set_modes(model, modes)
    model.eval()
    pr = []
    for i in range(0, len(y), bs):
        o = model(torch.from_numpy(X[i:i + bs]))
        o = o[0] if isinstance(o, tuple) else o
        pr.append(o.argmax(1).numpy())
    return float((np.concatenate(pr) == y).mean())
