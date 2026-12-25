# libnrv: use the systolic array from plain C

You write C. The library and the small translator `nrvcc` decide what runs on the array, how it is cut
into pieces, and when the plain loop is the better choice. No register, address, alignment or memory
size of the hardware appears in your program, and the same source runs on a PC, on a chip without an
array, on the NeuralRV SoC and on LiteX/VexRiscv.

## Way 1: keep your loops, add one line

```c
#pragma nrv
for (int i = 0; i < 24; i++)
    for (int j = 0; j < 24; j++) {
        int s = 0;
        for (int k = 0; k < 48; k++)
            s += A[i][k] * B[k][j];
        C[i][j] = s;
    }
```

Put `include $(SDK)/../sw/nrv/nrv.mk` into the `app.mk` of your application. While building, `nrvcc`
says what it did with every marked loop, or why it did nothing:

```
nrvcc: main.c:23: offloaded, whole nest: C[i][j] = sum of A[i][k] * B[k][j]
nrvcc: main.c:65: NOT offloaded: the loop writes to `recursive` and also uses it as a factor. It stays plain C.
```

Your loop stays in the program and runs whenever the array is absent or slower. Offsets, rounding, shifts,
saturation, bias and several sums per loop may stand around the sum. `NRVCC_FLAGS=--auto` tries every
loop without a pragma, `NRVCC=0` switches the translator off. Example: `sdk/examples/nrv_pragma`.

## Way 2: call a function

```c
#include <nrv.h>
int8_t A[32][64], x[64];
int    y[32];
nrv_matvec(y, A, x, 32, 64);        /* y = A * x */
nrv_explain();                      /* prints in words what happened and why */
```

| Job | Call |
|---|---|
| matrix product | `nrv_matmul(C, A, B, m, k, n)`, `nrv_matmul_t` (B transposed) |
| matrix x vector | `nrv_matvec(y, A, x, m, k)`, `nrv_matvec_t`, `nrv_matvec_q15` |
| filter, correlation | `nrv_fir(y, x, nx, h, nh)`, `nrv_correlate`, `nrv_fir_q15` |
| polynomial product, full convolution | `nrv_convolve(y, a, na, b, nb)` |
| image filter | `nrv_filter2d(y, img, h, w, kernel, kh, kw)` |
| neural-network layer | `nrv_conv2d(y, x, w, &geometry)`, `nrv_depthwise2d`, `nrv_matvec` |
| DCT, DFT, Haar, rotation | `nrv_transform(y, T, x, blocks, u, k)` |
| covariance, Gram matrix | `nrv_gram(C, X, n, k)` |
| nearest stored vector | `nrv_norms`, `nrv_nearest` |
| float matrix x vector without an FPU | `nrv_fmat_init`, `nrv_fmatvec` (returns an error bound) |

Arrays are `int8_t`, `uint8_t` or `int16_t` in any mix, results `int` or `int64_t`. All results are the exact
integers of the obvious loops (only the float function approximates, and it returns its error bound).
Arduino sketches use the same calls (library *NRV* in the board package). `sdk/examples/nrv_cookbook` shows
every job both ways.

Optional: declare tables that never change `const`, so they can stay loaded in the array; `nrv_check(1)`
recomputes every result in C and counts differences.

## Measured

Cycles on the RTL (Verilator), own SoC, 4x4 array, 32-bit bus. The C columns are the plain loops with warm
caches. "start" is the call in which the library plans a new shape, "then" every later call.
Reproduce with `sdk/sim/run_cookbook.sh`; timing moves by a few percent with code placement.

| Job | C `-O2` | C `-O3` unrolled | start | then | gain over `-O2` | over the faster C | ran on |
|---|---:|---:|---:|---:|---:|---:|---|
| neural layer, 32 x 64 | 24,369 | 15,462 | 26,839 | 18,524 | 1.3x | **0.8x** | array |
| matrix product, 16x32 by 32x16 | 113,777 | 78,142 | 55,194 | 33,108 | 3.4x | 2.4x | array |
| FIR, 64 taps, 512 samples | 365,795 | 222,543 | 61,647 | 44,446 | 8.2x | **5.0x** | array |
| image filter 5x5, 32x32 pixels | 253,438 | 164,277 | 170,091 | 145,987 | 1.7x | 1.1x | array |
| image filter 7x7, 32x32 pixels | 406,578 | 254,773 | 190,393 | 166,257 | 2.4x | 1.5x | array |
| CNN layer, 16 filters 3x3x8 | 960,549 | 1,027,798 | 168,044 | 125,443 | 7.7x | **7.7x** | array |
| nearest of 64 vectors, 32-D | 26,708 | 17,916 | 30,294 | 21,992 | 1.2x | **0.8x** | array |
| 8-point transform, 64 blocks | 50,731 | 55,334 | 49,514 | 23,131 | 2.2x | 2.2x | array |
| covariance, 64 samples x 16 | 380,332 | 336,676 | 107,247 | 89,271 | 4.3x | 3.8x | array |
| polynomial product, 256 x 64 | 264,005 | 172,028 | 115,669 | 98,720 | 2.7x | 1.7x | array |
| Q15 FIR, 128 taps, 384 samples | 821,346 | 615,778 | 740,258 | 592,988 | 1.4x | 1.0x | array |
| Q15 FIR, 16 taps, 256 samples | 72,482 | 57,376 | 90,417 | 76,815 | 0.9x | 0.7x | C (the library declines) |
| float matrix x vector, 24 x 64 | 1,266,533 | 1,251,356 | 167,188 | 137,976 | 9.2x | 9.1x | integer C |

