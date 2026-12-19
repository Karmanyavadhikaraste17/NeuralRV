#!/usr/bin/env python3
"""
Train + quantize + compile the DS-CNN KWS model on Google Speech Commands v0.02.

  python models/kws_dscnn/train.py --data-dir ~/speech_commands      # downloads ~2.3 GB if missing
  python models/kws_dscnn/train.py --dry-run                           # random audio, tests the pipeline

Not run on the build machine (dataset not downloaded); only --dry-run was exercised.
Front-end (must be re-implemented identically on the MCU for deployment):
  16 kHz, 1 s clip, frame 640 (40 ms) hop 320 (20 ms), no centre padding -> 49 frames,
  |rfft|^2 of Hann-windowed frame, 40 mel bands 20..4000 Hz, log(x+1e-6), DCT-II ortho -> first 10.
Standard split: validation_list.txt / testing_list.txt; 12 classes (10 words, _silence_, _unknown_).
Expected (literature, DS-CNN-S float): ~94-95 % test accuracy; MLPerf Tiny int8 reference ~91-92 %.
"""
import argparse
import os
import sys
import tarfile
import urllib.request
import wave
import numpy as np
import torch
import torch.nn.functional as F

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
from model import DSCNN, CLASSES, KEYWORDS, N_FRAMES, N_MFCC  # noqa: E402

URL = "http://download.tensorflow.org/data/speech_commands_v0.02.tar.gz"
SR, FRAME, HOP, N_MELS = 16000, 640, 320, 40


def mel_fb(n_fft=FRAME, n_mels=N_MELS, sr=SR, fmin=20.0, fmax=4000.0):
    def hz2mel(f):
        return 2595 * np.log10(1 + f / 700)

    def mel2hz(m):
        return 700 * (10 ** (m / 2595) - 1)
    mels = np.linspace(hz2mel(fmin), hz2mel(fmax), n_mels + 2)
    hz = mel2hz(mels)
    bins = np.fft.rfftfreq(n_fft, 1 / sr)
    fb = np.zeros((n_mels, len(bins)))
    for i in range(n_mels):
        lo, c, hi = hz[i], hz[i + 1], hz[i + 2]
        fb[i] = np.clip(np.minimum((bins - lo) / (c - lo), (hi - bins) / (hi - c)), 0, None)
    return fb.astype(np.float32)


_FB = mel_fb()
_WIN = np.hanning(FRAME).astype(np.float32)
_DCT = np.array([[np.cos(np.pi * k * (2 * n + 1) / (2 * N_MELS)) for n in range(N_MELS)]
                 for k in range(N_MFCC)], np.float32) * np.sqrt(2.0 / N_MELS)
_DCT[0] /= np.sqrt(2.0)


def mfcc(audio):
    a = np.zeros(SR, np.float32)
    a[:min(SR, len(audio))] = audio[:SR]
    frames = np.stack([a[i * HOP:i * HOP + FRAME] for i in range(N_FRAMES)]) * _WIN
    pw = np.abs(np.fft.rfft(frames, axis=1)) ** 2
    return (np.log(pw @ _FB.T + 1e-6) @ _DCT.T).astype(np.float32)  # (49, 10)


def read_wav(p):
    with wave.open(p) as w:
        return np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768


