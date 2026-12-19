# Shared interface contracts (NeuralRV v2 work)

## 1. Integer requantization (bit-exact, TFLite/gemmlowp semantics)
acc32  = bias32 + sum_k (x[k] - x_zp) * w[k]          (weights symmetric, w_zp = 0)
out8   = clamp(y_zp + MBQM(acc32, M0, shift), act_min, act_max)
MBQM(x, M0, shift): ls = max(shift,0); rs = max(-shift,0)
   return RDBPOT( SRDHM( x << ls , M0 ), rs )      (x<<ls is 32-bit wrap, ls is 0 in practice)
SRDHM(a,b): if a==b==INT32_MIN return INT32_MAX
   ab = (int64)a*b ; nudge = ab>=0 ? (1<<30) : (1-(1<<30))
   return (int32)((ab + nudge) / (1LL<<31))         (C division, truncates toward zero)
RDBPOT(x,e): mask=(1<<e)-1; rem = x & mask; thr = (mask>>1) + (x<0 ? 1:0)
   return (x >> e) + (rem > thr ? 1 : 0)            (>> is arithmetic)
M0 is Q31 in [2^30, 2^31), per output channel; shift in [-31, 30] per output channel.

## 2. Weight formats
INT8: per-output-channel symmetric, range [-127,127], row-major W[out][in].
INT4 (W4A8 mode): per-output-channel symmetric, range [-7,7] (also -8 allowed), packed two per byte:
   byte j of packed row-pair = (w[2*p+1][k] & 0xF) << 4 | (w[2*p][k] & 0xF)  -- low nibble = even output channel.
Activations are always INT8 asymmetric (x_zp in [-128,127]).

## 3. Confidence / early-exit rule
margin = top1(logit_int) - top2(logit_int) computed on the INT32 accumulators (or INT8 outputs) of the exit layer.
exit if margin >= threshold (threshold register, same units). Hardware exposes margin, top1 index, exit flag.

## 4. File ownership during parallel work
P1 RTL health/docs: existing rtl/*.v, sim/* (except sim/npu_v2), synth/*, docs/*, README.md, *.md at root (except CONTRACTS.md), tools/verify_requirements.py, scripts/
P2 compiler + NN kernels: neuralrv_compiler.py, compiler/ (new), sw/nrv_nn/, models/ (new), sw/neuralrv_pytorch.py, sw/gen_onnx.py, sw/anomaly_model.py, sw/pytorch_example.py, sw/compiled_model.c
P3 SDK: sdk/ (new), sw/hal/*, sw/main.c, sw/crt0.s, sw/link.ld, sw/Makefile, sw/bootloader/*, sw/npu_driver.*, tools/flash_uart.py, arduino/ (new)
P4 adaptive VMM: rtl/npu_v2/, sim/npu_v2/
P5 VexRiscv+LiteX: litex/
Nobody runs git add/commit/checkout/reset. Read anything; write only what you own. Scratch work in your own folder under /tmp/claude-0/s/200031737368/scratchpad/<phase>/.
