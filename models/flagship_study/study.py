#!/usr/bin/env python3
"""
Flagship study (Gap 1): confidence/energy-adaptive bit-plane cascade vs static precision,
on REAL data (CWRU bearing vibration, 10 classes, clean + noisy test), using the BIT-EXACT
integer model produced by nrvc (golden.run_batch == generated C, see compiler/tests).

Compared operating points (energy = MAC counts per precision x per-MAC energy, see ENERGY):
  (i)   static INT8          (QAT-8 model)
  (ii)  static INT4 / W4A8   (separately QAT-trained INT4 model)
  (iii) tuned static mixed precision: per-layer INT4/INT8 picked by a greedy sensitivity search on the
        validation set, every configuration on the greedy path QAT-fine-tuned (strong baseline)
  (iv)  cascade, full recompute: cheap pass = high bit-plane; escalate = recompute the whole INT8 model
  (v)   cascade, partial-sum reuse (CONTRACTS.md 5, what the generated C does): escalate = low plane of
        the reuse layer + exact recompute of later layers
  (v+)  cascade, delta reuse UPPER BOUND: every later bit-plane layer also reuses its hi-plane partial
        sums and only recomputes hi-plane MACs for inputs that changed (needs int32 buffers for every layer)
  (lit) two-model cascade (INT4 model -> INT8 model), the usual literature cascade (1.5x weight storage)
  each cascade for bit-plane-PTQ weights and bit-plane-AWARE trained weights, at many thresholds;
  plus an energy-level sweep of the EXIT / ESCALATE / ACCEPT_CHEAP / SKIP policy.

  python models/flagship_study/train_variants.py [--arch small]   # trains/caches models (ckpt/)
  python models/flagship_study/study.py [--arch base|small]        # -> results_<arch>.json, *.png, RESULTS.md
"""
import argparse
import json
import os
import sys
import tempfile
import time
import numpy as np
import torch

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(HERE, "..", "vibration"))
import common  # noqa: E402
import qat  # noqa: E402
import cwru  # noqa: E402
from cwru_model import VibNetQ  # noqa: E402
from nrvc import golden  # noqa: E402
import train_variants as tv  # noqa: E402

SCRATCH = os.environ.get("NRV_SCRATCH", os.path.join(tempfile.gettempdir(), "nrv_flagship_study"))

# ---------------------------------------------------------------------------------------------
# Per-MAC energy models (ESTIMATES; sources in the repo).  'bp2' = both planes of a bit-plane layer
# in one pass, which reads 8 bits/weight and is costed like W8A8.
ENERGY = {
    "sky130": dict(w8=16.85, w4=8.96, sram_word=0.0,
                   src="asic/README.md s5: post-layout SKY130 tt 1.8 V 50 MHz, VCD-annotated, adaptive core, "
                       "0% act. sparsity; W8A8 16.85 pJ/MAC, W4A8 8.96 pJ/MAC (INT8-only baseline core: 13.54)"),
    "45nm": dict(w8=629.3 / 512, w4=359.7 / 512, sram_word=2.0,
                 src="sim/npu_v2/RESULTS.md s3.2: RTL counters x Horowitz-45nm table incl. 1 KB SRAM traffic, "
                     "0% sparsity: 629.3 pJ / 512 MAC (W8A8), 359.7 pJ / 512 MAC (W4A8); 2 pJ per 32-bit SRAM word"),
    "macs": dict(w8=1.0, w4=0.5, sram_word=0.0, src="pure MAC count, a 4-bit-weight MAC counted as 1/2"),
}
E8_BASELINE_CORE = 13.54


def calib_data(n=512, seed=5):
    rng = np.random.default_rng(seed)
    g = cwru.train_batches(rng, batch=128)
    xs = []
    while sum(len(x) for x in xs) < n:
        xb, _ = next(g)
        if xb is not None:
            xs.append(xb)
    return np.concatenate(xs)[:n]


