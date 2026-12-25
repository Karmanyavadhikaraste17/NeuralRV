# Claims to correct before any paper leaves the repository

Result of the hostile review of 25 Dec 2026 (`docs/audit/phase0/17-claims-papers.md`, `18-red-team.md`). The LaTeX drafts still contain these
sentences. Numbers marked (check) were recomputed from files in the repository.

| # | Paper, place | Problem | What to do |
|---|---|---|---|
| 1 | P2 `main.tex:43-45,269`; P1 `:47-49` | Energy ratios use the **adaptive chip's own INT8** as reference. Against the INT8-only chip, both v2.0 post-route: CWRU 0.87x becomes **1.08x**, KWS DS-CNN-64 0.73x becomes **0.91x**, DS-CNN-32 0.80x becomes **1.00x** (check) | Harden an INT8-only v2.1 slice, route both, quote both ratios. Until then print them side by side |
| 2 | P2 `:267` and abstract | The two-model cascade in the paper's own table needs 0.63x (small) and 0.70x (base); the proposed reuse needs 0.87x and never reaches INT8 on the `base` model | Say so. The defensible claim is weight memory (1.0x against 1.5x), or robustness with a threshold fixed on validation data |
| 3 | P2 `:269` | 0.87x against 0.92x (best static mix) is not significant: paired, n = 3, p = 0.25 | More seeds, or drop "better" |
| 4 | P2 `:293` | "without threshold tuning": thresholds 16 and 24 were read from the shifted test set | Choose on validation, repeat |
| 5 | P2 `:331` | KWS INT4 baseline is called QAT; `run_kws_pc.py` quantises after training | Correct the word, or train with QAT |
| 6 | P2 `:333-340`, P1 | Microjoules use pJ/MAC at 16 MAC/cycle with weights already loaded. The SoC engine reloads weights for every chunk: at most 2.29 MAC/cycle | Gate-level power of a real job with memories; until then "datapath energy at full throughput" |
| 7 | P2 `:359` | The whole-model decision is software in compiled networks | Run one network with the hardware unit, or say it |
| 8 | P3 `:32-41,248` | "The same NPU through both ports": 4 multipliers and 1 KB (CFU) against 16 and 4 KB (bus) | Equal lanes and buffers, or present it as two design points |
| 9 | P3 Tables, `:206,228` | Whole-model winners differ by less than code placement moves them; the INT4 winner changed with the v0.5 kernels; tables no longer regenerate | Whole models done: 6 link orders, best gain 2.0 ± 0.1x (`litex/RESULTS_v2.md`). Still to do for the single layers of Tables 1 to 5 |
| 10 | P1 `:294` | +4,846 LEs and lower Fmax "from precision scaling" compares two different accelerators | Build NPU v2 with and without the adaptive option |
| 11 | P1 `:297` | "from 36 to 75 MHz": no source for 36 | Find the report or delete |
| 12 | P1 break-even "about 12 %" | Compares v2.1 with estimated wires against an uncleaned v2.0 baseline | Needs row 1 |
| 13 | P2 `:331,335` | "Official test clips" (517 of 5,688 are generated silence); cascade on 3,000 clips next to W4A8 on 5,688 | Same clips for every column |
| 14 | all | "Post-layout" is used for post-global-route numbers with estimated wires (v2.1) | Name the stage |

Open experiments that decide whether P2 is a paper: rows 1 and 2, and `models/kws_dscnn/kws_static_vs_cascade.py` on the real dataset.
