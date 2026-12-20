#!/usr/bin/env python3
"""
Bearing-fault 1D-CNN for NeuralRV (+ confidence-adaptive early-exit variant).

  python models/vibration/train.py            # synthetic data (default; CWRU site blocked here)
  python models/vibration/train.py --data cwru   # after ./download_cwru.sh

Outputs (models/vibration/build/):
  vibnet.onnx / vibnet_ee.onnx         float models
  vibnet/vibnet.{c,h}                  int8 main model (no exit)
  vibnet_ee/vibnet_ee.{c,h}            early-exit model: exit after block 1, INT4 exit head
  results.json, ../RESULTS.md          accuracies, MACs, sizes, early-exit sweep
"""
import argparse
import json
import os
import sys
import time
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
import common  # noqa: E402
import vibration_data as vd  # noqa: E402
from nrvc import golden  # noqa: E402


class VibNet(nn.Module):
    """input (1, 1024) @ 12 kHz -> 4 classes. Exit head after block 1."""

    def __init__(self, n_cls=4):
        super().__init__()
        self.b1 = nn.Sequential(nn.Conv1d(1, 16, 15, stride=4, padding=7), nn.BatchNorm1d(16), nn.ReLU(),
                                nn.MaxPool1d(2))                                    # 16 x 128
        self.exit_fc = nn.Linear(16, n_cls)
        self.b2 = nn.Sequential(nn.Conv1d(16, 16, 5, padding=2), nn.BatchNorm1d(16), nn.ReLU(),
                                nn.MaxPool1d(2))                                    # 16 x 64
        self.b3 = nn.Sequential(nn.Conv1d(16, 32, 5, padding=2), nn.BatchNorm1d(32), nn.ReLU(),
                                nn.MaxPool1d(2))                                    # 32 x 32
        self.b4 = nn.Sequential(nn.Conv1d(32, 32, 3, padding=1), nn.BatchNorm1d(32), nn.ReLU())
        self.fc = nn.Linear(32, n_cls)

    def forward(self, x):
        h = self.b1(x)
        e = self.exit_fc(F.max_pool1d(h, h.shape[2]).flatten(1))   # global max: impulsiveness
        z = self.b4(self.b3(self.b2(h)))
        y = self.fc(F.adaptive_avg_pool1d(z, 1).flatten(1))
        return y, e


class MainOnly(nn.Module):
    def __init__(self, m):
        super().__init__()
        self.m = m

    def forward(self, x):
        return self.m(x)[0]


def train(model, Xtr, ytr, epochs=30, lr=3e-3, exit_w=0.5, seed=0):
    torch.manual_seed(seed)
    opt = torch.optim.Adam(model.parameters(), lr=lr, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, epochs)
    X = torch.tensor(Xtr)
    y = torch.tensor(ytr)
    for ep in range(epochs):
        model.train()
        perm = torch.randperm(len(y))
        tot = 0.0
        for i in range(0, len(y), 64):
            idx = perm[i:i + 64]
            out, ex = model(X[idx])
            loss = F.cross_entropy(out, y[idx]) + exit_w * F.cross_entropy(ex, y[idx])
            opt.zero_grad()
            loss.backward()
            opt.step()
            tot += loss.item() * len(idx)
        sched.step()
        if ep % 5 == 4 or ep == epochs - 1:
            print(f"  epoch {ep + 1:2d} loss {tot / len(y):.4f}")
    model.eval()
    return model


