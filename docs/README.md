# NeuralRV documentation

## Start here
| Document | What it answers |
|---|---|
| [PROJECT_STATUS.md](PROJECT_STATUS.md) | What exists, what is verified, what is only estimated, and the dated plan |
| [FEATURE_STATUS.md](FEATURE_STATUS.md) | Block-by-block status with evidence |
| [TESTING.md](TESTING.md) | How to run every test, expected results and tool versions |
| [PROJECT_MODULES.md](PROJECT_MODULES.md) | The project as eight linked modules, with a reading order |
| [../sw/nrv/README.md](../sw/nrv/README.md) | How to use the array from plain C |

## Architecture and interfaces
| Document | Contents |
|---|---|
| [ARCHITECTURE_REFERENCE.md](ARCHITECTURE_REFERENCE.md) | CPU, caches, bus, NPU and peripherals in detail |
| [ARCHITECTURE_DIAGRAM.md](ARCHITECTURE_DIAGRAM.md) | Block diagrams |
| [MEMORY_MAP.md](MEMORY_MAP.md) | Address map and registers (single source of truth) |
| [CONTRACTS.md](CONTRACTS.md) | Bit-exact integer math, weight formats, early-exit and bit-plane rules shared by RTL, compiler and firmware |
| [../rtl/npu_v2/README.md](../rtl/npu_v2/README.md) | NPU v2.1 adaptive VMM |

## Implementation results
| Document | Contents |
|---|---|
| [QUARTUS_RESULTS.md](QUARTUS_RESULTS.md) | Measured Quartus fit, timing and PowerPlay estimates (seven runs) |
| [BOARD_STEPS_QUARTUS.md](BOARD_STEPS_QUARTUS.md) | Building and running on the DE2-115 |
| [TIMING_REPORT.md](TIMING_REPORT.md), [AREA_REPORT.md](AREA_REPORT.md), [reports/](reports/) | Timing and area analysis |
| [ENERGY_METHOD.md](ENERGY_METHOD.md) | How energy is estimated and how to measure it with an INA226 |
| [RTL_FIXES.md](RTL_FIXES.md) | Bugs found in the December 2026 audit and their fixes |
| [V1_VS_V2_DIFFERENCES_AND_AUDIT.md](V1_VS_V2_DIFFERENCES_AND_AUDIT.md) | What changed between the original design and the audited one |

## Research
| Document | Contents |
|---|---|
| [research/research-gaps-verified.md](research/research-gaps-verified.md) | Verified literature review of the eight candidate research gaps |
| [research/research-gaps-first-survey.md](research/research-gaps-first-survey.md) | First survey (superseded by the verified review) |
| [research/libnrv-related-work.md](research/libnrv-related-work.md) | Related work for the C library and loop translator, and what may be claimed |
| [../papers/](../papers/) | Paper drafts P1-P3 and the thesis outline |

## History
[history/](history/README.md) keeps the original design notes, early case-study drafts and
archived RTL for reference. None of it is used by the build or the tests.
