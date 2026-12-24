# libnrv and nrvcc: related work and what may be claimed

Read on 25 December 2026. This was a short search, not a systematic review; repeat it before any paper.

## Closest work

| Work | What it does | Difference to libnrv / nrvcc |
|---|---|---|
| [KernelFaRer](https://jnamaral.github.io/CDOL/papers/CarvalhoTACO21.pdf) (de Carvalho et al., ACM TACO 2021) | LLVM pass that finds GEMM and SYR2K loop nests and replaces them by library calls on Xeon, POWER9, EPYC | no small array, no filters, static replacement without a size-based decision |
| [ATC, "Matching linear algebra and tensor code..."](https://ar5iv.labs.arxiv.org/html/2301.11659) (Martinez et al., CC 2023) | finds GEMM and convolution in legacy C with a classifier; a trained model decides **at run time** between CPU and accelerator | targets GPU tensor cores and TPU; results matched by input/output testing |
| [TDO-CIM](https://ar5iv.arxiv.org/html/2007.00060) (Vadivel et al., 2020) | transparent detection with polyhedral tactics, offload to a simulated memristor crossbar | compile-time decision, GEMM/GEMV-like kernels |
| [Bind the Gap](https://pldi22.sigplan.org/details/pldi-2022-pldi/14/Bind-the-Gap-Compiling-Real-Software-to-Hardware-FFT-Accelerators) (PLDI 2022) | adapts existing C code to FFT accelerators | FFT only (found in the search, not read yet) |
| [Line detection on Gemmini](https://arxiv.org/pdf/2402.00496) (Belda et al.) | rewrites Canny/Hough **by hand** as matrix products for a 16x16 Gemmini, 3.7x | shows the manual work that nrvcc wants to avoid |
| [Autocomp](https://arxiv.org/html/2505.18574v5) (Hong et al.) | a language model optimises Gemmini kernels offline, 5.6x over the vendor library for GEMM | needs expert kernels and hardware feedback, no fallback to C |
| [Quadrilatero](https://ar5iv.labs.arxiv.org/html/2504.07565) (Cammarata et al., CF 2025 companion) | 4x4 weight-stationary matrix coprocessor for microcontroller-class RISC-V | hand-written matrix instructions |
| [RV32IMC + 4x4 array](https://www.preprints.org/manuscript/202610.3021) (Taha et al., preprint 2026) | tightly coupled 4x4 INT8 array, 4.2x over RV32IM in RTL simulation | hand-written custom instructions, linear classifier only |

## Do not claim

* that recognising matrix loops in C, or deciding at run time between CPU and accelerator, is new. Both exist (first two rows);
* any energy or board result.

## Can be claimed, with the numbers in `sw/nrv/README.md`

* One description (trip counts and strides) and one planner cover matrix products, FIR and correlation, 2-D filters, CNN layers,
  transforms, Gram matrices and 16-bit data on a microcontroller-class SoC with a 4x4 array and 1 KB local memories.
* The planner maps sliding windows to shifted filter copies by itself and declines when plain C is predicted faster.
* The same C source runs bit-exact with 4x4, 8x8 and 16x16 arrays, with a bus-attached array and with a custom instruction.

"First" may only be written after a systematic search shows that nobody combines these on a microcontroller-class array. A good
study for a paper: plain C, CMSIS-NN style hand-written kernels, `nrvcc`, and an exhaustive search of all mappings (how far is the planner
from the optimum?), over many shapes, on the board, with energy.
