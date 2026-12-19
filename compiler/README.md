# nrvc: the NeuralRV neural-network compiler

`nrvc` takes a float ONNX model and calibration data and produces int8 C99 code for the
NeuralRV RV32IM SoC. The generated code calls only the kernel library in `sw/nrv_nn/`.
It also writes a bit-exact numpy **golden model** of the quantized graph. The C kernels,
the NPU path and any future RTL (e.g. `rtl/npu_v2`) are all tested against that golden model.

```
ONNX (float, batch 1) + calib.npy
  -> frontend    : ONNX -> channels-last IR; folds BatchNorm, bias-Add and Relu/Relu6/Clip;
                   turns Flatten/Reshape into aliases (the CHW-order permutation is folded into the next FC)
  -> quantize    : TFLite-int8 PTQ: per-output-channel symmetric weights, asymmetric int8
                   activations (min/max calibration), int32 bias at s_in*s_w, (M0, shift) per channel
  -> schedule    : topological order; with --early-exit the exit branch is scheduled first
  -> planner     : tensor lifetimes -> one static arena (greedy-by-size first fit), peak SRAM
  -> tiling      : 4x4 (N x N) NPU launch / utilisation / traffic report, 1 KB ping-pong check
  -> codegen     : <name>.c / <name>.h  (+ <name>.qgraph.pkl for the golden model, <name>.report.json)
```

## Usage

```sh
pip install numpy onnx onnxruntime torch       # torch only for the model scripts
python neuralrv_compiler.py model.onnx --calib calib.npy -o build --name mymodel \
       [--int4-weights exit_fc,other_layer] [--early-exit exit_logits 12] \
       [--input-scale 1.0 --input-zp 0] [--npu-n 4 --buf-bytes 1024]
# or: cd compiler && python -m nrvc ...
```

`calib.npy` holds float inputs of shape `(N, *input_shape_without_batch)`. 100 to 500
representative samples is enough. `--input-scale/--input-zp` pin the input quantization; for
example, the DHT model uses 1.0/0 so raw sensor integers can be fed straight in.

Firmware side:

```c
#include "mymodel.h"           /* also pulls in nrv_nn.h */
int8_t in[MYMODEL_INPUT_SIZE], out[MYMODEL_OUTPUT_SIZE];
/* q = round(x / MYMODEL_INPUT_SCALE) + MYMODEL_INPUT_ZP, channels-last (H, W, C) */
nrv_exit_info_t info;
int cls = mymodel_run(in, out, &info);   /* info may be NULL */
```

Compile `mymodel.c` together with `sw/nrv_nn/nrv_nn.c` (with `-I sw/nrv_nn`).
- **CPU only:** no extra flags. The code needs no libc or libgcc (it is fine with `-nostdlib`; nothing calls `__divdi3`).
- **NPU:** add `-DNRV_USE_NPU -I sw/hal` and `sw/hal/npu.c`. FC and Conv then run their matmul inner loops on the 4x4 array.

Python side: `from nrvc import golden; golden.run(Q, golden.quantize_input(Q, x))` gives the
same int8 tensors as the C code. `sw/neuralrv_pytorch.py` adds `model.to("neuralrv")`, which
returns a host object that runs this golden model.

## Op support

| ONNX op | Lowered to | Kernel (nrv_nn) | NPU path | Notes |
|---|---|---|---|---|
| Gemm, MatMul(+Add const) | fc | `nrv_fc_s8` | `nrv_fc_s8_npu` | int8 or int4 weights; alpha/beta folded |
| Conv (1-D) | conv | `nrv_conv1d_s8` | `nrv_conv2d_s8_npu` | stride, dilation, pads, auto_pad SAME/VALID |
| Conv (2-D) | conv | `nrv_conv2d_s8` (direct) | `nrv_conv2d_s8_npu` (im2col column + 4x4 tiles) | |
| Conv group==C (depthwise, multiplier 1) | dwconv | `nrv_dwconv_s8` | CPU | int8 weights only |
| BatchNormalization | folded into the preceding conv/fc | | | only when it directly follows conv/fc |
| Relu, Clip (Relu6), Relu after Add | fused act_min/act_max | | | standalone: `nrv_clamp_s8` |
| MaxPool / AveragePool (1-D/2-D) | maxpool / avgpool | `nrv_maxpool_s8` / `nrv_avgpool_s8` | CPU | count_include_pad supported, ceil_mode=0 only |
| GlobalAveragePool, GlobalMaxPool, ReduceMean(spatial) | avgpool/maxpool | same | CPU | |
| Add (two activations) | add | `nrv_add_s8` | CPU | TFLite int8 Add (left_shift 20) |
| Flatten, Reshape(to 2-D), Squeeze, Identity, Dropout | alias (no copy) | | | CHW->HWC permutation folded into the next FC |
| Softmax | softmax | `nrv_softmax_s8` | CPU | exp LUT (Q16), output scale 1/256 zp -128 |
| ArgMax | argmax | `nrv_argmax_s8` | CPU | |
| early-exit check | margin >= threshold | `nrv_margin_s8` | CPU | CONTRACTS.md 3; threshold is the runtime variable `<name>_exit_threshold` |