def load_split(root, max_unknown_ratio=1.0, seed=0):
    if not os.path.isdir(os.path.join(root, "yes")):
        os.makedirs(root, exist_ok=True)
        tgz = os.path.join(root, "sc.tar.gz")
        print(f"downloading {URL} (~2.3 GB) ...")
        urllib.request.urlretrieve(URL, tgz)
        with tarfile.open(tgz) as t:
            t.extractall(root)
    val = set(open(os.path.join(root, "validation_list.txt")).read().split())
    test = set(open(os.path.join(root, "testing_list.txt")).read().split())
    rng = np.random.default_rng(seed)
    sets = {"train": ([], []), "val": ([], []), "test": ([], [])}
    noise = [read_wav(os.path.join(root, "_background_noise_", f))
             for f in os.listdir(os.path.join(root, "_background_noise_")) if f.endswith(".wav")]
    for d in sorted(os.listdir(root)):
        full = os.path.join(root, d)
        if not os.path.isdir(full) or d.startswith("_"):
            continue
        lab = CLASSES.index(d) if d in KEYWORDS else 1
        for f in os.listdir(full):
            rel = f"{d}/{f}"
            s = "val" if rel in val else "test" if rel in test else "train"
            if lab == 1 and rng.random() > 0.15 * max_unknown_ratio:
                continue  # subsample unknown words (standard practice)
            sets[s][0].append(mfcc(read_wav(os.path.join(full, f))))
            sets[s][1].append(lab)
    for s in sets:  # silence: background noise snippets, ~10 % of split
        n = len(sets[s][1]) // 10
        for _ in range(n):
            nz = noise[rng.integers(len(noise))]
            o = rng.integers(0, len(nz) - SR)
            sets[s][0].append(mfcc(nz[o:o + SR] * rng.uniform(0, 0.3)))
            sets[s][1].append(0)
    return {s: (np.stack(x)[:, None], np.array(y)) for s, (x, y) in sets.items()}


def dry_run_data(n=600, seed=0):
    rng = np.random.default_rng(seed)
    out = {}
    for s, k in (("train", n), ("val", n // 5), ("test", n // 5)):
        y = rng.integers(0, len(CLASSES), k)
        X = np.stack([mfcc(rng.standard_normal(SR).astype(np.float32) * (0.05 + 0.02 * c)) for c in y])[:, None]
        out[s] = (X, y)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data-dir", default=os.path.expanduser("~/speech_commands"))
    ap.add_argument("--epochs", type=int, default=40)
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    data = dry_run_data() if a.dry_run else load_split(a.data_dir)
    if a.dry_run:
        a.epochs = 2
    Xtr, ytr = data["train"]
    mu, sd = Xtr.mean(), Xtr.std()
    norm = lambda X: ((X - mu) / sd).astype(np.float32)  # noqa: E731  (fold into MCU front-end)
    torch.manual_seed(0)
    m = DSCNN()
    opt = torch.optim.Adam(m.parameters(), 1e-3)
    sched = torch.optim.lr_scheduler.CosineAnnealingLR(opt, a.epochs)
    X, y = torch.tensor(norm(Xtr)), torch.tensor(ytr)
    for ep in range(a.epochs):
        m.train()
        p = torch.randperm(len(y))
        for i in range(0, len(y), 100):
            idx = p[i:i + 100]
            loss = F.cross_entropy(m(X[idx]), y[idx])
            opt.zero_grad()
            loss.backward()
            opt.step()
        sched.step()
        m.eval()
        with torch.no_grad():
            va = (m(torch.tensor(norm(data["val"][0]))).argmax(1).numpy() == data["val"][1]).mean()
        print(f"epoch {ep + 1} loss {loss.item():.3f} val {va:.4f}")
    Xte, yte = data["test"]
    with torch.no_grad():
        acc_f = (m(torch.tensor(norm(Xte))).argmax(1).numpy() == yte).mean()
    import common
    from nrvc import golden
    out = os.path.join(HERE, "build_trained")
    os.makedirs(out, exist_ok=True)
    p = os.path.join(out, "kws.onnx")
    common.export_onnx(m, (1, N_FRAMES, N_MFCC), p)
    r = common.compile_model(p, norm(Xtr[:500]), out, name="kws")
    Q = r["Q"]
    acc_q = np.mean([int(np.argmax(golden.run(Q, golden.quantize_input(Q, x))["outputs"][Q.outputs[0]])) == t
                     for x, t in zip(norm(Xte), yte)])
    print(f"[kws] test float {acc_f*100:.2f}%  int8 {acc_q*100:.2f}%  (feature norm mu={mu:.4f} sd={sd:.4f})")


if __name__ == "__main__":
    main()
