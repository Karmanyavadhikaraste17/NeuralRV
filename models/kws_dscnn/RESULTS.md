# DS-CNN keyword spotting (MLPerf Tiny KWS architecture) - status

**No real-data accuracy yet.** Google Speech Commands v0.02 could not be downloaded from the build machine:
`download.tensorflow.org` / `storage.googleapis.com` and the Hugging Face mirror are blocked by the network
policy (HTTP 403). `train.py` (MFCC 49x10 front end, 12 classes, standard validation/testing lists) is ready;
on a machine with internet run

```sh
python models/kws_dscnn/train.py --data-dir ~/speech_commands   # downloads 2.3 GB if missing
```

Literature reference for this architecture (DS-CNN-S, Zhang et al. "Hello Edge" 2017; MLPerf Tiny v1.x
reference): ~94-95 % float, ~91-92 % int8 top-1 on the 12-class test set. These are **not** our numbers.

## Build / bit-exactness / size (random weights, `build_test.py`)

| model | params | MACs | arena (B) | C bit-exact ref / NPU-emul | rv32 .rodata | own-SoC IMEM / DMEM | fits own SoC? |
|---|---|---|---|---|---|---|---|
| `kws_dscnn` (64 ch, INT8) | 22 604 | 2 656 768 | 16 000 | 100/100 / 100/100 | 27 824 | 91 968 / 47 960 | no |
| `kws_dscnn_w4` (W4 pointwise + FC) | 22 604 | 2 656 768 | 16 000 | 30/30 / 30/30 | 19 248 | 65 944 / 39 384 | no |
| `kws_dscnn_bp` (bit-plane cascade, pointwise + FC) | 22 604 | 2 656 768 | 24 000 + 32 000 store | 180/180 (6 policy runs x 30 inputs) | 28 896 | 96 000 / 89 048 | no |
| `kws_dscnn32_w4` (32 ch, W4 pointwise + FC) | 7 212 | 816 384 | see results.json | 30/30 / 30/30 | - | 30 908 / 20 024 | **yes (tight)** |

"own-SoC IMEM" includes the li/sw code that initialises `.rodata` in DMEM at boot (IMEM is fetch-only),
see `models/common.py:dinit_bytes`. The full DS-CNN-S belongs on the LiteX/VexRiscv target (weights stay in
ROM/flash, more RAM). The bit-plane cascade is a poor fit for KWS on this SoC: its reuse layer (first
pointwise conv, 25x5x64 outputs) needs a 32 KB int32 partial-sum store.
