"""Static memory planner: tensor lifetimes -> one int8 arena with offsets.

The model input is read directly from the caller's buffer (not in the arena).
An op's output never shares memory with its inputs (kernels are not in-place).
Greedy-by-size first-fit (the TFLite Micro 'greedy memory planner' strategy).
"""

ALIGN = 4


def plan(Q):
    n_ops = len(Q.ops)
    first, last = {}, {}
    for i, op in enumerate(Q.ops):
        first[op["output"]] = i
        last.setdefault(op["output"], i)
        for t in op["inputs"]:
            if t != Q.input:
                last[t] = max(last.get(t, i), i)
    for t in Q.outputs:
        if t in first:
            last[t] = n_ops  # live until copied out
    if Q.exit is not None and Q.exit["tensor"] in first:
        last[Q.exit["tensor"]] = n_ops
    casc = getattr(Q, "cascade", None)
    if casc is not None:
        # escalation re-runs ops >= first bit-plane layer after the cheap pass: every tensor
        # produced before that point and read from it on must survive the whole cheap pass.
        f0 = casc["first"]
        for i, op in enumerate(Q.ops):
            if i >= f0:
                for t in op["inputs"]:
                    if t in first and first[t] < f0:
                        last[t] = n_ops
    tensors = sorted(first, key=lambda t: (-Q.size(t), first[t]))
    placed = []  # (off, size, first, last, name)
    offsets = {}
    for t in tensors:
        sz = (Q.size(t) + ALIGN - 1) // ALIGN * ALIGN
        lo, hi = first[t], last[t]
        conflicts = sorted((p for p in placed if not (p[3] < lo or p[2] > hi)), key=lambda p: p[0])
        off = 0
        for p in conflicts:
            if off + sz <= p[0]:
                break
            off = max(off, p[0] + p[1])
        placed.append((off, sz, lo, hi, t))
        offsets[t] = off
    arena = max([p[0] + p[1] for p in placed] or [0])
    naive = sum((Q.size(t) + ALIGN - 1) // ALIGN * ALIGN for t in tensors)
    # verify
    for a in placed:
        for b in placed:
            if a is b:
                continue
            if not (a[3] < b[2] or a[2] > b[3]):
                assert a[0] + a[1] <= b[0] or b[0] + b[1] <= a[0], (a, b)
    return dict(offsets=offsets, arena=arena, naive=naive, lifetimes={t: (first[t], last[t]) for t in first})