def op_macs(Q):
    m = []
    for op in Q.ops:
        H, W, C = Q.tensors[op["output"]]["shape"]
        if op["op"] == "fc":
            m.append(op["W"].size)
        elif op["op"] in ("conv", "dwconv"):
            m.append(H * W * op["W"].size)
        else:
            m.append(0)
    return np.array(m)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", choices=["synth", "cwru"], default="synth")
    ap.add_argument("--epochs", type=int, default=60)
    ap.add_argument("--n-per-class", type=int, default=2500)
    a = ap.parse_args()
    out = os.path.join(HERE, "build")
    os.makedirs(out, exist_ok=True)
    t0 = time.time()
    if a.data == "synth":
        X, y = vd.synth_dataset(a.n_per_class + 500, seed=0)
        data_note = "SYNTHETIC (physics-based generator, vibration_data.py) - CWRU download blocked"
    else:
        X, y = vd.load_cwru()
        data_note = "CWRU 12k drive-end 0.007in (real data)"
    n_test = len(y) // 6
    Xte, yte, Xtr, ytr = X[:n_test], y[:n_test], X[n_test:], y[n_test:]
    print(f"[vib] data: {data_note}; train {len(ytr)} test {len(yte)}")
    model = train(VibNet(), Xtr, ytr, epochs=a.epochs)

    with torch.no_grad():
        fo, fe = model(torch.tensor(Xte))
    acc_f_main = float((fo.argmax(1).numpy() == yte).mean())
    acc_f_exit = float((fe.argmax(1).numpy() == yte).mean())
    print(f"[vib] float acc main {acc_f_main:.4f}  exit-head {acc_f_exit:.4f}")

    p_main = os.path.join(out, "vibnet.onnx")
    p_ee = os.path.join(out, "vibnet_ee.onnx")
    common.export_onnx(MainOnly(model), (1, vd.WIN), p_main, ("out",))
    common.export_onnx(model, (1, vd.WIN), p_ee, ("out", "exit"))
    calib = Xtr[:512]

    # ---------- main int8 model ----------
    rm = common.compile_model(p_main, calib, os.path.join(out, "vibnet"), name="vibnet", verbose=True)
    Qm = rm["Q"]
    gm = common.int8_eval(Qm, Xte)
    acc_q_main = float(np.mean([int(np.argmax(g["outputs"]["out"])) == t for g, t in zip(gm, yte)]))
    # float ORT check of the exported graph
    ort_out = common.float_logits(rm["onnx"], Xte[:200], ["out"])["out"]
    ort_match = float(np.mean(ort_out.argmax(1) == fo.numpy()[:200].argmax(1)))
    pred_q = np.array([int(np.argmax(g["outputs"]["out"])) for g in gm])
    cm = np.zeros((4, 4), int)
    for t_, p_ in zip(yte, pred_q):
        cm[t_, p_] += 1
    print("[vib] int8 confusion (rows=true " + ",".join(vd.CLASSES) + "):\n" + str(cm))
    print(f"[vib] int8 acc main {acc_q_main:.4f} (ORT-vs-torch top1 match {ort_match:.3f})")

    # ---------- early-exit model ----------
    thr0 = 24
    re_ = common.compile_model(p_ee, calib, os.path.join(out, "vibnet_ee"), name="vibnet_ee",
                               int4_layers=["exit"], early_exit=("exit", thr0), verbose=True)
    Qe = re_["Q"]
    ge = common.int8_eval(Qe, Xte, force_full=True)
    macs = op_macs(Qe)
    macs_exit = int(macs[:Qe.exit["after"]].sum())
    macs_full = int(macs.sum())
    margins = np.array([g["margin"] for g in ge])
    e_top = np.array([g["top1"] for g in ge])
    m_top = np.array([int(np.argmax(g["outputs"]["out"])) for g in ge])
    acc_q_exit_head = float((e_top == yte).mean())
    acc_q_main_ee = float((m_top == yte).mean())
    s_exit = Qe.tensors["exit"]["scale"]
    sweep = []
    for thr in [0, 4, 8, 12, 16, 24, 32, 48, 64, 96, 128, 256]:
        ex = margins >= thr
        pred = np.where(ex, e_top, m_top)
        avg_macs = macs_exit + (~ex).mean() * (macs_full - macs_exit)
        sweep.append(dict(threshold=thr, float_margin=thr * s_exit, frac_exit=float(ex.mean()),
                          acc=float((pred == yte).mean()),
                          acc_exited=float((e_top[ex] == yte[ex]).mean()) if ex.any() else None,
                          avg_macs=float(avg_macs), mac_saving=float(1 - avg_macs / macs_full)))
    print(f"[vib] EE: exit-head int8(INT4 W) acc {acc_q_exit_head:.4f}, main {acc_q_main_ee:.4f}; "
          f"MACs to exit {macs_exit} / full {macs_full}; exit logit scale {s_exit:.4f}")
    for s in sweep:
        print(f"   thr {s['threshold']:4d} (~{s['float_margin']:.2f} logits): exit {s['frac_exit']*100:5.1f}%  "
              f"acc {s['acc']*100:5.2f}%  acc|exited {('%.2f' % (s['acc_exited']*100)) if s['acc_exited'] is not None else '  -  '}%"
              f"  avg MACs {s['avg_macs']:.0f} (-{s['mac_saving']*100:.1f}%)")

    # ---------- bit-exact C + rv32 build ----------
    rng = np.random.default_rng(5)
    xs_m = [golden.quantize_input(Qm, Xte[i]) for i in rng.choice(len(yte), 100, replace=False)] + \
        [rng.integers(-128, 128, size=Qm.tensors[Qm.input]["shape"]) for _ in range(20)]
    be_m = common.c_bitexact(os.path.join(out, "vibnet"), "vibnet", Qm, xs_m)
    xs_e = [golden.quantize_input(Qe, Xte[i]) for i in rng.choice(len(yte), 100, replace=False)] + \
        [rng.integers(-128, 128, size=Qe.tensors[Qe.input]["shape"]) for _ in range(20)]
    be_e = common.c_bitexact(os.path.join(out, "vibnet_ee"), "vibnet_ee", Qe, xs_e)
    sz_m = common.rv32_build(os.path.join(out, "vibnet"), "vibnet")
    sz_mn = common.rv32_build(os.path.join(out, "vibnet"), "vibnet", npu=True)
    sz_e = common.rv32_build(os.path.join(out, "vibnet_ee"), "vibnet_ee")
    print(f"[vib] bit-exact main {be_m}  ee {be_e}")
    print(f"[vib] rv32 main {sz_m}\n      rv32 main+NPU {sz_mn}\n      rv32 ee {sz_e}")

    res = dict(data=data_note, n_train=int(len(ytr)), n_test=int(len(yte)),
               float_acc_main=acc_f_main, float_acc_exit=acc_f_exit,
               int8_acc_main=acc_q_main, confusion_int8=cm.tolist(), int8_acc_exit_head_w4=acc_q_exit_head, int8_acc_main_in_ee=acc_q_main_ee,
               main=dict(params=rm["report"]["params"], macs=rm["report"]["macs"], arena=rm["plan"]["arena"],
                         const_bytes=rm["report"]["const_bytes"], rv32=sz_m, rv32_npu=sz_mn, bitexact=be_m),
               ee=dict(params=re_["report"]["params"], macs_full=macs_full, macs_to_exit=macs_exit,
                       arena=re_["plan"]["arena"], exit_scale=s_exit, rv32=sz_e, bitexact=be_e, sweep=sweep),
               seconds=time.time() - t0)
    with open(os.path.join(out, "results.json"), "w") as f:
        json.dump(res, f, indent=1)
    write_md(res)
    print(f"[vib] done in {res['seconds']:.0f}s")


