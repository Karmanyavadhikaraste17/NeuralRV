# Historical RTL patches (all fixed upstream - not applied any more)

While the SDK was being written (Dec 2026) three RTL bugs blocked C programs.
The SDK simulation used to apply these patches to a private copy of `rtl/`.
**All three are now fixed in `rtl/` itself** and `sim/run_example.sh` simulates
the repository RTL exactly as-is. The patch files are kept only as a record of
what was wrong; they no longer apply.

| Patch | Bug | Upstream fix |
|---|---|---|
| `01_l1_icache_refill_target.patch` | `l1_icache.v` REFILL wrote the line under the *redirected* PC's set/tag when a branch happened during a miss -> wrong instructions after taken branches | `rtl/l1_icache.v` (refill target latched at miss time), see `docs/RTL_FIXES.md` |
| `02_axi4_interconnect_wready.patch` | `axi4_interconnect.v` `M_WREADY` not gated by `valid_w_route` -> hang on back-to-back GPIO/SEG7/NPU writes | `rtl/axi4_interconnect.v` |
| `03_cpu_irq_window.patch` | interrupt taken while EX held a bubble or a stalled load/store/mul-div -> instruction replayed/skipped (`timer_interrupt` printed `done: 0 ticks`) | `rtl/csr.v` new `irq_window` input, driven by `idex_valid & ~stall_idex_exmem` in `rtl/cpu_core_pipeline.v` (precise interrupts; `mip` still shows the raw lines) |
