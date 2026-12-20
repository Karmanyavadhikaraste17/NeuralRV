#!/usr/bin/env python3
"""
NeuralRV - Speech Commands KWS: ONE-COMMAND pipeline for the student's own PC (Windows/Linux/macOS).

    python models/kws_dscnn/run_kws_pc.py --quick        # 10-15 min smoke test (small subset, 3 epochs)
    python models/kws_dscnn/run_kws_pc.py                # full run (download 2.3 GB once, ~1-3 h on CPU)

What it does (each step is cached, so re-running continues where it stopped):
  1. downloads Google Speech Commands v0.02 (2.3 GB) with resume, extracts it safely
  2. computes MFCC features (49x10, identical to train.py / the MCU front end) in parallel, caches .npz
  3. trains DS-CNN-S (64 ch, MLPerf Tiny KWS architecture) and DS-CNN-32 (fits the own-core SoC with INT4)
  4. compiles both with nrvc: INT8, W4A8 (INT4 pointwise+FC), bit-plane cascade (CONTRACTS.md 5)
  5. evaluates on the official test list: float, bit-exact INT8, INT4, cascade at many thresholds +
     escalation rate + estimated energy per inference (labelled estimates)
  6. optional: C bit-exact check + rv32 size (only if gcc / riscv gcc are on PATH; skipped otherwise)
  7. writes RESULTS_real.md and packs  kws_results_for_claude.zip  (NO dataset inside, ~1-5 MB)
     -> send that zip back to Claude.

Nothing is written outside --data-dir (dataset + features) and models/kws_dscnn/runs/.
"""
import argparse
import json
import os
import platform
import shutil
import sys
import tarfile
import time
import urllib.request
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, HERE)

URL = "http://download.tensorflow.org/data/speech_commands_v0.02.tar.gz"
EXPECTED_BYTES = 2428923189          # size published for v0.02 (checked against Content-Length too)

# per-MAC energy (pJ) from this repo's SKY130 post-layout estimates (asic/README.md), labelled estimates
E_PJ = {"v2.0_postroute": {"w8": 16.85, "w4": 8.96},
        "v2.1_postGRT": {"w8": 14.32, "w4": 7.59}}


def log(*a):
    print(time.strftime("[%H:%M:%S]"), *a, flush=True)


# ------------------------------------------------------------------ 0. environment
def check_env():
    missing = []
    for mod in ("numpy", "torch", "onnx", "onnxruntime"):
        try:
            __import__(mod)
        except ImportError:
            missing.append(mod)
    if missing:
        print("\nMissing Python packages:", ", ".join(missing))
        print("Install with:\n  pip install numpy onnx onnxruntime\n"
              "  pip install torch --index-url https://download.pytorch.org/whl/cpu\n")
        sys.exit(1)
    import numpy, torch, onnx  # noqa: E401
    return dict(python=sys.version.split()[0], platform=platform.platform(), numpy=numpy.__version__,
                torch=torch.__version__, onnx=onnx.__version__, cpus=os.cpu_count())


