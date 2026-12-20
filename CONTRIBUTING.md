# Contributing to NeuralRV

Thank you for your interest. NeuralRV is a research project, so the bar for a change is that
it keeps every claim in the repository **reproducible**.

## Before you open a pull request

1. Run the full regression on Linux or WSL2 and make sure no suite fails:

   ```bash
   ./run_all_tests.sh            # or --quick while iterating
   ```

2. If you change the register map (`sdk/soc/neuralrv.json`), regenerate the headers with
   `python3 sdk/soc/gen_regs.py` and commit the generated files.
3. If you change `rtl/npu_v2/nrv_vmm_regs.h`, copy it to `sdk/include/` (the `sync` suite checks this).
4. Keep RTL changes bit-exact against the golden models in `compiler/nrvc/golden.py` and
   `sim/npu_v2/golden.py`; add a test that covers the change.

## Rules for numbers in the documentation

* Every number must point to a log, a script or a report in the repository.
* Say whether a number is **measured** (board, silicon, Quartus fitter/STA), **simulated**
  (cycle counts, accuracy) or **estimated** (power and energy models). Never mix them silently.
* Results that are not yet reproduced belong under "planned" or "to verify", not in a results table.

## Coding style

* Verilog-2005 / SystemVerilog-2012 subset that Icarus, Verilator, Yosys and Quartus all accept;
  4-space indentation; one module per file; no vendor primitives outside `synth/` and `NRV_ASIC` guards.
* C99 for firmware (`-march=rv32im_zicsr`), no dynamic allocation in drivers.
* Python 3.10+, standard library plus NumPy where possible.
* Line endings are LF (enforced by `.gitattributes`); Windows batch files keep CRLF.

## Reporting bugs

Open an issue with the template, and include the command you ran, the log file from
`build/test_all/` and your tool versions (`./run_all_tests.sh` prints them at the end).
