#!/bin/sh
# Download the 16 CWRU .mat files used by vibration_data.load_cwru() (12k drive end,
# 0.007" faults + normal baseline). ~3-5 MB each. Run on a machine with internet.
set -e
cd "$(dirname "$0")"
mkdir -p cwru
for i in 97 98 99 100 105 106 107 108 118 119 120 121 130 131 132 133; do
  [ -f cwru/$i.mat ] || curl -fL -o cwru/$i.mat "https://engineering.case.edu/sites/default/files/$i.mat"
done
echo "done: $(ls cwru | wc -l) files"
