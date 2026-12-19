#!/usr/bin/env python3
"""
DHT11 anomaly model - entry point kept for backwards compatibility.

The model is now trained on a documented synthetic rule set, quantized with the nrvc
compiler (per-channel int8, CONTRACTS.md requantization) and emitted as
sw/compiled_model.c (which keeps the run_anomaly_model() API used by sw/main.c).
The implementation lives in models/dht_anomaly/train.py; this script just runs it.
"""
import os
import runpy

if __name__ == "__main__":
    here = os.path.dirname(os.path.abspath(__file__))
    runpy.run_path(os.path.join(here, "..", "models", "dht_anomaly", "train.py"), run_name="__main__")