# ------------------------------------------------------------------ 1. download + extract
def download(data_dir):
    os.makedirs(data_dir, exist_ok=True)
    if os.path.isfile(os.path.join(data_dir, "yes", "0a7c2a8d_nohash_0.wav")) or \
            os.path.isfile(os.path.join(data_dir, ".extracted")):
        log("dataset already extracted:", data_dir)
        return
    tgz = os.path.join(data_dir, "speech_commands_v0.02.tar.gz")
    for attempt in range(1, 11):
        have = os.path.getsize(tgz) if os.path.exists(tgz) else 0
        try:
            req = urllib.request.Request(URL, headers={"Range": f"bytes={have}-"} if have else {})
            with urllib.request.urlopen(req, timeout=60) as r:
                total = have + int(r.headers.get("Content-Length", 0))
                if have and r.status != 206:      # server ignored Range -> restart
                    have, total = 0, int(r.headers.get("Content-Length", 0))
                    open(tgz, "wb").close()
                if have >= EXPECTED_BYTES:
                    break
                log(f"downloading {URL}  ({have/1e6:.0f} / {total/1e6:.0f} MB already) attempt {attempt}")
                with open(tgz, "ab") as f:
                    done, t0, last = have, time.time(), 0
                    while True:
                        chunk = r.read(1 << 20)
                        if not chunk:
                            break
                        f.write(chunk)
                        done += len(chunk)
                        if time.time() - last > 10:
                            last = time.time()
                            rate = (done - have) / max(1e-3, last - t0) / 1e6
                            print(f"   {done/1e6:8.0f} / {total/1e6:.0f} MB  ({rate:.1f} MB/s)", flush=True)
            if os.path.getsize(tgz) >= total > 0:
                break
        except Exception as e:  # network hiccup -> resume
            if "416" in str(e):   # range not satisfiable = already complete
                break
            log("download interrupted:", e, "- retrying in 10 s")
            time.sleep(10)
    size = os.path.getsize(tgz)
    log(f"archive size {size} bytes (expected about {EXPECTED_BYTES})")
    if size < 0.98 * EXPECTED_BYTES:
        sys.exit("download incomplete - run the script again to resume")
    log("extracting (a few minutes) ...")
    with tarfile.open(tgz) as t:
        kw = {"filter": "data"} if hasattr(tarfile, "data_filter") else {}
        t.extractall(data_dir, **kw)
    open(os.path.join(data_dir, ".extracted"), "w").write("ok\n")
    log("extracted. You may delete", tgz, "to free 2.3 GB.")


# ------------------------------------------------------------------ 2. features
def _feat_job(args):
    import numpy as np
    from train import mfcc, read_wav
    path, shift, noise_path, noise_off, noise_gain = args
    a = read_wav(path)
    if shift:
        a = np.roll(np.pad(a, (0, max(0, 16000 - len(a)))), shift)
        if shift > 0:
            a[:shift] = 0
        else:
            a[shift:] = 0
    if noise_path:
        nz = read_wav(noise_path)[noise_off:noise_off + 16000]
        b = np.zeros(16000, np.float32)
        b[:min(len(a), 16000)] = a[:16000]
        b[:len(nz)] += noise_gain * nz
        a = b
    return mfcc(a)


def build_features(data_dir, cache, quick, workers, seed=0):
    import numpy as np
    from multiprocessing import Pool
    from model import CLASSES, KEYWORDS
    if os.path.exists(cache):
        log("features cached:", cache)
        d = np.load(cache)
        return {k: (d[f"X_{k}"], d[f"y_{k}"]) for k in ("train", "val", "test")}
    rng = np.random.default_rng(seed)
    rd = lambda f: set(open(os.path.join(data_dir, f)).read().split())  # noqa: E731
    val, test = rd("validation_list.txt"), rd("testing_list.txt")
    noise_dir = os.path.join(data_dir, "_background_noise_")
    noises = [os.path.join(noise_dir, f) for f in sorted(os.listdir(noise_dir)) if f.endswith(".wav")]
    from train import read_wav
    nlen = {p: len(read_wav(p)) for p in noises}
    jobs = {"train": [], "val": [], "test": []}
    labels = {"train": [], "val": [], "test": []}
    for d in sorted(os.listdir(data_dir)):
        full = os.path.join(data_dir, d)
        if not os.path.isdir(full) or d.startswith("_"):
            continue
        lab = CLASSES.index(d) if d in KEYWORDS else 1
        for f in sorted(os.listdir(full)):
            rel = f"{d}/{f}"
            s = "val" if rel in val else "test" if rel in test else "train"
            if lab == 1 and rng.random() > 0.15:      # subsample unknown words (same as train.py)
                continue
            if quick and rng.random() > 0.2:
                continue
            p = os.path.join(full, f)
            jobs[s].append((p, 0, None, 0, 0.0))
            labels[s].append(lab)
            if s == "train":   # one augmented copy: time shift +-100 ms and background noise (80 %)
                nz = noises[rng.integers(len(noises))] if rng.random() < 0.8 else None
                off = int(rng.integers(0, nlen[nz] - 16000)) if nz else 0
                jobs[s].append((p, int(rng.integers(-1600, 1601)), nz, off, float(rng.uniform(0, 0.1))))
                labels[s].append(lab)
    for s in jobs:            # silence class: ~10 % background-noise snippets
        n = len(labels[s]) // (20 if s == "train" else 10)
        for _ in range(n):
            nz = noises[rng.integers(len(noises))]
            off = int(rng.integers(0, nlen[nz] - 16000))
            jobs[s].append((os.path.join(data_dir, "yes", os.listdir(os.path.join(data_dir, "yes"))[0]),
                            0, nz, off, -1.0))   # marker handled below
            labels[s].append(0)
    out = {}
    for s in jobs:
        # silence jobs: replace speech by zeros -> pure scaled noise
        fixed = []
        for (p, sh, nz, off, g) in jobs[s]:
            if g < 0:
                fixed.append((None, 0, nz, off, float(rng.uniform(0, 0.3))))
            else:
                fixed.append((p, sh, nz, off, g))
        log(f"MFCC {s}: {len(fixed)} clips with {workers} workers ...")
        with Pool(workers) as pool:
            X = pool.map(_feat_job_silence_safe, fixed, chunksize=256)
        out[s] = (np.stack(X)[:, None].astype(np.float32), np.array(labels[s], np.int64))
    np.savez_compressed(cache, **{f"X_{k}": v[0] for k, v in out.items()}, **{f"y_{k}": v[1] for k, v in out.items()})
    return out