class Compiler:
    def __init__(self, arch, seed=0):
        self.arch = arch
        self.dir = os.path.join(SCRATCH, f"{arch}_s{seed}")
        os.makedirs(self.dir, exist_ok=True)
        self.calib = calib_data()
        self.names = None

    def compile(self, model, modes, tag, int4_idx=(), bitplane=None):
        m = qat.materialize(model, modes)
        p = os.path.join(self.dir, f"{tag}.onnx")
        common.export_onnx(m, (1, cwru.WIN), p)
        names = self.layer_names(p)
        bp = None
        if bitplane is not None:
            bp = [names[i] for i in bitplane]
        r = common.compile_model(p, self.calib, os.path.join(self.dir, tag), name=tag.replace("-", "_"),
                                 int4_layers=[names[i] for i in int4_idx], bitplane=bp,
                                 input_qparams=(cwru.INPUT_SCALE, cwru.INPUT_ZP), verbose=False)
        return r["Q"]

    def layer_names(self, onnx_path):
        if self.names is None:
            from nrvc.frontend import load_onnx
            G, _ = load_onnx(onnx_path)
            self.names = [n.name for n in G.nodes if n.op in ("fc", "conv")]
        return self.names


def mac_layers(Q):
    """indices (into Q.ops) of fc/conv ops in order, and their MACs"""
    idx = [i for i, op in enumerate(Q.ops) if op["op"] in ("fc", "conv", "dwconv")]
    return idx, [golden.op_macs(Q, Q.ops[i]) for i in idx]


def logits(Q, Xq, cheap=()):
    return golden.run_batch(Q, Xq, cheap_layers=cheap)[Q.outputs[0]].reshape(len(Xq), -1)


def margins(L):
    s = np.sort(L, axis=1)
    return s[:, -1] - s[:, -2], np.argmax(L, axis=1)


def static_energy(Q, E):
    idx, m = mac_layers(Q)
    return sum((E["w4"] if Q.ops[i]["wbits"] == 4 else E["w8"]) * mm for i, mm in zip(idx, m))


# ---------------------------------------------------------------------------------------------
def eval_cascade(Q, Xq, y, E_all):
    """Bit-plane cascade: per-sample cheap logits, full logits, and cost components."""
    C = Q.cascade
    bp = C["layers"]
    f0 = C["first"]
    envc = golden.run_batch(Q, Xq, cheap_layers=bp, keep=True)
    envf = golden.run_batch(Q, Xq, keep=True)
    out = Q.outputs[0]
    Lc = envc[out].reshape(len(Xq), -1)
    Lf = envf[out].reshape(len(Xq), -1)
    idx, mm = mac_layers(Q)
    macs = dict(zip(idx, mm))
    # delta density of the input of every bit-plane layer after the reuse layer (per sample)
    dens = {}
    for i in bp:
        if i <= f0:
            continue
        t = Q.ops[i]["inputs"][0]
        d = (envc[t] != envf[t]).reshape(len(Xq), -1).mean(axis=1)
        dens[i] = d
    store_words = Q.size(Q.ops[f0]["output"])
    costs = {}
    for en, E in E_all.items():
        cheap = sum((E["w4"] if i in bp else E["w8"]) * m for i, m in macs.items())
        cheap += E["sram_word"] * store_words                    # write acc_hi of the reuse layer
        esc_reuse = sum((E["w4"] if i == f0 else E["w8"]) * m for i, m in macs.items() if i >= f0)
        esc_reuse += E["sram_word"] * store_words                # read it back
        esc_full = sum(E["w8"] * m for m in macs.values())
        esc_delta = np.zeros(len(Xq))
        for i, m in macs.items():
            if i < f0:
                continue
            if i == f0:
                esc_delta += E["w4"] * m
            elif i in bp:
                esc_delta += E["w4"] * m * (1 + dens[i])         # lo plane + hi plane on changed inputs
            else:
                esc_delta += E["w8"] * m
        esc_delta += E["sram_word"] * sum(Q.size(Q.ops[i]["output"]) for i in bp if i >= f0) * 2
        costs[en] = dict(cheap=cheap, esc_reuse=esc_reuse, esc_full=esc_full, esc_delta=esc_delta)
    mc, pc = margins(Lc)
    pf = np.argmax(Lf, axis=1)
    return dict(mc=mc, pc=pc, pf=pf, y=y, costs=costs, dens={int(k): float(v.mean()) for k, v in dens.items()},
                store_bytes=4 * store_words, acc_cheap=float((pc == y).mean()), acc_full=float((pf == y).mean()))


