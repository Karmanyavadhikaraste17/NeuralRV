"""nrvc command line: python -m nrvc model.onnx --calib calib.npy -o build/ --name mymodel"""
import argparse
import numpy as np


def main(argv=None):
    ap = argparse.ArgumentParser(prog="nrvc", description="NeuralRV ONNX -> int8 C compiler")
    ap.add_argument("onnx")
    ap.add_argument("--calib", help=".npy float calibration inputs (N, *input_shape_without_batch)")
    ap.add_argument("-o", "--out", default="build_nrvc")
    ap.add_argument("--name", default="model")
    ap.add_argument("--int4-weights", default="", help="comma-separated node or output-tensor names")
    ap.add_argument("--early-exit", nargs=2, metavar=("TENSOR", "THRESHOLD"),
                    help="exit-head output tensor (or node name) and int8 margin threshold")
    ap.add_argument("--bitplane", help="bit-plane cascade (CONTRACTS.md 5): 'all' or comma-separated fc/conv "
                    "node or output names; weights in [-119,119] stored as two 4-bit planes")
    ap.add_argument("--cascade-threshold", type=int, default=8, help="cheap-pass int8 margin to EXIT")
    ap.add_argument("--min-level", type=int, default=1, help="energy_level needed to ESCALATE")
    ap.add_argument("--skip-level", type=int, default=0, help="energy_level below which inference is SKIPped")
    ap.add_argument("--input-scale", type=float)
    ap.add_argument("--input-zp", type=int)
    ap.add_argument("--npu-n", type=int, default=4)
    ap.add_argument("--buf-bytes", type=int, default=1024)
    a = ap.parse_args(argv)
    from .api import compile_model
    from .frontend import load_onnx
    if a.calib:
        calib = np.load(a.calib)
    else:
        G, _ = load_onnx(a.onnx)
        shp = [int(d) for d in G.onnx_input_shape[1:]]
        print("[nrvc] WARNING: no --calib given, using N(0,1) random calibration data")
        calib = np.random.default_rng(0).standard_normal((64, *shp)).astype(np.float32)
    iq = (a.input_scale, a.input_zp) if a.input_scale is not None else None
    r = compile_model(a.onnx, calib, a.out, name=a.name,
                      int4_layers=[s for s in a.int4_weights.split(",") if s],
                      early_exit=(a.early_exit[0], int(a.early_exit[1])) if a.early_exit else None,
                      input_qparams=(iq[0], iq[1] or 0) if iq else None, npu_n=a.npu_n, buf_bytes=a.buf_bytes,
                      bitplane=(None if not a.bitplane else
                                ("all" if a.bitplane == "all" else [s for s in a.bitplane.split(",") if s])),
                      cascade=dict(threshold=a.cascade_threshold, min_level=a.min_level, skip_level=a.skip_level))
    print(f"[nrvc] wrote {r['paths']['c']} {r['paths']['h']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
