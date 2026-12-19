# legacy/ - kept for history, not used by any build or test

| File | What it was | Replacement |
|---|---|---|
| `generate_interconnect.py` | first one-off script that rewrote `rtl/axi4_interconnect.v` from a template (the template is outdated; the script now refuses to run) | `scripts/gen_axi4_interconnect.py` |
| `generate_hex.py` | hand-assembled GPIO counter -> `program.hex` (from the single-cycle days) | the SDK: `make -C sdk APP=examples/blink` |
| `build_deck.py` | python-pptx slide deck generator; its numbers predate the Dec 2026 audit (16x16 NPU, GOPS and speed-up claims that were withdrawn) | write new slides from `README.md`, `TESTING.md`, `docs/*_REPORT.md` |

Moved here from the repository root on 19 Dec 2026.
