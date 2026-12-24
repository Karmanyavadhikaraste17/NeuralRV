# Running libnrv on another accelerator

Everything above the hardware is portable C. A new target needs five small functions and one table, about 100 lines.
`nrv_hw.c` holds two complete examples (own SoC, LiteX); `tests/mock_hw.h` is a third one in pure software, a good
starting point because it checks every access.

## What the hardware must be able to do

An N x N array (N = 4, 8 or 16) of signed 8-bit multipliers with 32-bit accumulators, two local memories, and a job that computes

```
for every enabled row r:  acc[r] = (clear ? 0 : acc[r]) + sum over kt steps, n bytes each, of  weight * (data - zero point)
```

* Weight memory: step `k` of row `r` is word group `w + k*N + r`, N bytes. Data memory: step `k` is group `x + k`, N bytes.
* A job can start at any step, and accumulators can be read by the CPU.
* Data is signed, or unsigned stored minus 128 with zero point -128.

Weight-stationary and output-stationary arrays both fit, since only the result of a job matters. Without `clear = 0` (accumulate
across jobs), return an error from `probe` for sums longer than the weight memory, or add the partial sums in `run`.

## The interface (`nrv_hal_t` in `nrv_core.h`)

| Function | Must do |
|---|---|
| `probe(hw)` | fill in `has_array`, `n`, memory sizes in bytes and their addresses as the CPU sees them |
| `open(u8)` | called once per library call: set the data zero point for signed or unsigned data |
| `run(r)` | run `r->count` jobs (repeated `r->reps` times), store or add the accumulators to `y`; non-zero = error |
| `dma(...)` | optional: copy `n` rows of `run` words with a destination step |
| `cycles()` | optional: a cycle counter, for `nrv_explain()` |

`nrv_set_hal(&my_hal)` selects it. If `run` ever fails, the library switches the array off, repeats the job in C and the
program continues.

## The cost table

`nrv_cost_t` holds about twenty measured costs (cycles per copied word, per job, per result, per C multiplication, ...). They
only influence speed, never results. To find them:

1. start with the table of the closest existing target;
2. force the array (`nrv_force(NRV_ON_ARRAY)`), run a matrix x vector, a matrix product, a FIR filter and an image filter in a few
   sizes, and compare `nrv_last()->cycles` with `nrv_last()->estimate`;
3. adjust `word`, `row`, `job`, `out` until both agree within about 20 %, then `cpu_mac` against the plain loops.

## Check

`python sw/nrv/tests/run_tests.py` for the portable part, then `sdk/examples/nrv_cookbook` on the target: it compares every
result with plain C and fails if the array was used and lost.
