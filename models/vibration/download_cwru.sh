#!/bin/sh
# Fetch the REAL Case Western Reserve University bearing data used by cwru.py.
#
# The official site (engineering.case.edu/bearingdatacenter) is the primary source but was
# blocked (HTTP 403) from the build machine, so the data actually used for the reported numbers
# came from the GitHub mirror below (pinned commit), whose files carry the original CWRU
# variable names (X097_DE_time, X105_DE_time, ...).  All 40 files are verified against
# cwru_meta/SHA256SUMS.  ~120-240 k samples per file, 12 kHz drive-end accelerometer.
#
#   sh models/vibration/download_cwru.sh [DEST]      (default: $CWRU_DIR or ./cwru_data)
#   then: export CWRU_DIR=DEST/CWRU-1/Data
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
DEST=${1:-${CWRU_DIR_ROOT:-$HERE/cwru_data}}
MIRROR=https://github.com/XiongMeijing/CWRU-1
COMMIT=06ee2dbb5a323ace727a1d6ba97421869c8540b5
mkdir -p "$DEST"
cd "$DEST"
if [ ! -d CWRU-1 ]; then
  git clone --depth 1 "$MIRROR" CWRU-1          # ~650 MB working tree
fi
cd CWRU-1
[ "$(git rev-parse HEAD)" = "$COMMIT" ] || echo "WARNING: mirror HEAD differs from pinned $COMMIT (checksums still verified)"
cd Data
sha256sum -c "$HERE/cwru_meta/SHA256SUMS"
echo "OK. export CWRU_DIR=$DEST/CWRU-1/Data"
