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
       [--bitplane all|layer,layer --cascade-threshold 8 --min-level 1 --skip-level 0] \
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
- **Legacy 4x4 NPU:** add `-DNRV_USE_NPU -I sw/hal` and the sources `sw/nrv_nn/backend_npu_legacy.c` + `sw/hal/npu.c`.
  FC and Conv then run their matmul inner loops on the 4x4 array. (Without `backend_npu_legacy.c` the
  same build silently runs on the CPU - the old `nrv_fc_s8_npu` / `nrv_conv2d_s8_npu` names are now aliases.)
- **Any other accelerator (VMM v2, CFU, ...):** link a file with strong definitions of the two backend hooks below.

### Backend hooks (CONTRACTS.md 6)

Every FC and conv (im2col) inner product in `nrv_nn` calls one of

```c
void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                           int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo);
```

`nrv_nn.c` defines both as **weak** portable C; a backend overrides them. `x` is raw int8: the compiler folds
the zero point into the bias (`bias_folded = bias - in_zp * rowsum(W)`, formerly `bias_npu`) and conv padding
taps are fed as `in_zp`, so the hooks see a plain integer matrix-vector product. Rows are handed over in chunks
of `NRV_ROW_CHUNK` (default 32, even), always starting at an even row. Packed INT4 layers call
`matvec_bp(W4, NULL, x, acc, NULL, rows, cols, 0)` (INT4 packing == one bit plane); a low-plane-only
escalation calls `matvec_bp(Wlo, NULL, x, acc_lo, NULL, ...)`. Exception: depthwise conv (C independent
length-k_h*k_w dot products, not a matrix-vector product) stays in portable C.

### Bit-plane cascade (`--bitplane`, CONTRACTS.md 5)

`--bitplane all` (or a list of fc/conv node / output names) quantizes those layers to [-119, 119] and stores
each weight as two signed 4-bit planes (`w = 16*hi + lo`, packed like INT4; 8 bits/weight in total). The
generated `<name>_run` then does:

1. `energy_level < skip_level` -> **SKIP** (returns -1, no inference).
2. **Cheap pass:** every bit-plane layer uses only its high plane (`acc = 16*acc_hi + bias_cheap`, same
   M0/shift). The high-plane partial sums of the *first* bit-plane layer (the reuse layer) are stored
   (`<NAME>_BP_STORE_BYTES` of int32).
3. margin = top1 - top2 of the cheap int8 logits (CONTRACTS.md 3). `margin >= <name>_exit_threshold` -> **EXIT**.
4. else if `energy_level >= min_level` -> **ESCALATE**: the reuse layer computes only its low plane and adds
   the stored high-plane sums; later layers are recomputed exactly (both planes). The result is
   **bit-identical to the INT8 model** (tested).
5. else -> **ACCEPT_CHEAP** (cheap logits, flagged low confidence).

Runtime variables: `<name>_exit_threshold`, `<name>_energy_level` (the app sets it, e.g. from the supercap
ADC), `<name>_min_level`, `<name>_skip_level`; `info->action` returns `NRV_ACT_EXIT / ESCALATE /
ACCEPT_CHEAP / SKIP`. The arena planner keeps every tensor that escalation re-reads alive across the cheap
pass. Golden model: `golden.run_cascade(Q, xq, threshold, energy_level, ...)` (also returns MAC counts per
phase and precision); `golden.run_batch(Q, X, cheap_layers=...)` evaluates whole test sets (exact, float64
BLAS with integer partial sums < 2^31).

Only reuse of the first bit-plane layer is implemented (exact and cheap in memory); later layers see
different inputs after escalation, so their high-plane sums cannot be reused without per-layer int32 buffers
(the flagship study quantifies that upper bound). Combining `--bitplane` with `--early-exit` is rejected,
and the model output must be logits (no ArgMax).

`python -m nrvc.regen <name>.qgraph.pkl` regenerates C from a saved quantized graph (same integers, current
kernel API).

