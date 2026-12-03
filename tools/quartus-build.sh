#!/usr/bin/env bash
# Build the core with Quartus 17.0 Lite on the build machine (misterubuntu).
#
#   tools/quartus-build.sh TAG           # full compile in ~/tatung_build_TAG
#   tools/quartus-build.sh TAG map       # analysis & synthesis only
#
# The working tree (tracked and new files, not output_files/db) is copied to
# ~/tatung_build_TAG on the build machine; the RBF and the reports come back to
# output_files/ here.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="${QUARTUS_HOST:-misterubuntu}"
TAG="${1:?usage: $0 TAG [all|map]}"
STAGE="${2:-all}"
DIR="tatung_build_$TAG"
Q='$HOME/intelFPGA_lite/17.0/quartus/bin'
PROJ=TatungEinstein

cd "$ROOT"
ssh "$HOST" "mkdir -p $DIR"
git ls-files -co --exclude-standard | grep -v -E '^(output_files|db|incremental_db|verilator)/' \
    | rsync -a --files-from=- ./ "$HOST:$DIR/"

case "$STAGE" in
    map) ssh "$HOST" "cd $DIR && echo \\\`define BUILD_DATE \\\"\$(date +%y%m%d)\\\" > build_id.v && $Q/quartus_map $PROJ" > "$ROOT/output_files.$TAG.log" 2>&1 || true ;;
    all) ssh "$HOST" "cd $DIR && $Q/quartus_sh --flow compile $PROJ" > "$ROOT/output_files.$TAG.log" 2>&1 || true ;;
    *)   echo "usage: $0 TAG [all|map]" >&2; exit 1 ;;
esac

mkdir -p output_files
rsync -a "$HOST:$DIR/output_files/" output_files/ \
    --include='*.rpt' --include='*.summary' --include='*.rbf' --exclude='*' || true
grep -hE "was successful|was unsuccessful|Error \(" output_files/$PROJ.{map,fit,asm,sta}.rpt 2>/dev/null | head -20 || true
ls -l output_files/$PROJ.rbf 2>/dev/null || true
