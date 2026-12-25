# Commits of the 0.6.0 candidate

The audit reports cite commits of the repository in which the review was done. When the work was put on top of this repository's own history, the
commits got new hashes; content, order and subject lines are unchanged. Find a commit here by its subject: `git log --oneline --grep "<subject>"`.

| Hash in the reports | Branch | Subject |
|---|---|---|
| `a090c93` | `fix/cpu-pipeline` | fix(cpu): squash the instruction behind MRET |
| `c024830` | `fix/cpu-pipeline` | fix(cpu): execute the instruction in front of DIV/REM only once |
| `94cf502` | `fix/cpu-pipeline` | fix(cpu): an interrupt taken on MRET goes to the handler |
| `7e1d75c` | `fix/cpu-pipeline` | fix(cpu): EBREAK reports mcause 3 (breakpoint) |
| `039790b` | `fix/cpu-pipeline` | fix(cpu): npu.wait can be interrupted and waits for its own transfer |
| `2408f18` | `fix/soc-bus-hangs` | fix(soc): the arbiter keeps an offered address until it is accepted |
| `f1bd506` | `fix/soc-bus-hangs` | fix(soc): stores to the placeholder slaves complete |
| `d09d33f` | `fix/soc-bus-hangs` | fix(soc): no DMA setting or peripheral burst can block the bus |
| `0bb8337` | `fix/sw-libnrv-ci` | fix(nrvcc): a loop that writes the same output again keeps the last value |
| `ef48286` | `fix/sw-libnrv-ci` | fix(libnrv): no silent wrong results when the program shares DMA, weight memory or buffers |
| `2e37835` | `fix/sw-libnrv-ci` | fix(sdk): handlers that touch interrupts can no longer nest without end |
| `77c594d` | `fix/sw-libnrv-ci` | ci: run the guard tests, count skips, check every generated file |
| `b7767cc` | `fix/sdk-nrvc-silent-miscompiles` | fix(nrvc): padded AveragePool is right, unsupported forms are refused |
| `980c508` | `feat/energy-ina226-meter-v2` | feat(energy): external INA226 meter and a C-against-array energy benchmark |
| `3c6b87a` | `docs/honest-claims` | docs: claims that match the evidence |
| `7a75aef` | `docs/honest-claims` | test(sdk): a finished array job must not interrupt for ever under the UART handler |
| `390a0b0` | `fix/redteam-round2` | fix(cpu): npu.wait waits while the DMA is busy, not for its interrupt |
| `ef6a441` | `fix/redteam-round2` | fix(nrvcc): element accumulators compile, float accumulators stay in C |
| `8c16d03` | `fix/redteam-round2` | fix(nrvc, tests): refuse ArgMax over more than 128 values; unknown test options are errors |
| `4be8e7d` | `fix/redteam-round2` | fix(sdk): NPU and DMA wake the CPU every time under the UART handler |
| `f7538e1` | `fix/redteam-round2` | docs: warn about old bitstreams, correct status page and KWS notes |
| `aae71f6` | `perf/litex-policy-linkorder` | perf(litex): INT4 coupling rule, whole-model results over 6 link orders |
| `577d437` | `audit/full-review` | audit(phase 0): domain maps by 16 specialists |
| `9d8c604` | `audit/full-review` | audit(phase 0): Red Team review of the domain maps |
| `a4c203c` | `audit/full-review` | audit(phase 0): log of the baseline test run |
| `747dda7` | `audit/full-review` | audit: findings register, scorecard, programme and phase gate |
| `9e1a2a2` | `audit/full-review` | audit: Red Team review of the fixes, log of the first full run |
| `68c6dc4` | `audit/full-review` | audit: gate report, programme, register after round two, draft prospectus |
| `cfe0ed0` | `release/v0.6.0-rc` | exp(kws): cascade against the best static mixed-precision model |
| `5b00618` | `release/v0.6.0-rc` | exp(kws): verdict rule fixed before the run, INT8-only reference, honest escalation cost |
| `a3ee69a` | `release/v0.6.0-rc` | ci: check_generated ignores Python caches |
| `d9c2eb8` | `release/v0.6.0-rc` | docs: commit table for the audit, board steps warn about old bitstreams |
| `c2128f7` | `release/v0.6.0-rc` | fix(sdk): NPU driver, legacy backend and self-tests work on the chip with the NPU v2 |
| `5d6a784` | `release/v0.6.0-rc` | fix(sim/fw): the built-in image tests the array that is there |
| `d4784c8` | `release/v0.6.0-rc` | docs: record FW-6 (self-tests on the NPU v2 chip) |