def _feat_job_silence_safe(args):
    import numpy as np
    from train import mfcc, read_wav
    p, sh, nz, off, g = args
    if p is None:
        a = g * read_wav(nz)[off:off + 16000]
        return mfcc(a.astype(np.float32))
    return _feat_job(args)


# ------------------------------------------------------------------ 3. training
def train_model(c, data, epochs, out_dir, tag, seed=0):
    import numpy as np
    import torch
    import torch.nn.functional as F
    from model import DSCNN
    ck = os.path.join(out_dir, f"{tag}.pt")
    Xtr, ytr = data["train"]
    mu, sd = float(Xtr.mean()), float(Xtr.std())
    norm = lambda X: ((X - mu) / sd).astype(np.float32)  # noqa: E731
    torch.manual_seed(seed)
    m = DSCNN(c=c)
    if os.path.exists(ck):
        st = torch.load(ck, map_location="cpu")
        m.load_state_dict(st["model"])
        log(f"{tag}: loaded checkpoint (val {st['val']:.4f})")
        return m, mu, sd, st["val"], st.get("history", [])
    torch.set_num_threads(max(1, (os.cpu_count() or 2) - 1))
    opt = torch.optim.Adam(m.parameters(), 1e-3, weight_decay=1e-4)
    sched = torch.optim.lr_scheduler.OneCycleLR(opt, 3e-3, total_steps=epochs * ((len(ytr) + 99) // 100))
    X, y = torch.tensor(norm(Xtr)), torch.tensor(ytr)
    Xv, yv = torch.tensor(norm(data["val"][0])), data["val"][1]
    best, best_state, hist = -1, None, []
    for ep in range(epochs):
        m.train()
        p = torch.randperm(len(y))
        t0, tot = time.time(), 0.0
        for i in range(0, len(y), 100):
            idx = p[i:i + 100]
            loss = F.cross_entropy(m(X[idx]), y[idx], label_smoothing=0.05)
            opt.zero_grad()
            loss.backward()
            opt.step()
            sched.step()
            tot += loss.item() * len(idx)
        m.eval()
        with torch.no_grad():
            va = float(np.mean(np.concatenate([m(Xv[i:i + 2000]).argmax(1).numpy()
                                               for i in range(0, len(Xv), 2000)]) == yv))
        hist.append(dict(epoch=ep + 1, loss=tot / len(y), val=va))
        log(f"{tag} epoch {ep+1}/{epochs} loss {tot/len(y):.4f} val {va:.4f} ({time.time()-t0:.0f}s)")
        if va > best:
            best, best_state = va, {k: v.clone() for k, v in m.state_dict().items()}
    m.load_state_dict(best_state)
    torch.save(dict(model=best_state, val=best, mu=mu, sd=sd, history=hist, c=c), ck)
    return m, mu, sd, best, hist


# ------------------------------------------------------------------ 4/5. compile + evaluate
def compile_and_eval(m, mu, sd, data, out_dir, tag, n_cascade_eval, c_checks):
    import numpy as np
    import torch
    import common
    from model import N_FRAMES, N_MFCC
    from nrvc import golden
    from nrvc.frontend import load_onnx
    norm = lambda X: ((X - mu) / sd).astype(np.float32)  # noqa: E731
    Xte, yte = norm(data["test"][0]), data["test"][1]
    m.eval()
    with torch.no_grad():
        acc_f = float(np.mean(np.concatenate([m(torch.tensor(Xte[i:i + 2000])).argmax(1).numpy()
                                              for i in range(0, len(Xte), 2000)]) == yte))
    onnx_p = os.path.join(out_dir, f"{tag}.onnx")
    common.export_onnx(m, (1, N_FRAMES, N_MFCC), onnx_p)
    rng = np.random.default_rng(0)
    calib = norm(data["train"][0][rng.choice(len(data["train"][1]), min(500, len(data["train"][1])), replace=False)])
    G, _ = load_onnx(onnx_p)
    mac_names = [nd.name for nd in G.nodes if nd.op in ("fc", "conv")]
    res = dict(tag=tag, float_test=acc_f, n_test=int(len(yte)))
    variants = {"int8": {}, "w4": dict(int4_layers=mac_names[1:]),
                "bp": dict(bitplane=mac_names[1:], cascade=dict(threshold=8))}
    Qs = {}
    for vn, kw in variants.items():
        name = f"{tag}_{vn}"
        r = common.compile_model(onnx_p, calib, os.path.join(out_dir, name), name=name, verbose=False, **kw)
        Qs[vn] = r["Q"]
        res[f"{vn}_report"] = dict(params=r["report"]["params"], macs=r["report"]["macs"],
                                   arena=r["plan"]["arena"])
    # bit-exact integer accuracy on the FULL test set (golden == what the generated C computes)
    for vn in ("int8", "w4"):
        Q = Qs[vn]
        t0 = time.time()
        pred = [int(np.argmax(golden.run(Q, golden.quantize_input(Q, x))["outputs"][Q.outputs[0]]))
                for x in Xte]
        res[f"{vn}_test"] = float(np.mean(np.array(pred) == yte))
        log(f"{tag} {vn}: test {res[f'{vn}_test']*100:.2f}%  ({time.time()-t0:.0f}s)")
    # cascade: 2 golden runs per sample (always-exit -> cheap result + margin, always-escalate -> full)
    Q = Qs["bp"]
    idx = np.arange(len(yte)) if n_cascade_eval <= 0 else \
        np.random.default_rng(1).choice(len(yte), min(n_cascade_eval, len(yte)), replace=False)
    cheap_ok, full_ok, margins = [], [], []
    macs_cheap = macs_esc = None
    for i in idx:
        xq = golden.quantize_input(Q, Xte[i])
        a = golden.run_cascade(Q, xq, threshold=-(1 << 30))
        b = golden.run_cascade(Q, xq, threshold=(1 << 30))
        cheap_ok.append(int(np.argmax(a["output"])) == yte[i])
        full_ok.append(int(np.argmax(b["output"])) == yte[i])
        margins.append(int(a["margin"]))
        macs_cheap, macs_esc = a["macs"]["cheap"], b["macs"]["esc"]
    cheap_ok, full_ok, margins = map(np.array, (cheap_ok, full_ok, margins))
    w8c = macs_cheap["w8"] + macs_cheap["bp2"]
    w4c = macs_cheap["w4"]
    w4e = macs_esc["w4"] + 2 * macs_esc["bp2"]
    w8e = macs_esc["w8"]
    rep = res["int8_report"]["macs"]
    sweep = []
    for thr in (0, 2, 4, 6, 8, 12, 16, 24, 32, 48, 64, 1 << 30):
        esc = margins < thr
        acc = float(np.mean(np.where(esc, full_ok, cheap_ok)))
        p = float(esc.mean())
        row = dict(threshold=thr if thr < (1 << 20) else "always", escalation_rate=p, accuracy=acc)
        for k, e in E_PJ.items():  # energy per inference, MAC energy only (estimate)
            cheap_uJ = (w8c * e["w8"] + w4c * e["w4"]) * 1e-6
            esc_uJ = (w8e * e["w8"] + w4e * e["w4"]) * 1e-6
            row[f"uJ_{k}"] = cheap_uJ + p * esc_uJ
            row[f"uJ_int8_{k}"] = rep * e["w8"] * 1e-6
            row[f"uJ_w4_{k}"] = (w8c * e["w8"] + w4c * e["w4"]) * 1e-6
        sweep.append(row)
    res["cascade"] = dict(n=int(len(idx)), cheap_only_acc=float(cheap_ok.mean()), full_acc=float(full_ok.mean()),
                          macs=dict(cheap=macs_cheap, esc=macs_esc), sweep=sweep,
                          margin_hist=np.histogram(margins, bins=[-1, 0, 2, 4, 8, 16, 32, 64, 128, 1 << 20])[0].tolist())
    log(f"{tag} cascade: cheap-only {cheap_ok.mean()*100:.2f}%  full {full_ok.mean()*100:.2f}%  (n={len(idx)})")
    # test vectors for the SoC/firmware (first 64 test clips)
    # (class-balanced: the official test list is sorted by word, so its first clips are all "unknown")
    tv = np.concatenate([np.random.default_rng(2026).permutation(np.flatnonzero(yte == c))[:6]
                         for c in range(int(yte.max()) + 1)])[:64]
    np.savez_compressed(os.path.join(out_dir, f"{tag}_testvec64.npz"), X=Xte[tv], y=yte[tv], idx=tv, mu=mu, sd=sd)
    if c_checks:
        if shutil.which("riscv-none-elf-gcc") and not shutil.which(common.RV_CC):   # xPack toolchain (Windows)
            common.RV_CC = "riscv-none-elf-gcc"
            common.RV_FLAGS = [f for f in common.RV_FLAGS if "picolibc" not in f] + ["--specs=nano.specs"]
        try:
            xs = [golden.quantize_input(Qs["int8"], x) for x in Xte[:30]]
            res["c_bitexact_int8"] = common.c_bitexact(os.path.join(out_dir, f"{tag}_int8"), f"{tag}_int8",
                                                       Qs["int8"], xs)
        except Exception as e:
            res["c_bitexact_int8"] = f"skipped: {e}"
        try:
            for vn in ("int8", "w4"):
                res[f"rv32_{vn}"] = common.rv32_build(os.path.join(out_dir, f"{tag}_{vn}"), f"{tag}_{vn}")
        except Exception as e:
            res["rv32"] = f"skipped: {e}"
    for d in os.listdir(out_dir):                       # drop host build products
        p = os.path.join(out_dir, d)
        if os.path.isdir(p):
            for f in os.listdir(p):
                if f.startswith("run") or f.endswith((".exe", ".o")):
                    os.remove(os.path.join(p, f))
    return res


# ------------------------------------------------------------------ 6. report + zip
def write_report(run_dir, env, results, args, data):
    L = [f"# Speech Commands KWS - real results ({time.strftime('%Y-%m-%d')})", "",
         f"Run on the student's PC: `{env['platform']}`, Python {env['python']}, torch {env['torch']}, "
         f"{env['cpus']} CPUs. Mode: {'QUICK (20 % subset, smoke test - not reportable)' if args.quick else 'FULL'}; "
         f"epochs {args.epochs}.", "",
         f"Split sizes: train {len(data['train'][1])} (incl. 1 augmented copy per clip), "
         f"val {len(data['val'][1])}, test {len(data['test'][1])} (official testing_list.txt, 12 classes).", "",
         "| model | params | MACs | float test | INT8 test (bit-exact golden) | W4A8 test | cascade cheap-only | cascade full |",
         "|---|---|---|---|---|---|---|---|"]
    for r in results:
        c = r["cascade"]
        L.append(f"| {r['tag']} | {r['int8_report']['params']} | {r['int8_report']['macs']} | "
                 f"{r['float_test']*100:.2f}% | {r['int8_test']*100:.2f}% | {r['w4_test']*100:.2f}% | "
                 f"{c['cheap_only_acc']*100:.2f}% | {c['full_acc']*100:.2f}% |")
    L += ["", "Cascade sweep (bit-plane partial-sum reuse, CONTRACTS.md 5). Energy = MAC energy only, from "
          "SKY130 post-layout per-MAC estimates in asic/README.md - **estimates, not measurements**.", ""]
    for r in results:
        L += [f"### {r['tag']} (n={r['cascade']['n']} test clips)", "",
              "| threshold | escalation rate | accuracy | uJ/inf v2.1 cascade | uJ static INT8 | uJ static W4 |",
              "|---|---|---|---|---|---|"]
        for s in r["cascade"]["sweep"]:
            L.append(f"| {s['threshold']} | {s['escalation_rate']:.3f} | {s['accuracy']*100:.2f}% | "
                     f"{s['uJ_v2.1_postGRT']:.2f} | {s['uJ_int8_v2.1_postGRT']:.2f} | {s['uJ_w4_v2.1_postGRT']:.2f} |")
        L.append("")
    L += ["Literature reference for DS-CNN-S: ~94-95 % float, ~91-92 % int8 (MLPerf Tiny). "
          "Compare, don't copy.", ""]
    open(os.path.join(run_dir, "RESULTS_real.md"), "w").write("\n".join(L))
    json.dump(dict(env=env, args=vars(args), results=results), open(os.path.join(run_dir, "results.json"), "w"),
              indent=1, default=str)


def make_zip(run_dir):
    zp = os.path.join(ROOT, "kws_results_for_claude.zip")
    with zipfile.ZipFile(zp, "w", zipfile.ZIP_DEFLATED) as z:
        for base, _, files in os.walk(run_dir):
            for f in files:
                p = os.path.join(base, f)
                z.write(p, os.path.relpath(p, ROOT))
    return zp


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--data-dir", default=os.path.join(os.path.expanduser("~"), "speech_commands_v0.02"),
                    help="where the dataset + feature cache go (outside the repo)")
    ap.add_argument("--epochs", type=int, default=None, help="default 30 (full) / 3 (quick)")
    ap.add_argument("--quick", action="store_true", help="20 %% subset, 3 epochs: checks the whole pipeline")
    ap.add_argument("--workers", type=int, default=max(1, (os.cpu_count() or 2) - 1))
    ap.add_argument("--cascade-n", type=int, default=3000, help="test clips for the cascade sweep (0 = all)")
    ap.add_argument("--models", default="64,32", help="DS-CNN channel widths to train")
    ap.add_argument("--no-c", action="store_true", help="skip C bit-exact / rv32 size checks")
    args = ap.parse_args()
    if args.epochs is None:
        args.epochs = 3 if args.quick else 30
    env = check_env()
    log("environment:", env)
    download(args.data_dir)
    cache = os.path.join(args.data_dir, "features_quick.npz" if args.quick else "features_full.npz")
    data = build_features(args.data_dir, cache, args.quick, args.workers)
    for k, (X, y) in data.items():
        log(f"{k}: {X.shape} classes {sorted(set(y.tolist()))}")
    run_dir = os.path.join(HERE, "runs", ("quick_" if args.quick else "full_") + time.strftime("%Y%m%d"))
    os.makedirs(run_dir, exist_ok=True)
    results = []
    for c in [int(v) for v in args.models.split(",")]:
        tag = f"dscnn{c}"
        m, mu, sd, val, hist = train_model(c, data, args.epochs, run_dir, tag)
        r = compile_and_eval(m, mu, sd, data, run_dir, tag, args.cascade_n if not args.quick else 500,
                             not args.no_c)
        r.update(val_best=val, history=hist, mu=mu, sd=sd)
        results.append(r)
        json.dump(r, open(os.path.join(run_dir, f"{tag}_results.json"), "w"), indent=1, default=str)
    write_report(run_dir, env, results, args, data)
    zp = make_zip(run_dir)
    print("\n" + open(os.path.join(run_dir, "RESULTS_real.md")).read())
    log(f"DONE. Send this file back to Claude:  {zp}  ({os.path.getsize(zp)/1e6:.1f} MB)")


if __name__ == "__main__":
    main()