def sweep(ev, thresholds, energy="sky130"):
    rows = []
    c = ev["costs"][energy]
    for t in thresholds:
        ex = ev["mc"] >= t
        pred = np.where(ex, ev["pc"], ev["pf"])
        p = 1 - ex.mean()
        esc = ~ex
        row = dict(thr=int(t), esc_rate=float(p), acc=float((pred == ev["y"]).mean()),
                   E_full=float(c["cheap"] + p * c["esc_full"]),
                   E_reuse=float(c["cheap"] + p * c["esc_reuse"]),
                   E_delta=float(c["cheap"] + (c["esc_delta"] * esc).mean()))
        rows.append(row)
    return rows


def two_model_sweep(L4, L8, y, Es, thresholds):
    m4, p4 = margins(L4)
    p8 = np.argmax(L8, axis=1)
    rows = []
    for t in thresholds:
        ex = m4 >= t
        p = 1 - ex.mean()
        rows.append(dict(thr=int(t), esc_rate=float(p), acc=float((np.where(ex, p4, p8) == y).mean()),
                         E=float(Es[0] + p * Es[1])))
    return rows


def pareto(points):
    """points: list of (E, acc, label) -> non-dominated subset (lower E, higher acc)"""
    pts = sorted(points, key=lambda p: (p[0], -p[1]))
    out, best = [], -1
    for p in pts:
        if p[1] > best:
            out.append(p)
            best = p[1]
    return out