**Requantization** follows CONTRACTS.md section 1 exactly (SRDHM, RDBPOT, MBQM; M0 in
[2^30, 2^31), shift in [-31, 30]). Average pooling rounds half away from zero, as in TFLite.

**INT4 (W4A8)** uses `--int4-weights` with node names or output-tensor names, and packs per
CONTRACTS.md section 2. It works for FC and conv. CPU kernels unpack the nibbles inline; the
NPU path unpacks them to int8 before loading the tile.

**Early exit** uses `--early-exit <exit-head output tensor> <threshold>`. The ONNX model
needs two outputs (main and exit, with the same class count). The compiler schedules the
exit branch first and then emits a check: `margin = top1 - top2` on the exit head's int8
logits. If `margin >= <name>_exit_threshold`, the code copies the exit logits to `output`,
sets `info->exited = 1` and returns. Threshold units are int8 logit steps; the exit output
scale is in the report.

## NPU path (NRV_USE_NPU): assumptions

The path uses these `sw/hal/npu.h` functions: `npu_load_weight_row`, `npu_set_activations`,
`npu_launch(buf, 0, 0)`, `npu_wait_done`, `npu_read_result`. It does not use `npu_set_bias`
or `sw/npu_driver.c`.

It assumes the following:
1. The 4x4 tile computes `out[r] = sum_c W[r][c] * act[c]` as raw int32 when bias and ReLU are off. Row r is an output channel, matching `accum[r]` in `rtl/npu_systolic_array.v`.
2. Ping-pong: the CPU may stage buffer B while buffer A computes. Results of buffer A are read only after `npu_wait_done()` and before A is relaunched.
3. The array multiplies raw int8 activations. The zero-point correction is therefore precomputed into `bias_npu[o] = bias[o] - in_zp * sum_k W[o][k]`, and conv padding taps are filled with `in_zp`. The result is mathematically identical to the CPU path, and the tests check this bit-exactly.
4. Each launch restages its 4x4 weight tile (16 B) and 4 activations; there is no weight-stationary reuse yet. The tiling report shows how many bytes a weight-stationary schedule would stage.

`compiler/tests/host_npu/` is a host emulator of this API that reproduces the RTL semantics
and enforces the ping-pong rules. It is used for the bit-exact tests of the NPU path.

## Tests

```sh
python compiler/tests/run_all.py                 # qmath (200k) + op coverage (5 models x 200 inputs, ref + NPU-emul)
python compiler/tests/run_all.py --with-models   # + KWS DS-CNN build test, DHT + vibration training/reports
```

## Limitations

- The model must have batch 1 and a single input. Only static shapes are supported.
- There is no Concat, Mul, Sub, Sigmoid/Tanh, LSTM/GRU, Transpose (other than Flatten), Pad, Resize or grouped conv with 1 < group < C.
- The depthwise multiplier must be 1, and depthwise weights cannot be int4.
- Calibration is plain min/max; there is no percentile or KL calibration and no QAT. Accuracy can drop on outlier-heavy activations.
- Softmax output uses TFLite's fixed (1/256, -128) quantization, and its exp LUT is integer-exact but not identical to the TFLite reference implementation.
- The NPU kernels are correctness-first: one launch per 4x4 tile with MMIO staging. There is no DMA and no weight-stationary reuse. Depthwise, pooling and Add stay on the CPU.
- The arena planner does no in-place reuse. The input buffer belongs to the caller, and the arena is a static array: one model instance, not re-entrant.
- MFCC/feature extraction for KWS is not generated. The firmware must implement the front end described in `models/kws_dscnn/train.py`.
