"""Tiling analysis for an N x N weight-stationary-per-launch systolic array with
two ping-pong buffers of `buf_bytes` each.

The shipped NPU kernels (nrv_nn.c, NRV_USE_NPU) issue one launch per
(output position, 4-output-channel tile, 4-input tile).  This module reports
launch counts, PE utilisation and bytes staged, and how many weight tiles a
single 1 KB buffer could keep resident (the opportunity for a weight-stationary
schedule / the adaptive VMM in rtl/npu_v2).
"""
import math


def layer_cost(op, tensors, N=4, buf_bytes=1024):
    kind = op["op"]
    if kind not in ("fc", "conv", "dwconv"):
        return None
    O = op["W"].shape[0]
    K = int(op["W"].reshape(O, -1).shape[1]) if kind != "dwconv" else op["kh"] * op["kw"]
    H, W, C = tensors[op["output"]]["shape"]
    M = H * W  # output positions
    if kind == "dwconv":
        macs = M * C * K
        return dict(name=op["name"], op=kind, M=M, O=C, K=K, macs=macs, launches=0, util=0.0,
                    staged_bytes=0, weight_bytes=C * K, resident_tiles=0, on_npu=False)
    ot, kt = math.ceil(O / N), math.ceil(K / N)
    launches = M * ot * kt
    macs = M * O * K
    util = macs / (launches * N * N)
    tile_bytes = N * N * op["wbits"] // 8 + N            # weights + activations per launch
    per_buf_overhead = 2 * 4 * N                           # bias + outputs (int32)
    resident = max(0, (buf_bytes - per_buf_overhead) // (N * N * op["wbits"] // 8))
    staged = launches * (N * N + N)                        # int8 bytes over the bus (int4 unpacked by CPU)
    wbytes = math.ceil(O * K * op["wbits"] / 8)
    ws_staged = ot * kt * N * N + launches * N             # weight-stationary: weights once
    return dict(name=op["name"], op=kind, M=M, O=O, K=K, macs=macs, launches=launches, util=util,
                staged_bytes=staged, ws_staged_bytes=ws_staged, weight_bytes=wbytes,
                tiles=ot * kt, resident_tiles=resident, fits_one_buffer=ot * kt <= resident,
                on_npu=True)


def report(Q, N=4, buf_bytes=1024):
    rows = [r for r in (layer_cost(op, Q.tensors, N, buf_bytes) for op in Q.ops) if r]
    return rows
