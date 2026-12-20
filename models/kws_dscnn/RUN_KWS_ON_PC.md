# Run the Speech Commands (KWS) training on your PC

**Give this whole file to Antigravity.** It is written so your assistant can follow it step by step.

Time needed:
- download: about 2.3 GB, 10–40 min depending on internet speed
- full run: about 1–3 h on CPU

There is **no GPU requirement** and no FPGA needed.

Use your **personal PC**, not the office laptop. Before the full run, make sure you have about **8 GB free disk**: 2.3 GB for the archive, 3.5 GB for the extracted dataset, and 1 GB for the feature cache.

## Step 1 – Use the v3 project folder
The script needs the v3 compiler (bit-plane cascade). Easiest is to work inside the **unzipped NeuralRV_v3_complete.zip** folder, separate from your GitHub repo:

```bat
REM example location without spaces (spaces are fine for Python, but keep it simple)
mkdir C:\nrv3
REM unzip NeuralRV_v3_complete.zip into C:\nrv3  ->  C:\nrv3\NeuralRV\...
REM copy run_kws_pc.py and this RUN_KWS_ON_PC.md into C:\nrv3\NeuralRV\models\kws_dscnn\
cd C:\nrv3\NeuralRV
```

## Step 2 – Python packages (one time)
```bat
python -m pip install numpy onnx onnxruntime
python -m pip install torch --index-url https://download.pytorch.org/whl/cpu
```
Python 3.10 or newer is required. Check it with `python --version`.

## Step 3 – Smoke test (about 10–15 min after the download)
```bat
python models\kws_dscnn\run_kws_pc.py --quick
```
- This downloads the dataset once, to `%USERPROFILE%\speech_commands_v0.02`. If the download stops, run the same command again and it resumes.
- It then uses a 20 % subset and 3 epochs.
- The accuracy will be low. That is expected: this run only checks that every step works.
- It must end with the line `DONE. Send this file back to Claude: ...kws_results_for_claude.zip`.

If it fails, copy the last 40 lines of output and send them to Claude.

## Step 4 – Full run (1–3 h)
```bat
python models\kws_dscnn\run_kws_pc.py
```
- **Defaults:** 30 epochs, 2 models (DS-CNN-64 and DS-CNN-32), and a cascade sweep on 3000 test clips.
- **Caching:** each step is cached. If the PC sleeps or you stop the run, run the same command again and it continues. A trained model is reused from its `.pt` checkpoint.
- **Faster test run:** add `--epochs 15`.
- **Skipping the C checks:** if `gcc` or `riscv-none-elf-gcc` are not on PATH, the C bit-exact and size checks are skipped automatically. To force-skip them, add `--no-c`. Training and the main results do not depend on them.
- **Full test set for the cascade:** add `--cascade-n 0` to evaluate the cascade on every test clip instead of 3000. This is slower.

What to expect if training worked:

| result | expected value |
|---|---|
| DS-CNN-64 float test accuracy | about 92–95 % |
| DS-CNN-64 INT8 test accuracy | within about 1 % of float |
| DS-CNN-32 | a few % lower than DS-CNN-64 |

If the float accuracy is below 85 %, tell Claude; something is wrong.

## Step 5 – Send back
Send **`kws_results_for_claude.zip`** from the project root, about 2–5 MB, to Claude in this chat. It contains:
- results and checkpoints
- ONNX files
- generated C models
- test vectors

It does **not** contain the dataset. Also paste the final results table printed in the console.

Claude will then:
- integrate the real KWS models into the repo
- run them on the SoC simulation and the LiteX platform
- update papers P1 and P2 (keyword-spotting energy/accuracy as the MLPerf Tiny comparison)
- produce zip v4

## Notes for Antigravity
- **Python only:** the script uses no shell tools, so it works the same on Windows, Linux and macOS.
- **What it writes:** only the data folder (`--data-dir`) and `models/kws_dscnn/runs/`.
- **Do not commit** the dataset, `runs/` or the results zip to git.
- **Earlier Windows fix:** if the C bit-exact step crashes on Windows with truncated stdin/stdout, apply the same `_O_BINARY` fix you made earlier to `compiler/tests/harness.py`, or simply run with `--no-c`.
