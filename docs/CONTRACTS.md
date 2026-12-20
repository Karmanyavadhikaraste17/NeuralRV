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

---------------------------------------------------------------------------
# Wave 3 additions (flagship work, 19 Dec 2026)

## 5. Bit-plane weights and partial-sum-reuse escalation (the Gap-1 contribution)
INT8 weights used with bit-plane escalation are quantized symmetric per channel to [-119, 119].
Split each weight w into two signed 4-bit planes:
   hi = floor((w + 8) / 16)      (arithmetic: (w + 8) >> 4)   -> hi in [-7, 7]
   lo = w - 16*hi                                            -> lo in [-8, 7]
   so w == 16*hi + lo exactly.
Packing: a weight row is stored as two planes, each packed two nibbles per byte exactly like the
INT4 format of section 2 (low nibble = even output channel). Total storage = 8 bits/weight (no extra copy).
Cheap pass:      acc_hi[r] = sum_k hi[r][k] * x[k]              (raw, x is int8, zero-point folded into bias)
                 acc_cheap = 16*acc_hi + bias  -> requant with the SAME M0/shift as the INT8 layer
Escalation:      acc_lo[r] = sum_k lo[r][k] * x[k]
                 acc_full  = 16*acc_hi + acc_lo + bias  == exact INT8 result (bit-identical to W8A8)
Escalation therefore costs only the low-plane MACs; the high-plane partial sums are reused.
Confidence/exit rule (section 3) is evaluated on the cheap-pass outputs; policy:
   EXIT if margin >= threshold; ESCALATE if margin < threshold and energy_level >= min_level;
   otherwise ACCEPT_CHEAP (log as low-confidence). A third action SKIP (do not infer) may be issued by
   firmware when energy_level < skip_level.

## 6. Replaceable NN backend hook (so CPU / legacy NPU / VMM / CFU backends plug into generated models)
sw/nrv_nn exposes (weak default = portable C):
   void nrv_backend_matvec_s8(const int8_t *W, const int8_t *x, int32_t *acc, int rows, int cols);
      acc[r] = sum_{c<cols} W[r*cols + c] * x[c]   (overwrite acc; raw int32, no bias/zp)
   void nrv_backend_matvec_bp(const uint8_t *Whi_packed, const uint8_t *Wlo_packed, const int8_t *x,
                              int32_t *acc_hi, int32_t *acc_lo, int rows, int cols, int do_lo);
      bit-plane version (section 5); if do_lo==0 only acc_hi is produced.
All FC / conv (im2col) inner products in nrv_nn must go through these hooks. Backends override them
with strong definitions (e.g. litex/sw/backend_cfu.c, sdk/drivers/backend_vmm.c).

## 7. Ownership for wave 3
A (adaptive VMM v2.1): rtl/npu_v2/, sim/npu_v2/, CONTRACTS.md sections 5 only if a correction is needed (tell coordinator)
B (ML): compiler/, models/, sw/nrv_nn/, sw/compiled_model.c, sw/*.py
C (LiteX main platform): litex/, sdk/targets/litex/ (new), arduino/ (new LiteX variant only), ONE include line in sdk/Makefile
D (always-on system + energy): rtl/ except rtl/npu_v2, sim/ except sim/npu_v2, sdk/ except sdk/targets and sdk/Makefile include line from C, tools/energy/ (new), scripts/
Nobody runs git write commands. Read anything. Scratch: /tmp/claude-0/s/200031737368/scratchpad/<letter>/