The second C column is the same source with `-DC_UNROLL` (`-O3 -funroll-loops`). **Known weakness:** the library estimates the
cost of plain C from the `-O2` column, so for weights that are used once it chooses the array although unrolled C would win. If your
own loop is compiled with `-O3 -funroll-loops`, measure both.

The same source on LiteX + VexRiscv, where the library also has the custom instruction (CFU): neural layer
2.5x (CFU), matrix product 5.3x, FIR 10.8x, image filters 2.5x and 3.6x, CNN layer 10.1x, transform 3.3x.

**Larger caches help more than a larger array.** The processor has 512-byte caches; `CACHE_SETS=256` (a parameter of
`fpga_top_pipeline`, 8 KB each) needs no other change. Same programs, RTL simulation, gain over plain C on the same chip:

| Job | 512-byte caches | 8 KB caches |
|---|---:|---:|
| neural layer, 32 x 64 | 1.3x | 1.8x |
| matrix product, 16x32 by 32x16 | 3.2x | 4.2x |
| FIR, 64 taps | 8.3x | 10.0x |
| image filter 5x5 / 7x7 | 1.7x / 2.4x | 2.4x / 3.6x |
| CNN layer | 8.0x | 10.1x |

Planning a new shape also becomes two to three times cheaper. Quartus run 4 fitted these caches with the legacy NPU; the build with NPU v2.1
still has to be fitted.

Larger arrays on the RTL (NPU parameter `N`, same 32-bit bus and 1 KB memories): all results stay exact, but speed hardly changes. With
8x8 the FIR filter gains 7.6x and the CNN layer 9.2x; with 16x16 a 64-tap filter no longer fits the weight memory and gains 1.1x.
The bus and the memories, not the multipliers, are the limit.

Plain C loops through `#pragma nrv` (`sdk/examples/nrv_pragma`, default `-Os` build, same checksums): matrix product
636,933 to 84,263 cycles, FIR with saturation 238,195 to 128,470, CNN layer with scaling and clamping 913,469 to 299,663.

Keyword spotting (DS-CNN-32 on real Speech Commands clips, bit-exact): 25.4 M cycles per clip with v0.4 kernels,
14.6 M with the faster C kernels of `sw/nrv_nn`, **8.1 M** with `USE_ARRAY=1`.

## How it works

Every job above is one loop nest, `y[..] += a[..] * x[..]`, described by a trip count and three strides per loop
(`nrv_nest_t` in `nrv_core.h`). For such a nest the planner

1. decides which operand sits in the array as weights and which one streams;
2. looks for a sliding window. In a filter, the N rows of the array hold N copies of the filter, each shifted by one
   sample, so that one run gives N outputs and neighbouring runs share the loaded samples;
3. cuts sums and operands to the local memories, chooses the loading order, CPU copy or DMA;
4. splits 16-bit numbers into bytes, and unsigned times unsigned into two signed parts;
5. predicts the cycles of the best variant and of plain C, and takes the smaller one;
6. remembers the plan for the next call of the same shape.

Rows, columns and memory sizes are read from the hardware at start: 4x4, 8x8 and 16x16 arrays are tested.

## Limits

* The library takes 17 to 19 KB of the 32 KB program memory and 3 KB of data memory (7 KB with `nrvcc` loops). Use
  `nrv_print.h` instead of `printf` in big programs.
* Not reentrant: do not call it from interrupt handlers.
* The 4x4 array moves data over a 32-bit bus. When each weight is used once (single matrix x vector) the gain is
  small, and an 8x8 array does not change that; it needs a wider bus first.
* 16-bit data needs four to six byte passes, so short 16-bit filters stay in C.
* Planning a new shape costs 2,000 to 45,000 cycles once (up to 150,000 for 16-bit operands).
* `nrvcc` handles C, not C++. With the pragma you promise that functions called in the loop do not change the operands.
* All numbers are from RTL simulation. Nothing here has been measured on the board yet.

## Files and tests

`nrv.h`/`nrv.c` functions, `nrv_core.h`/`nrv_core.c` planner and engine, `nrv_hw.c` the two hardware back-ends and their
measured costs, `nrvcc.py` + `nrv_loops.*` the loop translator, `nrv_nn_backend.c` the link to compiled networks,
[`PORTING.md`](PORTING.md) for another accelerator.

`python sw/nrv/tests/run_tests.py` runs about 65,000 calls with random nests on nine modelled chips with a bounds-checked array
model, all functions in C and C++, and `nrvcc` on real and on deliberately unsuitable loops.

Replaces `sw/nrv_sys` (commit `ba97ec4`). Old to new: `nrv_gemv_i8` is `nrv_matvec`, `nrv_gemm_i8` is `nrv_matmul`,
`nrv_corr1d_i8`/`nrv_fir_i8` are `nrv_correlate`/`nrv_fir`, `nrv_conv2d_raw_i8` is `nrv_conv2d`; plans and arenas are no
longer needed.

Related work: [`docs/research/libnrv-related-work.md`](../../docs/research/libnrv-related-work.md).