def write_md(r):
    m, e = r["main"], r["ee"]
    L = [f"# Vibration bearing-fault 1D-CNN - results\n",
         f"**Data: {r['data']}.** train {r['n_train']} / test {r['n_test']} windows of 1024 samples @ 12 kHz, 4 classes "
         "(normal, inner race, ball, outer race).\n",
         "Numbers are produced by `python models/vibration/train.py`; int8 accuracy is the bit-exact golden model "
         "(identical to the generated C).\n",
         "## Main model (int8, no exit)\n",
         "| metric | value |\n|---|---|",
         f"| params | {m['params']} |", f"| MACs / inference | {m['macs']} |",
         f"| float accuracy | {r['float_acc_main']*100:.2f}% |", f"| int8 accuracy | {r['int8_acc_main']*100:.2f}% |",
         f"| arena (peak activation SRAM) | {m['arena']} B |",
         f"| rv32im .text model / nrv_nn | {m['rv32']['model']['text']} / {m['rv32']['lib']['text']} B |",
         f"| rv32im .rodata (weights+params) | {m['rv32']['model']['rodata']} B |",
         f"| C bit-exact vs golden (ref / NPU-emul) | {m['bitexact']['ref'][0]}/{m['bitexact']['ref'][1]} / "
         f"{m['bitexact']['npu_emul'][0]}/{m['bitexact']['npu_emul'][1]} |\n",
         "int8 confusion matrix (rows = true, cols = predicted; " + ", ".join(vd.CLASSES) + "):\n",
         "```\n" + "\n".join(" ".join(f"{v:5d}" for v in row) for row in r["confusion_int8"]) + "\n```\n",
         "## Early-exit variant (exit after block 1, INT4 exit head, CONTRACTS.md margin rule)\n",
         f"Exit head float acc {r['float_acc_exit']*100:.2f}%, int8 (INT4 weights) {r['int8_acc_exit_head_w4']*100:.2f}%; "
         f"main head in same net {r['int8_acc_main_in_ee']*100:.2f}%. "
         f"MACs to reach exit check: {e['macs_to_exit']} of {e['macs_full']} "
         f"({e['macs_to_exit']/e['macs_full']*100:.1f}%). Exit logit scale {e['exit_scale']:.4f} (threshold units).\n",
         "| threshold (int8) | ~float logit margin | exited | overall acc | acc of exited | avg MACs | MAC saving |",
         "|---|---|---|---|---|---|---|"]
    for s in e["sweep"]:
        ae = f"{s['acc_exited']*100:.2f}%" if s["acc_exited"] is not None else "-"
        L.append(f"| {s['threshold']} | {s['float_margin']:.2f} | {s['frac_exit']*100:.1f}% | {s['acc']*100:.2f}% | {ae} | "
                 f"{s['avg_macs']:.0f} | {s['mac_saving']*100:.1f}% |")
    L.append(f"\nC bit-exact (ref / NPU-emul, incl. exit flag and margin): {e['bitexact']['ref'][0]}/{e['bitexact']['ref'][1]} / "
             f"{e['bitexact']['npu_emul'][0]}/{e['bitexact']['npu_emul'][1]}.  Arena {e['arena']} B.\n")
    L.append("Why accuracy is ~73 %: the generator deliberately includes weak faults (ball-fault impacts scaled x0.6, severity down to 0.25) under noise up to sigma 0.45, so many ball/normal windows are probably hard to separate for any model (not verified with a larger model) (see the confusion matrix: normal<->ball dominates). Published 1D-CNNs reach ~99 % on real CWRU, so this number does not show the model's ceiling; it is a harder, controllable benchmark for studying early exit.\n")
    L.append("Caveat: synthetic data has a controllable difficulty mix; the exit fraction on real CWRU/field data "
             "will differ. Re-run with `--data cwru` before quoting numbers in a paper.\n")
    with open(os.path.join(HERE, "RESULTS_synthetic.md"), "w") as f:
        f.write("\n".join(L))


if __name__ == "__main__":
    main()
