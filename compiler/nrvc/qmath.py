"""Bit-exact integer requantization math (CONTRACTS.md section 1) + helpers.

Everything here operates on numpy int64 arrays but reproduces 32-bit C semantics
exactly (SRDHM / RDBPOT / MBQM as in gemmlowp / TFLite).
"""
import math
import numpy as np

INT32_MIN = -(1 << 31)
INT32_MAX = (1 << 31) - 1


def _wrap32(x):
    x = np.asarray(x, dtype=np.int64)
    return ((x + (1 << 31)) & 0xFFFFFFFF) - (1 << 31)


def srdhm(a, b):
    """SaturatingRoundingDoublingHighMul, vectorised, exact C semantics."""
    a = np.asarray(a, dtype=np.int64)
    b = np.asarray(b, dtype=np.int64)
    a, b = np.broadcast_arrays(a, b)
    overflow = (a == INT32_MIN) & (b == INT32_MIN)
    # (int64)a*b fits in int64 because |a|,|b| <= 2^31
    ab = a * b
    nudge = np.where(ab >= 0, 1 << 30, 1 - (1 << 30)).astype(np.int64)
    num = ab + nudge
    d = np.int64(1 << 31)
    # C division truncates toward zero
    q = np.where(num >= 0, num // d, -((-num) // d))
    q = np.where(overflow, INT32_MAX, q)
    return q.astype(np.int64)


def rdbpot(x, e):
    """RoundingDivideByPOT, exact C semantics (arithmetic shift)."""
    x = np.asarray(x, dtype=np.int64)
    e = np.asarray(e, dtype=np.int64)
    x, e = np.broadcast_arrays(x, e)
    mask = (np.int64(1) << e) - 1
    rem = x & mask
    thr = (mask >> 1) + np.where(x < 0, 1, 0)
    return (x >> e) + np.where(rem > thr, 1, 0)


def mbqm(x, M0, shift):
    """MultiplyByQuantizedMultiplier: RDBPOT(SRDHM(x << ls, M0), rs)."""
    x = np.asarray(x, dtype=np.int64)
    M0 = np.asarray(M0, dtype=np.int64)
    shift = np.asarray(shift, dtype=np.int64)
    ls = np.maximum(shift, 0)
    rs = np.maximum(-shift, 0)
    xs = _wrap32(x << ls)
    return rdbpot(srdhm(xs, M0), rs)


def quantize_multiplier(m):
    """Real multiplier -> (M0 in [2^30,2^31), shift in [-31,30]) like TFLite.

    real ~= M0 * 2^(shift-31).
    """
    m = float(m)
    if m <= 0.0:
        return (1 << 30), -31  # effectively zero output
    q, e = math.frexp(m)  # m = q * 2^e, q in [0.5,1)
    q_fixed = int(round(q * (1 << 31)))
    if q_fixed == (1 << 31):
        q_fixed //= 2
        e += 1
    if e < -31:
        # too small: clamp (result is ~0); keep M0 valid
        return (1 << 30), -31
    if e > 30:
        raise ValueError(f"multiplier {m} too large")
    assert (1 << 30) <= q_fixed < (1 << 31)
    return q_fixed, e


def quantize_multiplier_arr(ms):
    out = [quantize_multiplier(m) for m in np.ravel(ms)]
    M0 = np.array([o[0] for o in out], dtype=np.int64)
    sh = np.array([o[1] for o in out], dtype=np.int64)
    return M0, sh


def requant(acc, M0, shift, out_zp, act_min, act_max):
    """acc int32 (int64 array) -> int8 per contract."""
    y = mbqm(acc, M0, shift) + out_zp
    return np.clip(y, act_min, act_max).astype(np.int64)


def choose_qparams(rmin, rmax, qmin=-128, qmax=127):
    """Asymmetric int8 activation parameters (TFLite style; 0 exactly representable)."""
    rmin = min(0.0, float(rmin))
    rmax = max(0.0, float(rmax))
    if rmax - rmin < 1e-12:
        return 1.0 / 255.0, 0 if qmin == -128 else qmin
    scale = (rmax - rmin) / (qmax - qmin)
    zp = int(round(qmin - rmin / scale))
    zp = max(qmin, min(qmax, zp))
    return scale, zp


def quantize_tensor(x, scale, zp):
    q = np.round(np.asarray(x, dtype=np.float64) / scale) + zp
    return np.clip(q, -128, 127).astype(np.int64)


def dequantize(q, scale, zp):
    return (np.asarray(q, dtype=np.float64) - zp) * scale


def quantize_weights_per_channel(W, bits=8, qmax=None):
    """W: [O, ...] float. Symmetric per output channel. Returns (Wq int64, scales[O]).
    qmax defaults to 127 (8 bit) / 7 (4 bit); bit-plane layers use 119 (CONTRACTS.md 5)."""
    W = np.asarray(W, dtype=np.float64)
    O = W.shape[0]
    flat = W.reshape(O, -1)
    if qmax is None:
        qmax = 127 if bits == 8 else 7
    amax = np.abs(flat).max(axis=1)
    scales = np.where(amax > 0, amax / qmax, 1.0 / qmax)
    q = np.clip(np.round(flat / scales[:, None]), -qmax, qmax).astype(np.int64)
    return q.reshape(W.shape), scales


def pack_int4(Wq):
    """Pack [O][K] int4 values per CONTRACTS.md 2: byte(p,k) = (w[2p+1][k]&F)<<4 | (w[2p][k]&F)."""
    Wq = np.asarray(Wq, dtype=np.int64)
    O, K = Wq.shape
    if O % 2:
        Wq = np.vstack([Wq, np.zeros((1, K), dtype=np.int64)])
    lo = Wq[0::2] & 0xF
    hi = Wq[1::2] & 0xF
    packed = (hi << 4) | lo
    return packed.astype(np.uint8)  # shape [ceil(O/2)][K]


def unpack_int4(packed, O):
    packed = np.asarray(packed, dtype=np.int64)
    lo = packed & 0xF
    hi = (packed >> 4) & 0xF
    lo = np.where(lo >= 8, lo - 16, lo)
    hi = np.where(hi >= 8, hi - 16, hi)
    P, K = packed.shape
    W = np.zeros((2 * P, K), dtype=np.int64)
    W[0::2] = lo
    W[1::2] = hi
    return W[:O]


def round_div_away(num, den):
    """Integer rounding division, half away from zero, C semantics (used by avg pool)."""
    num = np.asarray(num, dtype=np.int64)
    den = np.asarray(den, dtype=np.int64)
    half = den // 2
    adj = np.where(num >= 0, num + half, num - half)
    return np.where(adj >= 0, adj // den, -((-adj) // den))


BP_QMAX = 119


def bitplane_split(Wq):
    """CONTRACTS.md 5: hi = (w + 8) >> 4 (arithmetic), lo = w - 16*hi; w == 16*hi + lo."""
    Wq = np.asarray(Wq, dtype=np.int64)
    assert np.abs(Wq).max(initial=0) <= BP_QMAX, "bit-plane weights must be in [-119, 119]"
    hi = (Wq + 8) >> 4
    lo = Wq - 16 * hi
    assert hi.min(initial=0) >= -7 and hi.max(initial=0) <= 7 and lo.min(initial=0) >= -8 and lo.max(initial=0) <= 7
    return hi, lo
