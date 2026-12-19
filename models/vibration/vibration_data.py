#!/usr/bin/env python3
"""
Vibration data for the NeuralRV bearing-fault 1D-CNN.

REAL DATA: `load_cwru()` reads the Case Western Reserve University bearing data
(12 kHz drive-end, 0.007" faults) if the .mat files are present in
models/vibration/cwru/ (see download_cwru.sh).  The CWRU site was NOT reachable
from the build machine, so every number reported in models/vibration/RESULTS.md
comes from the SYNTHETIC generator below.  Re-run train.py --data cwru on a
machine with internet access to get real-data numbers.

SYNTHETIC DATA (`synth_dataset`): physically-motivated generator, not real data.
  * fs = 12 kHz, window = 1024 samples (85 ms), like CWRU drive-end 12k.
  * Bearing geometry: SKF 6205-2RS (the CWRU drive-end bearing):
        BPFO = 3.5848 fr, BPFI = 5.4152 fr, BSF = 2.3567 fr, FTF = 0.3983 fr
  * Shaft speed fr varies per sample: 1600..1800 RPM (CWRU spans 1730..1797).
  * Every class: shaft harmonics 1x/2x/3x (imbalance/misalignment) + white noise
    + random low-frequency drift.
  * Faults: impulse train at the defect frequency with +-1.5 % slip jitter; each
    impact rings a structural resonance (2.2..4.2 kHz, damping 400..900 1/s).
      inner race (IR): BPFI impulses, amplitude-modulated at fr (load zone)
      outer race (OR): BPFO impulses, stationary amplitude
      ball (B):        2*BSF impulses, modulated at FTF (cage), weaker
  * Severity (impulse amplitude) and SNR are random, so low-severity faults in
    heavy noise are genuinely hard (this is what makes early-exit interesting).
Classes: 0 normal, 1 inner-race, 2 ball, 3 outer-race (CWRU 4-class convention).
"""
import os
import numpy as np

FS = 12000
WIN = 1024
CLASSES = ["normal", "inner_race", "ball", "outer_race"]
BPFO, BPFI, BSF, FTF = 3.5848, 5.4152, 2.3567, 0.3983


def _impulses(rng, f_def, n, fs, jitter=0.015):
    """Impact times (s) of a defect firing at f_def Hz with slip jitter."""
    T = n / fs
    period = 1.0 / f_def
    t = rng.uniform(0, period)
    times = []
    while t < T + 0.05:
        times.append(t)
        t += period * (1 + rng.normal(0, jitter))
    return np.array(times)


def synth_sample(rng, cls, n=WIN, fs=FS):
    t = np.arange(n) / fs
    rpm = rng.uniform(1600, 1800)
    fr = rpm / 60.0
    x = np.zeros(n)
    # shaft harmonics (present in all classes)
    for h, a in ((1, rng.uniform(0.05, 0.25)), (2, rng.uniform(0.02, 0.12)), (3, rng.uniform(0.0, 0.05))):
        x += a * np.sin(2 * np.pi * h * fr * t + rng.uniform(0, 2 * np.pi))
    x += rng.uniform(-0.05, 0.05) * np.sin(2 * np.pi * rng.uniform(1, 5) * t)  # drift
    if cls != 0:
        f_def = {1: BPFI, 2: 2 * BSF, 3: BPFO}[cls] * fr
        sev = rng.uniform(0.25, 1.2) * (0.6 if cls == 2 else 1.0)
        # transfer path differs per defect location -> overlapping resonance bands
        f_res = rng.uniform(*{1: (2600, 3700), 2: (2200, 3200), 3: (3000, 4200)}[cls])
        zeta = rng.uniform(*{1: (600, 1000), 2: (500, 900), 3: (350, 700)}[cls])
        # impacts may start before the window
        for ti in _impulses(rng, f_def, n, fs) - 0.02:
            if cls == 1:
                amp = sev * (0.55 + 0.45 * np.cos(2 * np.pi * fr * ti))
            elif cls == 2:
                amp = sev * (0.6 + 0.4 * np.cos(2 * np.pi * FTF * fr * ti))
            else:
                amp = sev
            dt = t - ti
            m = dt >= 0
            x[m] += amp * np.exp(-zeta * dt[m]) * np.sin(2 * np.pi * f_res * dt[m])
    noise = rng.uniform(0.05, 0.45)
    x += rng.normal(0, noise, n)
    return x.astype(np.float32)


def synth_dataset(n_per_class, seed=0):
    rng = np.random.default_rng(seed)
    X, y = [], []
    for c in range(len(CLASSES)):
        for _ in range(n_per_class):
            X.append(synth_sample(rng, c))
            y.append(c)
    X = np.stack(X)[:, None, :]  # (N, 1, WIN)
    y = np.array(y, dtype=np.int64)
    p = rng.permutation(len(y))
    return X[p], y[p]


# ---------------------------------------------------------------------------
# CWRU loader (untested here: site blocked from the build machine)
# ---------------------------------------------------------------------------
CWRU_FILES = {  # 12k drive-end, 0.007", loads 0..3 HP
    0: [97, 98, 99, 100],
    1: [105, 106, 107, 108],
    2: [118, 119, 120, 121],
    3: [130, 131, 132, 133],
}


def load_cwru(folder=None, win=WIN, hop=256, seed=0):
    from scipy.io import loadmat
    folder = folder or os.path.join(os.path.dirname(os.path.abspath(__file__)), "cwru")
    X, y = [], []
    for c, ids in CWRU_FILES.items():
        for i in ids:
            m = loadmat(os.path.join(folder, f"{i}.mat"))
            key = [k for k in m if k.endswith("DE_time")][0]
            s = m[key].ravel().astype(np.float32)
            for o in range(0, len(s) - win, hop):
                X.append(s[o:o + win])
                y.append(c)
    X = np.stack(X)[:, None, :]
    y = np.array(y)
    p = np.random.default_rng(seed).permutation(len(y))
    return X[p], y[p]