# ---------------------------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--arch", default="base")
    ap.add_argument("--qsteps", type=int, default=1500)
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--plots-only", action="store_true", help="redraw plots from results_<arch>.json")
    a = ap.parse_args()
    if a.plots_only:
        plots(json.load(open(os.path.join(HERE, f"results_{a.arch}.json"))))
        return
    t0 = time.time()
    torch.manual_seed(a.seed)
    arch = a.arch
    seed = a.seed
    cdir = tv.ckpt_dir_for(seed)
    qseed = 1 + 100 * seed
    comp = Compiler(arch, seed=seed)
    mf = tv.get_float(arch, 4000, seed=seed, ckpt_dir=cdir)
    q0 = VibNetQ.from_bn(mf)
    models = {nm: tv.get_qat(arch, nm, md, q0, a.qsteps, seed=qseed, ckpt_dir=cdir) for nm, md in
              [("q8", ["8"]), ("q4", ["4"]), ("bp_ptq", ["bp"]), ("bp_aware", ["bp", "bphi"])]}
    te = cwru.test_sets()
    Xv, yv = cwru.val_sets()
    n_val_half = len(yv) // 2
    Xvn, yvn = Xv[n_val_half:], yv[n_val_half:]     # pure noisy validation slice (U[-4, 8] dB)
    nL = len(qat.qlayers(q0))
    R = dict(arch=arch, seed=seed, energy_models={k: v["src"] for k, v in ENERGY.items()},
             n_test=int(len(te["clean"][1])), n_val=int(len(yv)))

    def q_inputs(Q, X):
        return golden.quantize_input_batch(Q, X)

    # ---------------- static INT8 / INT4 ----------------
    Q8 = comp.compile(models["q8"], "8", "q8")
    Q4 = comp.compile(models["q4"], "4", "q4", int4_idx=range(nL))
    idx, macs = mac_layers(Q8)
    R["layer_macs"] = macs
    R["total_macs"] = int(sum(macs))
    Xq = {k: q_inputs(Q8, te[k][0]) for k in ("clean", "noisy", "hard")}   # same input qparams for every model
    Xvq = q_inputs(Q8, Xv)
    Xvnq = Xvq[n_val_half:]
    y = te["clean"][1]
    stat = {}
    L8 = {k: logits(Q8, Xq[k]) for k in Xq}
    L4 = {k: logits(Q4, Xq[k]) for k in Xq}
    for nm, Q, L in (("INT8", Q8, L8), ("INT4", Q4, L4)):
        stat[nm] = dict(acc={k: float((np.argmax(L[k], 1) == y).mean()) for k in L},
                        val_acc=float((np.argmax(logits(Q, Xvq), 1) == yv).mean()),
                        val_noisy_acc=float((np.argmax(logits(Q, Xvnq), 1) == yvn).mean()),
                        E={en: static_energy(Q, E) for en, E in ENERGY.items()})
    stat["INT8"]["E"]["sky130_baseline_core"] = E8_BASELINE_CORE * R["total_macs"]
    R["float_acc"] = {k: qat.float_acc(q0, *te[k]) for k in ("clean", "noisy", "hard")}
    print(f"[study s{seed}] float", R["float_acc"], " INT8", stat["INT8"]["acc"], " INT4", stat["INT4"]["acc"], flush=True)

    # ---------------- (iii) greedy mixed precision ----------------
    cur = []
    path = [dict(int4=[], val_ptq=float((np.argmax(logits(Q8, Xvq), 1) == yv).mean()))]
    while len(cur) < nL:
        best = None
        for j in range(nL):
            if j in cur:
                continue
            cfg = cur + [j]
            modes = ["4" if k in cfg else "8" for k in range(nL)]
            Qm = comp.compile(q0, modes, "greedy_probe", int4_idx=cfg)
            acc = float((np.argmax(logits(Qm, Xvq), 1) == yv).mean())
            score = (acc, macs[j])          # most accurate; ties -> bigger MAC saving
            if best is None or score > best[0]:
                best = (score, j)
        cur = cur + [best[1]]
        path.append(dict(int4=list(cur), val_ptq=best[0][0]))
        print(f"[study s{seed}] greedy: INT4 layers {cur} val(PTQ) {best[0][0]:.4f}", flush=True)
    mixed = []
    for st in path:
        cfg = st["int4"]
        modes = ["4" if k in cfg else "8" for k in range(nL)]
        tag = "mixed_" + ("".join(str(k) for k in sorted(cfg)) or "none")
        m = tv.get_qat(arch, tag, [modes], q0, a.qsteps, seed=qseed, ckpt_dir=cdir)
        Qm = comp.compile(m, modes, tag, int4_idx=cfg)
        L = {k: logits(Qm, Xq[k]) for k in Xq}
        vacc = float((np.argmax(logits(Qm, Xvq), 1) == yv).mean())
        vnacc = float((np.argmax(logits(Qm, Xvnq), 1) == yvn).mean())
        mixed.append(dict(int4=sorted(cfg), val_acc=vacc, val_noisy_acc=vnacc,
                          acc={k: float((np.argmax(L[k], 1) == y).mean()) for k in L},
                          E={en: static_energy(Qm, E) for en, E in ENERGY.items()}))
        print(f"[study s{seed}] mixed {cfg}: test {mixed[-1]['acc']}", flush=True)

    # ---------------- distribution-shift protocol (tune on noisy/val, eval on hard) ----------------
    E8_sky = stat["INT8"]["E"]["sky130"]
    cands = [dict(name="INT8", int4=[], val_acc=stat["INT8"]["val_acc"],
                  val_noisy_acc=stat["INT8"]["val_noisy_acc"],
                  hard_acc=stat["INT8"]["acc"]["hard"], E_rel=1.0)]
    cands += [dict(name=f"mixed_{m['int4']}", int4=m["int4"], val_acc=m["val_acc"],
                   val_noisy_acc=m["val_noisy_acc"],
                   hard_acc=m["acc"]["hard"], E_rel=m["E"]["sky130"] / E8_sky)
              for m in mixed]
    cands.append(dict(name="INT4", int4=list(range(nL)), val_acc=stat["INT4"]["val_acc"],
                      val_noisy_acc=stat["INT4"]["val_noisy_acc"],
                      hard_acc=stat["INT4"]["acc"]["hard"], E_rel=stat["INT4"]["E"]["sky130"] / E8_sky))
    dist_shift = {}
    for vkey in ("val_acc", "val_noisy_acc"):
        v_ref = stat["INT8"][vkey]
        picks = {}
        for eps_nm, eps in (("eq_int8", 0.0), ("m025", 0.0025), ("m100", 0.01)):
            ok = [c for c in cands if c[vkey] >= v_ref - eps - 1e-12]
            best = min(ok, key=lambda c: c["E_rel"]) if ok else cands[0]
            picks[eps_nm] = best
        dist_shift[vkey] = picks

    # ---------------- cascades ----------------
    thresholds = list(range(0, 40, 1)) + list(range(40, 128, 8)) + [1 << 20]
    casc = {}
    variants = {"all": list(range(nL)), "no_first": list(range(1, nL))}
    for wname in ("bp_ptq", "bp_aware"):
        for vname, layers in variants.items():
            Qb = comp.compile(models[wname], "bp", f"{wname}_{vname}", bitplane=layers)
            res = {}
            for k in Xq:
                ev = eval_cascade(Qb, Xq[k], y, ENERGY)
                res[k] = dict(acc_cheap=ev["acc_cheap"], acc_full=ev["acc_full"], store_bytes=ev["store_bytes"],
                              delta_density=ev["dens"],
                              cost={en: {kk: (float(np.mean(vv)) if np.ndim(vv) else float(vv)) for kk, vv in c.items()}
                                    for en, c in ev["costs"].items()},
                              sweep={en: sweep(ev, thresholds, en) for en in ENERGY})
                if k in ("noisy", "hard"):
                    # escalation rate per SNR bin at a mid threshold (adaptivity)
                    snr = te[k + "_snr"]
                    res[k]["esc_by_snr"] = {}
                    for t in (4, 8, 16):
                        bins = []
                        for lo in (range(-4, 8, 2) if k == "noisy" else range(-10, -2, 2)):
                            sel = (snr >= lo) & (snr < lo + 2)
                            bins.append(dict(snr=f"[{lo},{lo + 2})", esc=float((ev["mc"][sel] < t).mean()),
                                             acc_cheap=float((ev["pc"][sel] == y[sel]).mean()),
                                             acc_full=float((ev["pf"][sel] == y[sel]).mean())))
                        res[k]["esc_by_snr"][t] = bins
                    res[k]["_ev"] = ev
            casc[f"{wname}/{vname}"] = res
            print(f"[study] cascade {wname}/{vname}: cheap {res['noisy']['acc_cheap']:.4f} full {res['noisy']['acc_full']:.4f} "
                  f"(clean {res['clean']['acc_cheap']:.4f}/{res['clean']['acc_full']:.4f}) store {res['noisy']['store_bytes']} B", flush=True)
    two = {k: {en: two_model_sweep(L4[k], L8[k], y, (stat["INT4"]["E"][en], stat["INT8"]["E"][en]), thresholds)
               for en in ENERGY} for k in Xq}

    # ---------------- energy-level policy sweep ----------------
    # Fraction f of inferences arrive while energy_level < min_level (ACCEPT_CHEAP), s while < skip_level (SKIP);
    # the rest run the full policy (EXIT/ESCALATE).  Report accuracy over *all* events (a skipped event counts
    # as a miss) and over answered events, and mean energy.
    pol = []
    for key in ("bp_ptq/no_first", "bp_aware/no_first"):
        for split in ("noisy", "hard"):
            ev = casc[key][split]["_ev"]
            for thr in (4, 8, 16, 32):
                ex = ev["mc"] >= thr
                acc_pol = float((np.where(ex, ev["pc"], ev["pf"]) == y).mean())
                p = 1 - ex.mean()
                c = ev["costs"]["sky130"]
                E_pol = c["cheap"] + p * c["esc_reuse"]
                for f in (0.0, 0.25, 0.5, 0.75, 1.0):
                    for s in (0.0, 0.2):
                        if f + s > 1:
                            continue
                        run = 1 - f - s
                        acc_ans = (run * acc_pol + f * ev["acc_cheap"]) / max(run + f, 1e-9)
                        pol.append(dict(model=key, split=split, thr=thr, f_low=f, f_skip=s, esc_rate=float(p),
                                        acc_answered=float(acc_ans),
                                        acc_all_events=float(run * acc_pol + f * ev["acc_cheap"]),
                                        E_uJ=float((run * E_pol + f * c["cheap"]) / 1e6)))
    best_key = "bp_ptq/no_first"
    for k in casc:
        for kk in casc[k]:
            casc[k][kk].pop("_ev", None)

    R.update(static=stat, mixed=mixed, greedy_path=path, dist_shift=dist_shift,
             cascade=casc, two_model=two, policy=pol,
             policy_model=best_key, seconds=time.time() - t0)
    out_name = f"results_{arch}.json" if seed == 0 else f"results_{arch}_s{seed}.json"
    with open(os.path.join(HERE, out_name), "w") as f:
        json.dump(R, f, indent=1)
    if seed == 0:
        plots(R)
    print(f"[study s{seed}] done in {R['seconds']:.0f}s")