Python side: `from nrvc import golden; golden.run(Q, golden.quantize_input(Q, x))` gives the
same int8 tensors as the C code. `sw/neuralrv_pytorch.py` adds `model.to("neuralrv")`, which
returns a host object that runs this golden model.

## Op support

| ONNX op | Lowered to | Kernel (nrv_nn) | NPU path | Notes |
|---|---|---|---|---|
| Gemm, MatMul(+Add const) | fc | `nrv_fc_s8` / `nrv_fc_bp_s8` | backend hooks | int8, int4 or bit-plane weights; alpha/beta folded |
| Conv (1-D) | conv | `nrv_conv1d_s8` / `nrv_conv_bp_s8` | backend hooks (im2col column) | stride, dilation, pads, auto_pad SAME/VALID |
| Conv (2-D) | conv | `nrv_conv2d_s8` / `nrv_conv_bp_s8` | backend hooks (im2col column) | 1x1 unpadded convs need no im2col copy |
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

## Legacy NPU backend (NRV_USE_NPU, `backend_npu_legacy.c`): assumptions

The backend uses these `sw/hal/npu.h` functions: `npu_load_weight_row`, `npu_set_activations`,
`npu_launch(buf, 0, 0)`, `npu_wait_done`, `npu_read_result`. It does not use `npu_set_bias`
or `sw/npu_driver.c`.

It assumes the following:
1. The 4x4 tile computes `out[r] = sum_c W[r][c] * act[c]` as raw int32 when bias and ReLU are off. Row r is an output channel, matching `accum[r]` in `rtl/npu_systolic_array.v`.
2. Ping-pong: the CPU may stage buffer B while buffer A computes. Results of buffer A are read only after `npu_wait_done()` and before A is relaunched.
3. The array multiplies raw int8 activations. The zero-point correction is precomputed into the (now universal) folded bias `bias[o] - in_zp * sum_k W[o][k]`, and conv padding taps are filled with `in_zp`. The result is identical to the CPU path, and the tests check this bit-exactly.
5. The array has no 4-bit mode: INT4 / bit-plane nibbles are sign-extended to int8 while staging (correct, no energy benefit).
4. Each launch restages its 4x4 weight tile (16 B) and 4 activations; there is no weight-stationary reuse yet. The tiling report shows how many bytes a weight-stationary schedule would stage.

`compiler/tests/host_npu/` is a host emulator of this API that reproduces the RTL semantics
and enforces the ping-pong rules. It is used for the bit-exact tests of the NPU path.

## Tests

```sh
python compiler/tests/run_all.py                 # qmath (200k) + op coverage (5 models x 200 inputs, ref + NPU-emul)
                                                 # + bit-plane cascade (6 models x 150 inputs x 6 policies x 2 backends)
python compiler/tests/run_all.py --with-models   # + KWS DS-CNN build test, DHT + vibration training/reports
```

## Limitations

- The model must have batch 1 and a single input. Only static shapes are supported.
- There is no Concat, Mul, Sub, Sigmoid/Tanh, LSTM/GRU, Transpose (other than Flatten), Pad, Resize or grouped conv with 1 < group < C.
- The depthwise multiplier must be 1, and depthwise weights cannot be int4.
- Calibration is plain min/max; there is no percentile or KL calibration. QAT is done outside the compiler
  (`models/qat.py`: weight fake-quant per mode `8`/`4`/`bp`/`bphi`, exported so nrvc recovers the same integers).
- Softmax output uses TFLite's fixed (1/256, -128) quantization, and its exp LUT is integer-exact but not identical to the TFLite reference implementation.
- The NPU kernels are correctness-first: one launch per 4x4 tile with MMIO staging. There is no DMA and no weight-stationary reuse. Depthwise, pooling and Add stay on the CPU.
- The arena planner does no in-place reuse. The input buffer belongs to the caller, and the arena is a static array: one model instance, not re-entrant.
- MFCC/feature extraction for KWS is not generated. The firmware must implement the front end described in `models/kws_dscnn/train.py`.
