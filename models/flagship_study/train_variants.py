#!/usr/bin/env python3
"""Train every model variant of the flagship study on REAL CWRU data (cached in ckpt/).

  float       : VibNetBN, float training with noise augmentation
  q8          : BN-folded, QAT INT8 [-127,127] fine-tune
  q4          : BN-folded, QAT INT4 [-7,7] all layers (separately fine-tuned static INT4)
  bp_ptq      : bit-plane weights [-119,119] fine-tuned on the full model only (no hi-plane loss)
  bp_aware    : bit-plane-aware: loss = CE(full [-119,119]) + lambda * CE(hi plane only)
  mixed_<cfg> : QAT fine-tune of a per-layer INT4/INT8 configuration (from the greedy search)

  python models/flagship_study/train_variants.py [--arch base|small] [--steps N] [--seed S]
"""
import argparse
import os
import sys
import time
import numpy as np
import torch

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(HERE, "..", "vibration"))
import qat  # noqa: E402
import cwru  # noqa: E402
from cwru_model import VibNetBN, VibNetQ  # noqa: E402

CKPT = os.path.join(HERE, "ckpt")
torch.set_num_threads(2)


def ckpt_dir_for(seed=0):
    return CKPT if seed == 0 else os.path.join(HERE, f"ckpt_s{seed}")


def ckpt_path(arch, name, ckpt_dir=None):
    return os.path.join(ckpt_dir or CKPT, f"{arch}_{name}.pt")


def get_float(arch, steps, seed=0, exit_head=False, ckpt_dir=None):
    tag = "float" + ("_ee" if exit_head else "")
    p = ckpt_path(arch, tag, ckpt_dir)
    m = VibNetBN(arch=arch, exit_head=exit_head)
    if os.path.exists(p):
        m.load_state_dict(torch.load(p, weights_only=True))
        return m.eval()
    torch.manual_seed(seed)
    rng = np.random.default_rng(seed)
    t0 = time.time()

    def loss(model, x, y):
        out = model(x)
        if isinstance(out, tuple):
            return torch.nn.functional.cross_entropy(out[0], y) + 0.5 * torch.nn.functional.cross_entropy(out[1], y)
        return torch.nn.functional.cross_entropy(out, y)
    qat.train_loop(m, cwru.train_batches(rng), steps, 3e-3, loss, tag=f"{arch} s{seed} {tag}")
    os.makedirs(ckpt_dir or CKPT, exist_ok=True)
    torch.save(m.state_dict(), p)
    print(f"   trained {tag} in {time.time() - t0:.0f}s")
    return m.eval()


def get_qat(arch, name, modes_list, base_q, steps, lr=5e-4, seed=1, weights=None, ckpt_dir=None):
    """Fine-tune a copy of the folded model base_q with loss over modes_list (cached)."""
    p = ckpt_path(arch, name, ckpt_dir)
    m = VibNetQ(arch=arch, exit_head=base_q.exit_fc is not None)
    if os.path.exists(p):
        m.load_state_dict(torch.load(p, weights_only=True))
        return m.eval()
    m.load_state_dict(base_q.state_dict())
    torch.manual_seed(seed)
    rng = np.random.default_rng(seed)
    t0 = time.time()
    qat.train_loop(m, cwru.train_batches(rng), steps, lr, qat.ce_modes(modes_list, weights), tag=f"{arch} {name}")
    os.makedirs(ckpt_dir or CKPT, exist_ok=True)
    torch.save(m.state_dict(), p)
    print(f"   trained {name} in {time.time() - t0:.0f}s")
    return m.eval()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arch", default="base")
    ap.add_argument("--steps", type=int, default=4000)
    ap.add_argument("--qsteps", type=int, default=1500)
    ap.add_argument("--seed", type=int, default=0)
    a = ap.parse_args()
    cdir = ckpt_dir_for(a.seed)
    qseed = 1 + 100 * a.seed
    mf = get_float(a.arch, a.steps, seed=a.seed, ckpt_dir=cdir)
    te = cwru.test_sets()
    print("float  clean %.4f noisy %.4f" % (qat.float_acc(mf, *te["clean"]), qat.float_acc(mf, *te["noisy"])))
    q0 = VibNetQ.from_bn(mf)
    print("folded clean %.4f noisy %.4f" % (qat.float_acc(q0, *te["clean"]), qat.float_acc(q0, *te["noisy"])))
    for nm, modes in [("q8", ["8"]), ("q4", ["4"]), ("bp_ptq", ["bp"]), ("bp_aware", ["bp", "bphi"])]:
        m = get_qat(a.arch, nm, modes, q0, a.qsteps, seed=qseed, ckpt_dir=cdir)
        accs = []
        for md in modes + (["bphi"] if nm == "bp_ptq" else []):
            accs.append(f"{md}: clean {qat.float_acc(m, *te['clean'], modes=md):.4f} noisy {qat.float_acc(m, *te['noisy'], modes=md):.4f}")
        print(f"{nm:9s} " + " | ".join(accs))


if __name__ == "__main__":
    main()