# ---------------------------------------------------------------------------------------------
def plots(R):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    arch = R["arch"]
    for split in ("noisy", "clean", "hard"):
        for en, unit, sc in (("sky130", "uJ / inference (SKY130 post-layout pJ/MAC, estimate)", 1e-6),
                             ("macs", "INT8-equivalent MACs (W4 MAC = 1/2)", 1e-3)):
            fig, ax = plt.subplots(figsize=(8.5, 5.5))
            s = R["static"]
            ax.scatter([s["INT8"]["E"][en] * sc], [s["INT8"]["acc"][split] * 100], marker="s", s=70, c="k",
                       label="(i) static INT8", zorder=5)
            ax.scatter([s["INT4"]["E"][en] * sc], [s["INT4"]["acc"][split] * 100], marker="D", s=70, c="tab:red",
                       label="(ii) static INT4 (QAT)", zorder=5)
            mx = [(m["E"][en] * sc, m["acc"][split] * 100) for m in R["mixed"]]
            ax.plot(*zip(*mx), "o--", c="tab:purple", label="(iii) static mixed (greedy+QAT)", zorder=4)
            sty = {"bp_aware/no_first": ("tab:blue", "bp-aware"), "bp_ptq/no_first": ("tab:cyan", "bp-PTQ")}
            for key, (col, lab) in sty.items():
                sw = R["cascade"][key][split]["sweep"][en]
                acc = [r["acc"] * 100 for r in sw]
                ax.plot([r["E_full"] * sc for r in sw], acc, ":", c=col, label=f"(iv) {lab} cascade, full recompute")
                ax.plot([r["E_reuse"] * sc for r in sw], acc, "-", c=col, label=f"(v) {lab} cascade, reuse (C impl.)")
                ax.plot([r["E_delta"] * sc for r in sw], acc, "-.", c=col, alpha=0.6,
                        label=f"(v+) {lab} cascade, delta-reuse bound")
            tm = R["two_model"][split][en]
            ax.plot([r["E"] * sc for r in tm], [r["acc"] * 100 for r in tm], "-", c="tab:orange", alpha=0.7,
                    label="(lit) INT4-model -> INT8-model cascade")
            lo = min(s["INT4"]["acc"][split], min(m["acc"][split] for m in R["mixed"])) * 100 - 1.5
            hi = max(s["INT8"]["acc"][split], s["INT4"]["acc"][split],
                     max(m["acc"][split] for m in R["mixed"])) * 100 + 1.0
            ax.set_ylim(max(lo, 50), min(hi, 100.2))
            ax.set_xlabel(unit)
            ax.set_ylabel(f"test accuracy (%), CWRU 10-class, {split}")
            ax.set_title(f"Accuracy vs energy, arch '{arch}', {split} test (n={R['n_test']})")
            ax.grid(alpha=0.3)
            ax.legend(fontsize=7, loc="lower right")
            fig.tight_layout()
            fig.savefig(os.path.join(HERE, f"pareto_{arch}_{split}_{en}.png"), dpi=110)
            plt.close(fig)
    # policy plot
    fig, axs = plt.subplots(1, 2, figsize=(11, 4.5))
    for ax, split in zip(axs, ("noisy", "hard")):
        for thr in (4, 8, 16, 32):
            pts = [p for p in R["policy"] if p["thr"] == thr and p["f_skip"] == 0 and p["split"] == split
                   and p["model"] == "bp_ptq/no_first"]
            ax.plot([p["E_uJ"] for p in pts], [p["acc_answered"] * 100 for p in pts], "o-", label=f"threshold {thr}")
            for p in pts:
                ax.annotate(f"{int(p['f_low'] * 100)}%", (p["E_uJ"], p["acc_answered"] * 100), fontsize=7)
        s = R["static"]
        ax.axhline(s["INT8"]["acc"][split] * 100, c="k", ls=":", lw=1, label="static INT8")
        ax.axhline(s["INT4"]["acc"][split] * 100, c="tab:red", ls=":", lw=1, label="static INT4")
        ax.set_xlabel("mean uJ / inference (SKY130 estimate)")
        ax.set_ylabel(f"accuracy (%) - {split}")
        ax.set_title(f"bp-PTQ cascade, {split}: label = % low-energy events", fontsize=9)
        ax.grid(alpha=0.3)
        ax.legend(fontsize=7)
    fig.tight_layout()
    fig.savefig(os.path.join(HERE, f"policy_{arch}.png"), dpi=110)
    plt.close(fig)


if __name__ == "__main__":
    main()
