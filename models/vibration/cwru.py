#!/usr/bin/env python3
"""
REAL vibration data: Case Western Reserve University (CWRU) bearing data, 12 kHz drive end.

Fetch with download_cwru.sh (GitHub mirror, sha256-verified against cwru_meta/SHA256SUMS),
then export CWRU_DIR=<...>/CWRU-1/Data.

Task (the common "CWRU 10-class" benchmark): normal + {ball, inner race, outer race @6:00} x
{0.007, 0.014, 0.021 in} faults, motor loads 0..3 hp (40 recordings, 1730..1797 rpm).

Leakage-free split: every recording is cut to its first 120 000 samples (10 s) and split IN TIME:
  [0, 60 %) train (windows hop 128), [60, 70 %) validation (hop 512), [70, 100 %) test (hop 512).
No window of the test set overlaps any training sample (random-window splits, common in the
literature, leak overlapping samples and inflate accuracy).

Front end (identical on the MCU): window of 1024 samples (85 ms); remove the mean, divide by the
RMS (AGC), q = clamp(round(16 * x), -128, 127)  ==  input scale 1/16, zero point 0.
Noise robustness protocol (as in WDCNN, Zhang et al., Sensors 2017): additive white Gaussian
noise at a per-window SNR; the "noisy" test set draws SNR uniformly from [-4, 8] dB (fixed seed).

Sanity check performed: the 'Normal_*.mat' files of the mirror show shaft harmonics exactly at
k*rpm/60 when read at 12 kHz, i.e. they are consistent with the 12 kHz fault data.
"""
import os
import numpy as np

FS = 12000
WIN = 1024
N_USE = 120000
CLASSES = ["normal", "B007", "B014", "B021", "IR007", "IR014", "IR021", "OR007", "OR014", "OR021"]
FILES = {0: ["Normal/Normal_%d.mat"],
         1: ["12k_DE/B007_%d.mat"], 2: ["12k_DE/B014_%d.mat"], 3: ["12k_DE/B021_%d.mat"],
         4: ["12k_DE/IR007_%d.mat"], 5: ["12k_DE/IR014_%d.mat"], 6: ["12k_DE/IR021_%d.mat"],
         7: ["12k_DE/OR007@6_%d.mat"], 8: ["12k_DE/OR014@6_%d.mat"], 9: ["12k_DE/OR021@6_%d.mat"]}
CLASSES4 = ["normal", "ball", "inner_race", "outer_race"]
TO4 = np.array([0, 1, 1, 1, 2, 2, 2, 3, 3, 3])
INPUT_SCALE, INPUT_ZP = 1.0 / 16.0, 0
SPLITS = dict(train=(0.0, 0.6, 128), val=(0.6, 0.7, 512), test=(0.7, 1.0, 512))

DEFAULT_DIRS = [os.environ.get("CWRU_DIR", ""),
                "/tmp/claude-0/s/200031737368/scratchpad/B/data/cwru_src/CWRU-1/Data",
                os.path.join(os.path.dirname(os.path.abspath(__file__)), "cwru_data", "CWRU-1", "Data")]


def find_dir():
    for d in DEFAULT_DIRS:
        if d and os.path.isfile(os.path.join(d, "Normal", "Normal_0.mat")):
            return d
    return None


def available():
    return find_dir() is not None


def _load_signal(path):
    from scipy.io import loadmat
    m = loadmat(path)
    key = [k for k in m if k.endswith("DE_time")][0]
    return m[key].ravel().astype(np.float32)[:N_USE]


_CACHE = {}


def load_split(split, folder=None):
    """-> X (N, 1, 1024) float32 RAW (not normalised), y (N,) 10-class, load (N,)"""
    if split in _CACHE:
        return _CACHE[split]
    folder = folder or find_dir()
    if folder is None:
        raise FileNotFoundError("CWRU data not found: run models/vibration/download_cwru.sh and set CWRU_DIR")
    a, b, hop = SPLITS[split]
    X, y, ld = [], [], []
    for c, pats in FILES.items():
        for pat in pats:
            for load in range(4):
                s = _load_signal(os.path.join(folder, pat % load))
                lo, hi = int(a * len(s)), int(b * len(s))
                seg = s[lo:hi]
                for o in range(0, len(seg) - WIN + 1, hop):
                    X.append(seg[o:o + WIN])
                    y.append(c)
                    ld.append(load)
    r = (np.stack(X)[:, None, :], np.array(y), np.array(ld))
    _CACHE[split] = r
    return r


def add_noise(X, snr_db, rng):
    """AWGN at per-window SNR (dB); snr_db scalar or (N,) array; None/inf -> clean."""
    if snr_db is None:
        return X
    snr = np.broadcast_to(np.asarray(snr_db, dtype=np.float64), (len(X),))
    p = (X.astype(np.float64) ** 2).mean(axis=(1, 2))
    sd = np.sqrt(p / 10 ** (snr / 10))
    sd = np.where(np.isfinite(snr), sd, 0.0)
    return (X + rng.standard_normal(X.shape) * sd[:, None, None]).astype(np.float32)


def normalize(X):
    """Front end: per-window mean removal and RMS normalisation, clipped to the int8 input range."""
    X = X - X.mean(axis=2, keepdims=True)
    X = X / (np.sqrt((X ** 2).mean(axis=2, keepdims=True)) + 1e-8)
    return np.clip(X, -128 * INPUT_SCALE, 127 * INPUT_SCALE).astype(np.float32)


def test_sets(seed=123):
    """dict name -> (Xn normalised, y).  'clean', 'noisy' (SNR ~ U[-4, 8] dB) and 'hard'
    (SNR ~ U[-10, -2] dB, partly below the training augmentation range of [-6, 10] dB)."""
    X, y, _ = load_split("test")
    rng = np.random.default_rng(seed)
    snr = rng.uniform(-4, 8, len(y))
    snr_h = rng.uniform(-10, -2, len(y))
    return dict(clean=(normalize(X), y), noisy=(normalize(add_noise(X, snr, rng)), y), noisy_snr=snr,
                hard=(normalize(add_noise(X, snr_h, rng)), y), hard_snr=snr_h)


def val_sets(seed=77):
    X, y, _ = load_split("val")
    rng = np.random.default_rng(seed)
    snr = rng.uniform(-4, 8, len(y))
    Xa = np.concatenate([normalize(X), normalize(add_noise(X, snr, rng))])
    return Xa, np.concatenate([y, y])


def train_batches(rng, batch=128, p_noise=0.6, snr_range=(-6, 10)):
    """Endless generator of (Xn, y) training batches with on-the-fly noise augmentation."""
    X, y, _ = load_split("train")
    n = len(y)
    while True:
        perm = rng.permutation(n)
        for i in range(0, n - batch + 1, batch):
            idx = perm[i:i + batch]
            xb = X[idx]
            snr = np.where(rng.random(batch) < p_noise, rng.uniform(*snr_range, batch), np.inf)
            yield normalize(add_noise(xb, snr, rng)), y[idx]
        yield None, None   # epoch marker


if __name__ == "__main__":
    for s in ("train", "val", "test"):
        X, y, l = load_split(s)
        print(s, X.shape, np.bincount(y))
